import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/device.dart';
import 'local_services.dart';

class _IoLocalServicesController extends LocalServicesController {
  static final bool _isDesktop = (Platform.isWindows ||
          Platform.isMacOS ||
          Platform.isLinux) &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  HostServiceStatus _hostStatus =
      _isDesktop ? HostServiceStatus.stopped : HostServiceStatus.unsupported;
  String _hostStatusMessage = _isDesktop ? '未启动' : '当前平台仅支持作为主控端使用';

  LocalServerStatus _serverStatus =
      _isDesktop ? LocalServerStatus.stopped : LocalServerStatus.unsupported;
  String _serverStatusMessage = _isDesktop ? '未启动' : '当前平台不支持本机中继服务';

  List<String> _lanServerUrls = const [];
  final List<String> _logs = <String>[];
  String? _lastHostError;
  static final RegExp _ansiEscape = RegExp(r'\x1B\[[0-9;]*[a-zA-Z]');
  static const int _maxLogs = 100;

  Process? _hostProc;
  Process? _serverProc;
  StreamSubscription<String>? _hostStdoutSub;
  StreamSubscription<String>? _hostStderrSub;
  StreamSubscription<String>? _serverStdoutSub;
  StreamSubscription<String>? _serverStderrSub;
  bool _disposed = false;
  int _hostGeneration = 0;

  @override
  bool get isDesktopSupported => _isDesktop;

  @override
  HostServiceStatus get hostStatus => _hostStatus;

  @override
  String get hostStatusMessage => _hostStatusMessage;

  @override
  LocalServerStatus get serverStatus => _serverStatus;

  @override
  String get serverStatusMessage => _serverStatusMessage;

  @override
  List<String> get lanServerUrls => _lanServerUrls;

  @override
  List<String> get logs => List.unmodifiable(_logs);

  @override
  String? get lastHostError => _lastHostError;

  @override
  void clearLogs() {
    _logs.clear();
    _safeNotify();
  }

  void _appendLog(String tag, String rawLine) {
    final cleaned = rawLine.replaceAll(_ansiEscape, '').trim();
    if (cleaned.isEmpty) return;
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    _logs.add('[$hh:$mm:$ss] [$tag] $cleaned');
    if (_logs.length > _maxLogs) {
      _logs.removeRange(0, _logs.length - _maxLogs);
    }
    _safeNotify();
  }

  String? _extractErrorSummary(String rawLine) {
    final cleaned = rawLine.replaceAll(_ansiEscape, '').trim();
    if (cleaned.isEmpty) return null;
    final errIdx = cleaned.indexOf('error=');
    var summary = errIdx >= 0 ? cleaned.substring(errIdx + 6).trim() : cleaned;
    if (summary.startsWith('"') && summary.endsWith('"') && summary.length >= 2) {
      summary = summary.substring(1, summary.length - 1);
    }
    if (summary.length > 90) {
      summary = '${summary.substring(0, 87)}...';
    }
    return summary.isEmpty ? null : summary;
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  File? _findBinary(String baseName) {
    final exeName = Platform.isWindows ? '$baseName.exe' : baseName;
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final sep = Platform.pathSeparator;
    final cwd = Directory.current.path;

    final candidates = <String>[
      '$exeDir$sep$exeName',
      '$cwd$sep$exeName',
      '$cwd$sep..$sep..${sep}target${sep}release$sep$exeName',
      '$cwd$sep..$sep..${sep}target${sep}debug$sep$exeName',
    ];

    for (final path in candidates) {
      final f = File(path);
      if (f.existsSync()) return f;
    }
    return null;
  }

  Future<bool> _isPortOpen(String host, int port) async {
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(milliseconds: 300),
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<List<String>> _discoverLanUrls(int port) async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final preferred = <String>[];
      final others = <String>[];
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          final url = 'ws://$ip:$port/ws';
          if (ip.startsWith('192.168.') ||
              ip.startsWith('10.') ||
              RegExp(r'^172\.(1[6-9]|2\d|3[0-1])\.').hasMatch(ip)) {
            preferred.add(url);
          } else {
            others.add(url);
          }
        }
      }
      return [...preferred, ...others];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> ensureLocalServerAndStartHost(
      ConnectionSettings settings) async {
    if (!_isDesktop || _disposed) return;

    final normalized = normalizeServerUrl(settings.serverUrl);
    final uri = Uri.tryParse(normalized);
    final isLocalDefault = uri != null &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost') &&
        (uri.port == 21115 || uri.port == 0);

    if (isLocalDefault) {
      final running = await _isPortOpen('127.0.0.1', 21115);
      if (!running) {
        await startLocalServer();
        for (var i = 0; i < 10; i++) {
          if (_disposed) return;
          await Future<void>.delayed(const Duration(milliseconds: 250));
          if (await _isPortOpen('127.0.0.1', 21115)) break;
        }
      } else {
        _lanServerUrls = await _discoverLanUrls(21115);
        _serverStatus = LocalServerStatus.running;
        _serverStatusMessage = '检测到本机信令服务已在运行 (21115)';
        _appendLog('server', 'detected existing local server on 127.0.0.1:21115');
        _safeNotify();
      }
    }

    if (settings.hostEnabled) {
      await startHost(settings.copyWith(serverUrl: normalized));
    } else {
      await stopHost();
    }
  }

