import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ym_client/services/update_service.dart';

void main() {
  group('UpdateService', () {
    test('compareSemver handles v prefix, multi-digit, and suffixes', () {
      expect(compareSemver('0.1.0', '0.2.0'), lessThan(0));
      expect(compareSemver('v0.2.0', '0.10.0'), lessThan(0));
      expect(compareSemver('1.0.0', 'v1.0.0'), 0);
      expect(compareSemver('1.2.3-beta.1', '1.2.3'), 0);
      expect(compareSemver('2.0.0', '1.9.9'), greaterThan(0));
    });

    test('verifySha256 checks exact digest', () {
      final bytes = utf8.encode('ym-control-update-payload');
      final digest = sha256.convert(bytes).toString();
      expect(UpdateService.verifySha256(bytes, digest), isTrue);
      expect(UpdateService.verifySha256(bytes, digest.toUpperCase()), isTrue);
      expect(UpdateService.verifySha256(bytes, '00' * 32), isFalse);
      expect(UpdateService.verifySha256(bytes, ''), isFalse);
    });

    test('checkForUpdate parses latest.json and selects windows setup asset',
        () async {
      final mockClient = MockClient((req) async {
        expect(req.url.toString(), 'https://example.com/latest.json');
        return http.Response(
          jsonEncode({
            'version': '0.2.0',
            'tag': 'v0.2.0',
            'published_at': '2026-12-21T00:00:00Z',
            'release_url': 'https://example.com/releases/v0.2.0',
            'notes': 'Auto update support',
            'assets': {
              'windows-x64': {
                'name': 'ym-control-v0.2.0-windows-x64.zip',
                'url': 'https://example.com/win.zip',
                'sha256': 'abcd1234',
              },
              'windows-x64-setup': {
                'name': 'ym-control-v0.2.0-windows-x64-setup.exe',
                'url': 'https://example.com/win-setup.exe',
                'sha256': 'ef567890',
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final setupRes = await UpdateService.checkForUpdate(
        'https://example.com/latest.json',
        client: mockClient,
        currentVersion: '0.1.1',
        platformKeyOverride: 'windows-x64-setup',
      );
      expect(setupRes.hasUpdate, isTrue);
      expect(setupRes.latestVersion, '0.2.0');
      expect(setupRes.asset?.name, 'ym-control-v0.2.0-windows-x64-setup.exe');
      expect(setupRes.asset?.sha256, 'ef567890');

      final zipRes = await UpdateService.checkForUpdate(
        'https://example.com/latest.json',
        client: mockClient,
        currentVersion: '0.1.1',
        platformKeyOverride: 'windows-x64',
      );
      expect(zipRes.asset?.name, 'ym-control-v0.2.0-windows-x64.zip');
    });
  });
}
