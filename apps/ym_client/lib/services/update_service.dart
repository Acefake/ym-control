import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/version.dart';
import 'update_installer.dart';

class UpdateAsset {
  final String name;
  final String url;
  final String sha256;

  const UpdateAsset({
    required this.name,
    required this.url,
    required this.sha256,
  });

  factory UpdateAsset.fromJson(Map<String, dynamic> json) => UpdateAsset(
        name: json['name'] as String? ?? '',
        url: json['url'] as String? ?? '',
        sha256: json['sha256'] as String? ?? '',
      );
}

class UpdateManifest {
  final String version;
  final String tag;
  final String? publishedAt;
  final String releaseUrl;
  final String notes;
  final Map<String, UpdateAsset> assets;

  const UpdateManifest({
    required this.version,
    required this.tag,
    this.publishedAt,
    required this.releaseUrl,
    required this.notes,
    required this.assets,
  });

  factory UpdateManifest.fromJson(Map<String, dynamic> json) {
    final rawAssets = json['assets'];
    final assets = <String, UpdateAsset>{};
    if (rawAssets is Map<String, dynamic>) {
      for (final entry in rawAssets.entries) {
        if (entry.value is Map<String, dynamic>) {
          assets[entry.key] =
              UpdateAsset.fromJson(entry.value as Map<String, dynamic>);
        }
      }
    }
    return UpdateManifest(
      version: json['version'] as String? ?? '0.0.0',
      tag: json['tag'] as String? ?? '',
      publishedAt: json['published_at'] as String?,
      releaseUrl: json['release_url'] as String? ?? '',
      notes: json['notes'] as String? ?? '',
      assets: assets,
    );
  }
}

class UpdateCheckResult {
  final String currentVersion;
  final String latestVersion;
  final bool hasUpdate;
  final String releaseUrl;
  final String notes;
  final UpdateAsset? asset;

  const UpdateCheckResult({
    required this.currentVersion,
    required this.latestVersion,
    required this.hasUpdate,
    required this.releaseUrl,
    required this.notes,
    this.asset,
  });
}

class UpdateInstallOutcome {
  final bool startedInstaller;
  final bool requiresManualStep;
  final String message;

  const UpdateInstallOutcome({
    required this.startedInstaller,
    required this.requiresManualStep,
    required this.message,
  });
}

List<int> _parseSemverTriplet(String raw) {
  var trimmed = raw.trim();
  if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
    trimmed = trimmed.substring(1);
  }
  final core = trimmed.split(RegExp(r'[-+]')).first;
  final parts = core.split('.');
  int part(int i) => i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0;
  return [part(0), part(1), part(2)];
}

int compareSemver(String current, String latest) {
  final a = _parseSemverTriplet(current);
  final b = _parseSemverTriplet(latest);
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return 0;
}

class UpdateService {
  static String platformKey() => currentPlatformKey();

  static bool verifySha256(List<int> bytes, String expectedHex) {
    final expected = expectedHex.trim().toLowerCase();
    if (expected.isEmpty) return false;
    final actual = sha256.convert(bytes).toString().toLowerCase();
    return actual == expected;
  }

  static Future<UpdateCheckResult> checkForUpdate(
    String manifestUrl, {
    http.Client? client,
    String? currentVersion,
    String? platformKeyOverride,
  }) async {
    final ownedClient = client == null;
    final httpClient = client ?? http.Client();
      final curVer = currentVersion ?? ymAppVersion;
      final candidateKeys = platformKeyOverride != null
          ? <String>[platformKeyOverride]
          : preferredPlatformKeys();

      try {
        final resp = await httpClient
            .get(
              Uri.parse(manifestUrl.trim()),
              headers: {'User-Agent': 'ym-control/$curVer'},
            )
            .timeout(const Duration(seconds: 15));

        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw HttpExceptionLike(
            'HTTP ${resp.statusCode} fetching update manifest',
          );
        }

        final json = jsonDecode(resp.body) as Map<String, dynamic>;
        final manifest = UpdateManifest.fromJson(json);
        final cleanCurrent = curVer.replaceFirst(RegExp(r'^[vV]'), '');
        final cleanLatest = manifest.version.replaceFirst(RegExp(r'^[vV]'), '');
        final hasUpdate = compareSemver(cleanCurrent, cleanLatest) < 0;

        UpdateAsset? selected;
        for (final key in candidateKeys) {
          final hit = manifest.assets[key];
          if (hit != null) {
            selected = hit;
            break;
          }
        }

        return UpdateCheckResult(
          currentVersion: cleanCurrent,
          latestVersion: cleanLatest,
          hasUpdate: hasUpdate,
          releaseUrl: manifest.releaseUrl,
          notes: manifest.notes,
          asset: selected,
        );
      } finally {
        if (ownedClient) httpClient.close();
      }
  }

  static Future<UpdateInstallOutcome> downloadAndInstall(
    UpdateAsset asset,
    void Function(double progress, String stage) onProgress,
  ) {
    return downloadAndInstallUpdate(asset, onProgress);
  }
}

class HttpExceptionLike implements Exception {
  final String message;
  const HttpExceptionLike(this.message);

  @override
  String toString() => message;
}
