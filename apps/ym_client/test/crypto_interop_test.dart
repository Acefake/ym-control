import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ym_client/models/protocol.dart';
import 'package:ym_client/services/crypto_service.dart';

void main() {
  group('Rust/Dart crypto interoperability', () {
    test('matches exact Rust ym-protocol deterministic test vector', () async {
      final hostSecret = List<int>.filled(32, 0x11);
      final viewerSecret = List<int>.filled(32, 0x22);
      const sessionId = 'sess-interop-v1';
      final plaintext = utf8.encode('ym-control-e2e-vector-v1');
      const password = 'demo1234';

      const expectedHostPub =
          '7b4e909bbe7ffe44c465a220037d608ee35897d31ef972f07f74892cb0f73f13';
      const expectedViewerPub =
          '0faa684ed28867b97f4a6a2dee5df8ce974e76b7018e3f22a1c4cf2678570f20';
      const expectedC2h =
          '2db207fb4deade5d001760488fb57e5ab3a821e8df5f8b240113fe1d41a8eccc';
      const expectedH2c =
          '9289a297b0eee428e54b218c091c3b7b7e17467f5e36429b91b95062225e87c6';
      const expectedAuth =
          '6f6bbda920836b9177f6dd86e3103b1e3246bd87dfb42e4f5d84dbf54e2ea8e2';
      const expectedProof =
          '85c523e4906ae653de09cec357fdbc7fe91ac03631d264c7f5bc0951c76aa864';
      const expectedPacket =
          '010000000000000000cc88b78658a57b5a2e6569cf973a2b980436578e9f219181f91a5e46b44ea0ead211cedf209d7f71';

      final hostKp = await YmCryptoService.keyPairFromSeed(hostSecret);
      final viewerKp = await YmCryptoService.keyPairFromSeed(viewerSecret);
      expect(bytesToHex(hostKp.publicBytes), expectedHostPub);
      expect(bytesToHex(viewerKp.publicBytes), expectedViewerPub);

      final keys = await YmCryptoService.deriveSessionKeys(
        myKeyPair: viewerKp.keyPair,
        peerPublicBytes: hostKp.publicBytes,
        sessionId: sessionId,
      );
      expect(bytesToHex(keys.c2hKey), expectedC2h);
      expect(bytesToHex(keys.h2cKey), expectedH2c);
      expect(bytesToHex(keys.authKey), expectedAuth);

      final proof = await YmCryptoService.computePasswordProof(
        keys.authKey,
        password,
      );
      expect(proof, expectedProof);

      final packet = await YmCryptoService.encryptPacket(
        key32: keys.c2hKey,
        counter: 0,
        plaintext: plaintext,
      );
      expect(bytesToHex(packet), expectedPacket);

      final (counter, decrypted) = await YmCryptoService.decryptPacket(
        key32: keys.c2hKey,
        packet: hexToBytes(expectedPacket),
      );
      expect(counter, 0);
      expect(utf8.decode(decrypted), 'ym-control-e2e-vector-v1');
    });

    test('VideoFrameHeader and RelayEnvelope binary roundtrip', () {
      const header = VideoFrameHeader(
        codec: 1,
        isKeyframe: true,
        screenWidth: 1280,
        screenHeight: 720,
        rectX: 0,
        rectY: 0,
        rectW: 1280,
        rectH: 720,
        timestampUs: 987654321,
        frameSeq: 42,
      );
      final decoded = VideoFrameHeader.decode(header.encode());
      expect(decoded.codecName, 'jpeg');
      expect(decoded.isKeyframe, isTrue);
      expect(decoded.screenWidth, 1280);
      expect(decoded.screenHeight, 720);
      expect(decoded.timestampUs, 987654321);
      expect(decoded.frameSeq, 42);

      final wrapped = RelayEnvelope.wrap(
        'session-123',
        Uint8List.fromList([1, 2, 3, 4]),
      );
      final unwrapped = RelayEnvelope.unwrap(wrapped);
      expect(unwrapped.sessionId, 'session-123');
      expect(unwrapped.payload, equals([1, 2, 3, 4]));
    });
  });
}
