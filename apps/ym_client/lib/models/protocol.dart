import 'dart:convert';
import 'dart:typed_data';

class PacketType {
  static const int authRequest = 0x01;
  static const int authResponse = 0x02;
  static const int videoFrame = 0x03;
  static const int input = 0x04;
  static const int ping = 0x05;
  static const int pong = 0x06;
  static const int streamConfig = 0x07;
  static const int clipboardSync = 0x08;
  static const int disconnect = 0x09;
}

const int videoFrameHeaderLen = 26;

class VideoFrameHeader {
  final int codec;
  final bool isKeyframe;
  final int screenWidth;
  final int screenHeight;
  final int rectX;
  final int rectY;
  final int rectW;
  final int rectH;
  final int timestampUs;
  final int frameSeq;

  const VideoFrameHeader({
    required this.codec,
    required this.isKeyframe,
    required this.screenWidth,
    required this.screenHeight,
    required this.rectX,
    required this.rectY,
    required this.rectW,
    required this.rectH,
    required this.timestampUs,
    required this.frameSeq,
  });

  String get codecName {
    switch (codec) {
      case 1:
        return 'jpeg';
      case 2:
        return 'jpeg_tile';
      case 3:
        return 'h264';
      case 4:
        return 'hevc';
      case 5:
        return 'av1';
      default:
        return 'unknown';
    }
  }

  Uint8List encode() {
    final buf = ByteData(videoFrameHeaderLen);
    buf.setUint8(0, codec);
    buf.setUint8(1, isKeyframe ? 1 : 0);
    buf.setUint16(2, screenWidth, Endian.big);
    buf.setUint16(4, screenHeight, Endian.big);
    buf.setUint16(6, rectX, Endian.big);
    buf.setUint16(8, rectY, Endian.big);
    buf.setUint16(10, rectW, Endian.big);
    buf.setUint16(12, rectH, Endian.big);
    buf.setUint64(14, timestampUs, Endian.big);
    buf.setUint32(22, frameSeq, Endian.big);
    return buf.buffer.asUint8List();
  }

  factory VideoFrameHeader.decode(Uint8List body) {
    if (body.length < videoFrameHeaderLen) {
      throw FormatException('VideoFrameHeader too short: ${body.length}');
    }
    final view = ByteData.sublistView(body, 0, videoFrameHeaderLen);
    return VideoFrameHeader(
      codec: view.getUint8(0),
      isKeyframe: view.getUint8(1) != 0,
      screenWidth: view.getUint16(2, Endian.big),
      screenHeight: view.getUint16(4, Endian.big),
      rectX: view.getUint16(6, Endian.big),
      rectY: view.getUint16(8, Endian.big),
      rectW: view.getUint16(10, Endian.big),
      rectH: view.getUint16(12, Endian.big),
      timestampUs: view.getUint64(14, Endian.big),
      frameSeq: view.getUint32(22, Endian.big),
    );
  }
}

class RelayEnvelope {
  final String sessionId;
  final Uint8List payload;

  const RelayEnvelope(this.sessionId, this.payload);

  static Uint8List wrap(String sessionId, Uint8List encryptedPayload) {
    final sidBytes = utf8.encode(sessionId);
    final out = Uint8List(2 + sidBytes.length + encryptedPayload.length);
    final bd = ByteData.sublistView(out);
    bd.setUint16(0, sidBytes.length, Endian.big);
    out.setRange(2, 2 + sidBytes.length, sidBytes);
    out.setRange(2 + sidBytes.length, out.length, encryptedPayload);
    return out;
  }

  static RelayEnvelope unwrap(Uint8List bytes) {
    if (bytes.length < 2) {
      throw const FormatException('Relay frame too short');
    }
    final bd = ByteData.sublistView(bytes);
    final sidLen = bd.getUint16(0, Endian.big);
    if (bytes.length < 2 + sidLen) {
      throw const FormatException('Relay frame truncated');
    }
    final sessionId = utf8.decode(bytes.sublist(2, 2 + sidLen));
    final payload = Uint8List.sublistView(bytes, 2 + sidLen);
    return RelayEnvelope(sessionId, payload);
  }
}

class DataPacketCodec {
  static Uint8List encodeJsonPacket(int type, Map<String, dynamic> body) {
    final encoded = utf8.encode(jsonEncode(body));
    final out = Uint8List(1 + encoded.length);
    out[0] = type;
    out.setRange(1, out.length, encoded);
    return out;
  }

  static Uint8List encodeAuthRequest({
    required String passwordProof,
    required String clientName,
    required int maxFps,
    required int quality,
  }) {
    return encodeJsonPacket(PacketType.authRequest, {
      'password_proof': passwordProof,
      'client_name': clientName,
      'preferred_codecs': ['jpeg'],
      'max_fps': maxFps,
      'quality': quality,
    });
  }

  static Uint8List encodeInput(Map<String, dynamic> event) {
    return encodeJsonPacket(PacketType.input, event);
  }

  static Uint8List encodePing(int clientTimestampUs) {
    final out = Uint8List(9);
    out[0] = PacketType.ping;
    ByteData.sublistView(out).setUint64(1, clientTimestampUs, Endian.big);
    return out;
  }

  static Uint8List encodeStreamConfig({
    required int quality,
    required int maxFps,
    int displayIndex = 0,
    bool requestKeyframe = false,
  }) {
    return encodeJsonPacket(PacketType.streamConfig, {
      'quality': quality,
      'max_fps': maxFps,
      'display_index': displayIndex,
      'request_keyframe': requestKeyframe,
    });
  }

  static Uint8List encodeClipboardSync(String text) {
    return encodeJsonPacket(PacketType.clipboardSync, {'text': text});
  }

  static Uint8List encodeDisconnect(String reason) {
    return encodeJsonPacket(PacketType.disconnect, {'reason': reason});
  }
}

class InputEvents {
  static Map<String, dynamic> mouseMove(double x, double y) => {
        'kind': 'mouse_move',
        'x': x.clamp(0.0, 1.0),
        'y': y.clamp(0.0, 1.0),
      };

  static Map<String, dynamic> mouseMoveRelative(double dx, double dy) => {
        'kind': 'mouse_move_relative',
        'dx': dx,
        'dy': dy,
      };

  static Map<String, dynamic> mouseButton(String button, bool down) => {
        'kind': 'mouse_button',
        'button': button,
        'down': down,
      };

  static Map<String, dynamic> mouseScroll(double dx, double dy) => {
        'kind': 'mouse_scroll',
        'dx': dx,
        'dy': dy,
      };

  static Map<String, dynamic> key(String keyName, bool down) => {
        'kind': 'key',
        'key': keyName,
        'down': down,
      };

  static Map<String, dynamic> text(String content) => {
        'kind': 'text',
        'text': content,
      };

  static Map<String, dynamic> shortcut(List<String> keys) => {
        'kind': 'shortcut',
        'keys': keys,
      };
}
