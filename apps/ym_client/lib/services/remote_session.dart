import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/device.dart';
import '../models/protocol.dart';
import 'crypto_service.dart';

enum SessionPhase {
  idle,
  connecting,
  pairing,
  authenticating,
  connected,
  disconnected,
  error,
}

class RemoteSessionController extends ChangeNotifier {
  final ConnectionSettings settings;
  final String targetDeviceId;
  final String password;
  final void Function(String hostName, String os)? onAuthenticated;
  final void Function(String text)? onClipboardReceived;

  SessionPhase _phase = SessionPhase.idle;
  String _statusMessage = '准备连接';
  String? _sessionId;
  String? _hostName;
  String? _hostOs;
  SessionStats _stats = const SessionStats();
  ui.Image? _currentFrame;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _wsSub;
  YmKeyPair? _keyPair;
  YmSessionCipher? _cipher;
  Timer? _pingTimer;
  Timer? _statsTimer;
  Future<void> _rxChain = Future.value();
  Future<void> _txChain = Future.value();

  int _bytesThisSecond = 0;
  int _framesThisSecond = 0;
  int _totalFrames = 0;
  bool _disposed = false;
  bool _decoding = false;

  RemoteSessionController({
    required this.settings,
    required this.targetDeviceId,
    required this.password,
    this.onAuthenticated,
    this.onClipboardReceived,
  });

  SessionPhase get phase => _phase;
  String get statusMessage => _statusMessage;
  String? get hostName => _hostName;
  String? get hostOs => _hostOs;
  SessionStats get stats => _stats;
  ui.Image? get currentFrame => _currentFrame;
  bool get isConnected => _phase == SessionPhase.connected;

  Future<void> connect() async {
    if (_phase == SessionPhase.connecting || _phase == SessionPhase.connected) {
      return;
    }

    await _wsSub?.cancel();
    _wsSub = null;
    _pingTimer?.cancel();
    _statsTimer?.cancel();
    _pingTimer = null;
    _statsTimer = null;
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;

    _setPhase(SessionPhase.connecting, '正在连接信令服务器...');
    try {
      final normalizedUrl = normalizeServerUrl(settings.serverUrl);
      final uri = Uri.parse(normalizedUrl);
      _keyPair = await YmCryptoService.generateKeyPair();

      final channel = WebSocketChannel.connect(uri);
      _channel = channel;
      await channel.ready;

      _wsSub = channel.stream.listen(
        (event) {
          _rxChain = _rxChain.then((_) => _handleMessage(event)).catchError((Object e) {
            debugPrint('ym-client rx error: $e');
          });
        },
        onError: (Object err) {
          if (!_disposed && _phase != SessionPhase.disconnected) {
            _setPhase(SessionPhase.error, '连接错误：$err');
          }
        },
        onDone: () {
          if (!_disposed &&
              _phase != SessionPhase.disconnected &&
              _phase != SessionPhase.error) {
            _setPhase(SessionPhase.disconnected, '连接已断开');
          }
        },
      );

      _setPhase(SessionPhase.pairing, '正在配对设备 ${formatDeviceId(targetDeviceId)}...');
      final connectMsg = {
        'type': 'viewer_connect',
        'target_device_id': normalizeDeviceId(targetDeviceId),
        'viewer_name': settings.viewerName.trim().isEmpty
            ? 'ym-client'
            : settings.viewerName.trim(),
        'public_key_b64': _keyPair!.publicBase64,
        'udp_endpoint': null,
      };
      channel.sink.add(jsonEncode(connectMsg));
    } catch (err) {
      _setPhase(SessionPhase.error, '连接失败：$err');
    }
  }

  Future<void> _handleMessage(dynamic raw) async {
    if (_disposed) return;

    if (raw is String) {
      await _handleSignaling(raw);
    } else if (raw is List<int>) {
      final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
      await _handleRelayBinary(bytes);
    }
  }