  @override
  Future<void> startLocalServer() async {
    if (!_isDesktop || _disposed) return;
    if (_serverProc != null) return;

    final bin = _findBinary('ym-server');
    if (bin == null) {
      _serverStatus = LocalServerStatus.binaryMissing;
      _serverStatusMessage = '未找到 ym-server 组件';
      _appendLog('server', 'binary ym-server not found');
      _safeNotify();
      return;
    }

    _serverStatus = LocalServerStatus.starting;
    _serverStatusMessage = '正在启动本机信令服务...';
    _appendLog('server', 'starting ym-server on 0.0.0.0:21115 (udp 21116)');
    _safeNotify();

    try {
      final proc = await Process.start(
        bin.path,
        const [
          '--ws-addr',
          '0.0.0.0:21115',
          '--udp-addr',
          '0.0.0.0:21116',
          '--no-update-check',
        ],
        runInShell: false,
      );
      _serverProc = proc;
      _lanServerUrls = await _discoverLanUrls(21115);
      _serverStatus = LocalServerStatus.running;
      _serverStatusMessage = '运行中 (端口 21115 / UDP 21116)';
      _safeNotify();

      void handleLine(String line) {
        _appendLog('server', line);
        if (line.contains('error') && line.contains('bind')) {
          _serverStatus = LocalServerStatus.error;
          _serverStatusMessage = '端口 21115 启动失败';
          _safeNotify();
        }
      }

      _serverStdoutSub = proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(handleLine);
      _serverStderrSub = proc.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(handleLine);

      proc.exitCode.then((code) {
        if (_serverProc == proc) {
          _serverProc = null;
          _serverStdoutSub?.cancel();
          _serverStderrSub?.cancel();
          _serverStdoutSub = null;
          _serverStderrSub = null;
          _appendLog('server', 'exited with code $code');
          if (!_disposed && _serverStatus == LocalServerStatus.running) {
            _serverStatus =
                code == 0 ? LocalServerStatus.stopped : LocalServerStatus.error;
            _serverStatusMessage =
                code == 0 ? '已停止' : '服务异常退出 (code $code)';
            _safeNotify();
          }
        }
      });
    } catch (err) {
      _serverStatus = LocalServerStatus.error;
      _serverStatusMessage = '启动失败：$err';
      _appendLog('server', 'failed to start: $err');
      _safeNotify();
    }
  }

  @override
  Future<void> stopLocalServer() async {
    final proc = _serverProc;
    _serverProc = null;
    await _serverStdoutSub?.cancel();
    await _serverStderrSub?.cancel();
    _serverStdoutSub = null;
    _serverStderrSub = null;
    if (proc != null) {
      proc.kill();
    }
    if (_isDesktop) {
      _serverStatus = LocalServerStatus.stopped;
      _serverStatusMessage = '已停止';
      _safeNotify();
    }
  }

