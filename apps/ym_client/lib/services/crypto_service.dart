import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

const int ymProtocolVersion = 1;
const String ymHkdfInfo = 'ym-control-v1-session-keys';
const int ymPacketOverhead = 1 + 8 + 16;

class YmSessionKeys {
  final Uint8List c2hKey;
  final Uint8List h2cKey;
  final Uint8List authKey;

  const YmSessionKeys({
    required this.c2hKey,
    required this.h2cKey,
    required this.authKey,
  });
}

class YmKeyPair {
  final SimpleKeyPair keyPair;
  final Uint8List publicBytes;

  const YmKeyPair({
    required this.keyPair,
    required this.publicBytes,
  });

  String get publicBase64 => base64Encode(publicBytes);
}

class YmCryptoService {
  static final X25519 _x25519 = X25519();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 96);
  static final Chacha20 _chacha = Chacha20.poly1305Aead();
  static final Sha256 _sha256 = Sha256();

  static Future<YmKeyPair> generateKeyPair() async {
    final kp = await _x25519.newKeyPair();
    final pub = await kp.extractPublicKey();
    return YmKeyPair(
      keyPair: kp,
      publicBytes: Uint8List.fromList(pub.bytes),
    );
  }

  static Future<YmKeyPair> keyPairFromSeed(List<int> secret32) async {
    final kp = await _x25519.newKeyPairFromSeed(secret32);
    final pub = await kp.extractPublicKey();
    return YmKeyPair(
      keyPair: kp,
      publicBytes: Uint8List.fromList(pub.bytes),
    );
  }

  static Future<YmSessionKeys> deriveSessionKeys({
    required SimpleKeyPair myKeyPair,
    required List<int> peerPublicBytes,
    required String sessionId,
  }) async {
    final peerPub = SimplePublicKey(peerPublicBytes, type: KeyPairType.x25519);
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: myKeyPair,
      remotePublicKey: peerPub,
    );

    final okm = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: utf8.encode(sessionId),
      info: utf8.encode(ymHkdfInfo),
    );
    final okmBytes = Uint8List.fromList(await okm.extractBytes());
    if (okmBytes.length != 96) {
      throw StateError('Unexpected HKDF output length: ${okmBytes.length}');
    }

    return YmSessionKeys(
      c2hKey: Uint8List.sublistView(okmBytes, 0, 32),
      h2cKey: Uint8List.sublistView(okmBytes, 32, 64),
      authKey: Uint8List.sublistView(okmBytes, 64, 96),
    );
  }

  static Future<String> computePasswordProof(
    List<int> authKey,
    String password,
  ) async {
    final input = <int>[...authKey, ...utf8.encode(password)];
    final digest = await _sha256.hash(input);
    return bytesToHex(digest.bytes);
  }

  static Uint8List buildNonce(int counter) {
    final nonce = Uint8List(12);
    ByteData.sublistView(nonce).setUint64(4, counter, Endian.big);
    return nonce;
  }

  static Future<Uint8List> encryptPacket({
    required List<int> key32,
    required int counter,
    required List<int> plaintext,
  }) async {
    final secretBox = await _chacha.encrypt(
      plaintext,
      secretKey: SecretKey(key32),
      nonce: buildNonce(counter),
      aad: const [ymProtocolVersion],
    );

    final cipherText = secretBox.cipherText;
    final macBytes = secretBox.mac.bytes;
    final out = Uint8List(1 + 8 + cipherText.length + macBytes.length);
    out[0] = ymProtocolVersion;
    ByteData.sublistView(out).setUint64(1, counter, Endian.big);
    out.setRange(9, 9 + cipherText.length, cipherText);
    out.setRange(9 + cipherText.length, out.length, macBytes);
    return out;
  }

  static Future<(int, Uint8List)> decryptPacket({
    required List<int> key32,
    required Uint8List packet,
  }) async {
    if (packet.length < ymPacketOverhead) {
      throw FormatException('Encrypted packet too short: ${packet.length}');
    }
    if (packet[0] != ymProtocolVersion) {
      throw FormatException('Unsupported protocol version: ${packet[0]}');
    }

    final counter = ByteData.sublistView(packet).getUint64(1, Endian.big);
    final macStart = packet.length - 16;
    final cipherText = Uint8List.sublistView(packet, 9, macStart);
    final macBytes = Uint8List.sublistView(packet, macStart);

    final plaintext = await _chacha.decrypt(
      SecretBox(cipherText, nonce: buildNonce(counter), mac: Mac(macBytes)),
      secretKey: SecretKey(key32),
      aad: const [ymProtocolVersion],
    );

    return (counter, Uint8List.fromList(plaintext));
  }
}

class YmSessionCipher {
  final Uint8List sendKey;
  final Uint8List recvKey;
  int _sendCounter = 0;
  int? _lastRecvCounter;

  YmSessionCipher.forViewer(YmSessionKeys keys)
      : sendKey = keys.c2hKey,
        recvKey = keys.h2cKey;

  Future<Uint8List> encrypt(List<int> plaintext) async {
    final counter = _sendCounter++;
    return YmCryptoService.encryptPacket(
      key32: sendKey,
      counter: counter,
      plaintext: plaintext,
    );
  }

  Future<Uint8List> decrypt(Uint8List packet) async {
    final (counter, plaintext) = await YmCryptoService.decryptPacket(
      key32: recvKey,
      packet: packet,
    );
    if (_lastRecvCounter != null && counter <= _lastRecvCounter!) {
      throw StateError('Replay or out-of-order counter detected: $counter');
    }
    _lastRecvCounter = counter;
    return plaintext;
  }
}

String bytesToHex(List<int> bytes) {
  final buf = StringBuffer();
  for (final b in bytes) {
    buf.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}

Uint8List hexToBytes(String hex) {
  final clean = hex.trim();
  final out = Uint8List(clean.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}