  Future<void> _handleSignaling(String text) async {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    switch (msg['type']) {
      case 'session_paired':
        _sessionId = msg['session_id'] as String?;
        _hostName = msg['host_name'] as String?;
        _hostOs = msg['host_os'] as String?;
        final hostPubB64 = msg['host_public_key_b64'] as String? ?? '';
        if (_sessionId == null || _keyPair == null) {
          _setPhase(SessionPhase.error, '配对响应缺少必要字段');
          return;
        }

        _setPhase(SessionPhase.authenticating, '正在建立端到端加密通道...');
        final hostPub = base64Decode(hostPubB64);
        final keys = await YmCryptoService.deriveSessionKeys(
          myKeyPair: _keyPair!.keyPair,
          peerPublicBytes: hostPub,
          sessionId: _sessionId!,
        );
        _cipher = YmSessionCipher.forViewer(keys);

        final proof = await YmCryptoService.computePasswordProof(
          keys.authKey,
          password,
        );
        final preset = settings.preset;
        final authReq = DataPacketCodec.encodeAuthRequest(
          passwordProof: proof,
          clientName: settings.viewerName.trim().isEmpty
              ? 'ym-client'
              : settings.viewerName.trim(),
          maxFps: preset.maxFps,
          quality: preset.quality,
        );
        await _sendEncrypted(authReq);
        break;

      case 'session_closed':
        final reason = msg['reason'] as String? ?? 'peer_closed';
        _stopTimers();
        _setPhase(SessionPhase.disconnected, '会话已结束：$reason');
        break;

      case 'error':
        final message = msg['message'] as String? ?? 'unknown error';
        _stopTimers();
        _setPhase(SessionPhase.error, '信令错误：$message');
        break;
    }
  }

  Future<void> _handleRelayBinary(Uint8List bytes) async {
    final cipher = _cipher;
    final sessionId = _sessionId;
    if (cipher == null || sessionId == null) return;

    final RelayEnvelope env;
    try {
      env = RelayEnvelope.unwrap(bytes);
    } catch (_) {
      return;
    }
    if (env.sessionId != sessionId) return;

    final Uint8List plaintext;
    try {
      plaintext = await cipher.decrypt(env.payload);
    } catch (err) {
      debugPrint('ym-client decrypt error: $err');
      return;
    }
    if (plaintext.isEmpty) return;

    final packetType = plaintext[0];
    final body = Uint8List.sublistView(plaintext, 1);

    switch (packetType) {
      case PacketType.authResponse:
        final json = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
        final accepted = json['accepted'] as bool? ?? false;
        if (!accepted) {
          final reason = json['reason'] as String? ?? 'invalid_password';
          _setPhase(SessionPhase.error, '认证失败：$reason');
          await disconnect(sendPacket: false);
          return;
        }
        _hostName = json['host_name'] as String? ?? _hostName ?? targetDeviceId;
        _hostOs = json['os'] as String? ?? _hostOs ?? 'unknown';
        final codec = json['negotiated_codec'] as String? ?? 'jpeg';
        _stats = _stats.copyWith(codec: codec);
        _setPhase(SessionPhase.connected, '已加密连接至 $_hostName');
        _startTimers();
        onAuthenticated?.call(_hostName!, _hostOs!);
        break;

      case PacketType.videoFrame:
        _bytesThisSecond += body.length;
        if (_decoding) return; // Drop frame if previous decode is still busy to keep latency low.
        if (body.length < videoFrameHeaderLen) return;
        final header = VideoFrameHeader.decode(body);
        final payload = Uint8List.sublistView(body, videoFrameHeaderLen);
        _decoding = true;
        try {
          final codec = await ui.instantiateImageCodec(payload);
          final frameInfo = await codec.getNextFrame();
          codec.dispose();
          if (_disposed) {
            frameInfo.image.dispose();
            return;
          }
          final prev = _currentFrame;
          _currentFrame = frameInfo.image;
          _framesThisSecond++;
          _totalFrames++;
          _stats = _stats.copyWith(
            width: header.screenWidth,
            height: header.screenHeight,
            codec: header.codecName,
            frameCount: _totalFrames,
          );
          notifyListeners();
          if (prev != null) {
            SchedulerBinding.instance.addPostFrameCallback((_) {
              prev.dispose();
            });
          }
        } catch (err) {
          debugPrint('ym-client frame decode error: $err');
        } finally {
          _decoding = false;
        }
        break;

      case PacketType.pong:
        if (body.length >= 16) {
          final sentUs = ByteData.sublistView(body).getUint64(0, Endian.big);
          final nowUs = DateTime.now().microsecondsSinceEpoch;
          final rttMs = ((nowUs - sentUs).clamp(0, 60000000)) / 1000.0;
          _stats = _stats.copyWith(rttMs: rttMs);
          notifyListeners();
        }
        break;

      case PacketType.clipboardSync:
        final json = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
        final text = json['text'] as String? ?? '';
        if (text.isNotEmpty) {
          onClipboardReceived?.call(text);
        }
        break;

      case PacketType.disconnect:
        final json = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
        final reason = json['reason'] as String? ?? 'host_closed';
        _stopTimers();
        _setPhase(SessionPhase.disconnected, '被控端已断开：$reason');
        break;
    }
  }