  @override
  Future<void> startHost(ConnectionSettings settings) async {
    if (!_isDesktop || _disposed) return;

    await stopHost();
    final gen = ++_hostGeneration;

    final bin = _findBinary('ym-host');
    if (bin == null) {
      _hostStatus = HostServiceStatus.binaryMissing;
      _hostStatusMessage = '未找到 ym-host，请使用安装包或手动运行 ym-host';
      _lastHostError = '未找到 ym-host 可执行文件';
      _appendLog('host', 'binary ym-host not found');
      _safeNotify();
      return;
    }

    final cleanId = normalizeDeviceId(settings.hostDeviceId);
    final serverUrl = normalizeServerUrl(settings.serverUrl);
    final args = <String>[
      '--server',
      serverUrl,
      '--device-id',
      cleanId,
      '--password',
      settings.hostPassword,
      '--no-update-check',
    ];

    final uri = Uri.tryParse(serverUrl);
    if (uri != null &&
        uri.scheme == 'ws' &&
        RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(uri.host)) {
      args.addAll(['--udp-server', '${uri.host}:21116']);
    }

    _lastHostError = null;
    _hostStatus = HostServiceStatus.starting;
    _hostStatusMessage = '正在注册设备到信令服务器...';
    _appendLog('host', 'starting ym-host -> $serverUrl (id=$cleanId)');
    _safeNotify();

    try {
      final proc = await Process.start(
        bin.path,
        args,
        runInShell: false,
      );
      if (gen != _hostGeneration || _disposed) {
        proc.kill();
        return;
      }
      _hostProc = proc;

      void handleLine(String line) {
        if (gen != _hostGeneration || _disposed) return;
        _appendLog('host', line);
        final lower = line.toLowerCase();
        if (lower.contains('host registration confirmed')) {
          _lastHostError = null;
          _hostStatus = HostServiceStatus.online;
          _hostStatusMessage = '在线 · 等待远程连接';
          _safeNotify();
        } else if (lower.contains('host connection lost') ||
            lower.contains('retrying')) {
          final summary = _extractErrorSummary(line);
          _lastHostError = summary;
          _hostStatus = HostServiceStatus.reconnecting;
          _hostStatusMessage = summary != null
              ? '重连中 · $summary'
              : '正在重连信令服务器...';
          _safeNotify();
        } else if (lower.contains('error')) {
          final summary = _extractErrorSummary(line);
          _lastHostError = summary;
          _hostStatus = HostServiceStatus.reconnecting;
          _hostStatusMessage = summary != null
              ? '连接异常 · $summary'
              : '连接异常，正在重试...';
          _safeNotify();
        }
      }

      _hostStdoutSub = proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(handleLine);
      _hostStderrSub = proc.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(handleLine);

      proc.exitCode.then((code) {
        if (gen == _hostGeneration && _hostProc == proc) {
          _hostProc = null;
          _hostStdoutSub?.cancel();
          _hostStderrSub?.cancel();
          _hostStdoutSub = null;
          _hostStderrSub = null;
          _appendLog('host', 'exited with code $code');
          if (!_disposed) {
            _hostStatus =
                code == 0 ? HostServiceStatus.stopped : HostServiceStatus.error;
            _hostStatusMessage =
                code == 0 ? '已暂停' : '被控服务退出 (code $code)';
            if (code != 0) {
              _lastHostError = '被控服务异常退出 (code $code)';
            }
            _safeNotify();
          }
        }
      });
    } catch (err) {
      if (gen == _hostGeneration && !_disposed) {
        _lastHostError = '$err';
        _hostStatus = HostServiceStatus.error;
        _hostStatusMessage = '启动失败：$err';
        _appendLog('host', 'failed to start: $err');
        _safeNotify();
      }
    }
  }

  @override
  Future<void> stopHost() async {
    _hostGeneration++;
    final proc = _hostProc;
    _hostProc = null;
    await _hostStdoutSub?.cancel();
    await _hostStderrSub?.cancel();
    _hostStdoutSub = null;
    _hostStderrSub = null;
    if (proc != null) {
      proc.kill();
    }
    if (_isDesktop && !_disposed) {
      _hostStatus = HostServiceStatus.stopped;
      _hostStatusMessage = '已暂停';
      _safeNotify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _hostGeneration++;
    _hostStdoutSub?.cancel();
    _hostStderrSub?.cancel();
    _serverStdoutSub?.cancel();
    _serverStderrSub?.cancel();
    _hostProc?.kill();
    _serverProc?.kill();
    _hostProc = null;
    _serverProc = null;
    super.dispose();
  }
}

LocalServicesController createLocalServicesControllerImpl() =>
    _IoLocalServicesController();