  Future<void> _sendEncrypted(Uint8List plaintext) {
    _txChain = _txChain.then((_) async {
      final cipher = _cipher;
      final sessionId = _sessionId;
      final channel = _channel;
      if (_disposed || cipher == null || sessionId == null || channel == null) {
        return;
      }
      final encrypted = await cipher.encrypt(plaintext);
      final wrapped = RelayEnvelope.wrap(sessionId, encrypted);
      channel.sink.add(wrapped);
    }).catchError((Object e) {
      debugPrint('ym-client tx error: $e');
    });
    return _txChain;
  }

  void sendInput(Map<String, dynamic> event) {
    if (!isConnected) return;
    _sendEncrypted(DataPacketCodec.encodeInput(event));
  }

  void sendPing() {
    if (!isConnected) return;
    final nowUs = DateTime.now().microsecondsSinceEpoch;
    _sendEncrypted(DataPacketCodec.encodePing(nowUs));
  }

  void updateQualityPreset(QualityPreset preset) {
    if (!isConnected) return;
    _sendEncrypted(
      DataPacketCodec.encodeStreamConfig(
        quality: preset.quality,
        maxFps: preset.maxFps,
        requestKeyframe: true,
      ),
    );
  }

  void sendClipboard(String text) {
    if (!isConnected) return;
    _sendEncrypted(DataPacketCodec.encodeClipboardSync(text));
  }

  void _startTimers() {
    _stopTimers();
    sendPing();
    _pingTimer = Timer.periodic(const Duration(seconds: 1), (_) => sendPing());
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final fps = _framesThisSecond.toDouble();
      final mbps = (_bytesThisSecond * 8) / 1_000_000.0;
      _framesThisSecond = 0;
      _bytesThisSecond = 0;
      _stats = _stats.copyWith(fps: fps, mbps: mbps);
      if (!_disposed) notifyListeners();
    });
  }

  void _stopTimers() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;
  }

  Future<void> disconnect({bool sendPacket = true}) async {
    _stopTimers();
    if (sendPacket && _cipher != null && _sessionId != null) {
      await _sendEncrypted(DataPacketCodec.encodeDisconnect('viewer_quit'));
    }
    await _wsSub?.cancel();
    _wsSub = null;
    await _channel?.sink.close();
    _channel = null;
    if (!_disposed && _phase != SessionPhase.error) {
      _setPhase(SessionPhase.disconnected, '已断开连接');
    }
  }

  void _setPhase(SessionPhase phase, String message) {
    _phase = phase;
    _statusMessage = message;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopTimers();
    _wsSub?.cancel();
    _channel?.sink.close();
    _currentFrame?.dispose();
    _currentFrame = null;
    super.dispose();
  }
}
