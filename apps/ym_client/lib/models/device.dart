import 'dart:convert';
import 'dart:math';

import 'version.dart';

enum TouchInputMode {
  directTouch,
  trackpad,
}

class QualityPreset {
  final String id;
  final String label;
  final int quality;
  final int maxFps;

  const QualityPreset({
    required this.id,
    required this.label,
    required this.quality,
    required this.maxFps,
  });

  static const List<QualityPreset> presets = [
    QualityPreset(id: 'eco', label: '省流 (15 FPS)', quality: 45, maxFps: 15),
    QualityPreset(id: 'balanced', label: '均衡 (30 FPS)', quality: 70, maxFps: 30),
    QualityPreset(id: 'sharp', label: '高清 (45 FPS)', quality: 88, maxFps: 45),
    QualityPreset(id: 'ultra', label: '极清 (60 FPS)', quality: 95, maxFps: 60),
  ];

  static QualityPreset byId(String id) {
    return presets.firstWhere(
      (p) => p.id == id,
      orElse: () => presets[1],
    );
  }
}

class SavedDevice {
  final String deviceId;
  final String alias;
  final String? os;
  final DateTime lastConnected;

  const SavedDevice({
    required this.deviceId,
    required this.alias,
    this.os,
    required this.lastConnected,
  });

  String get formattedId => formatDeviceId(deviceId);

  Map<String, dynamic> toJson() => {
        'device_id': deviceId,
        'alias': alias,
        'os': os,
        'last_connected': lastConnected.toIso8601String(),
      };

  factory SavedDevice.fromJson(Map<String, dynamic> json) => SavedDevice(
        deviceId: json['device_id'] as String? ?? '',
        alias: json['alias'] as String? ?? '',
        os: json['os'] as String?,
        lastConnected:
            DateTime.tryParse(json['last_connected'] as String? ?? '') ??
                DateTime.now(),
      );

  static String encodeList(List<SavedDevice> devices) =>
      jsonEncode(devices.map((d) => d.toJson()).toList());

  static List<SavedDevice> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(SavedDevice.fromJson)
        .toList();
  }
}

class ConnectionSettings {
  final String serverUrl;
  final String viewerName;
  final String presetId;
  final TouchInputMode touchMode;
  final String updateUrl;
  final bool autoCheckUpdates;
  final String hostDeviceId;
  final String hostPassword;
  final bool hostEnabled;
  final bool minimizeToTray;

  const ConnectionSettings({
    this.serverUrl = 'ws://127.0.0.1:21115/ws',
    this.viewerName = 'ym-client',
    this.presetId = 'balanced',
    this.touchMode = TouchInputMode.directTouch,
    this.updateUrl = ymDefaultUpdateUrl,
    this.autoCheckUpdates = true,
    this.hostDeviceId = '',
    this.hostPassword = '',
    this.hostEnabled = true,
    this.minimizeToTray = true,
  });

  QualityPreset get preset => QualityPreset.byId(presetId);

  ConnectionSettings copyWith({
    String? serverUrl,
    String? viewerName,
    String? presetId,
    TouchInputMode? touchMode,
    String? updateUrl,
    bool? autoCheckUpdates,
    String? hostDeviceId,
    String? hostPassword,
    bool? hostEnabled,
    bool? minimizeToTray,
  }) {
    return ConnectionSettings(
      serverUrl: serverUrl ?? this.serverUrl,
      viewerName: viewerName ?? this.viewerName,
      presetId: presetId ?? this.presetId,
      touchMode: touchMode ?? this.touchMode,
      updateUrl: updateUrl ?? this.updateUrl,
      autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
      hostDeviceId: hostDeviceId ?? this.hostDeviceId,
      hostPassword: hostPassword ?? this.hostPassword,
      hostEnabled: hostEnabled ?? this.hostEnabled,
      minimizeToTray: minimizeToTray ?? this.minimizeToTray,
    );
  }
}

class SessionStats {
  final double rttMs;
  final double fps;
  final double mbps;
  final int width;
  final int height;
  final String codec;
  final int frameCount;

  const SessionStats({
    this.rttMs = 0,
    this.fps = 0,
    this.mbps = 0,
    this.width = 0,
    this.height = 0,
    this.codec = '-',
    this.frameCount = 0,
  });

  SessionStats copyWith({
    double? rttMs,
    double? fps,
    double? mbps,
    int? width,
    int? height,
    String? codec,
    int? frameCount,
  }) {
    return SessionStats(
      rttMs: rttMs ?? this.rttMs,
      fps: fps ?? this.fps,
      mbps: mbps ?? this.mbps,
      width: width ?? this.width,
      height: height ?? this.height,
      codec: codec ?? this.codec,
      frameCount: frameCount ?? this.frameCount,
    );
  }
}

String normalizeDeviceId(String raw) =>
    raw.replaceAll(RegExp(r'[\s-]+'), '');

String formatDeviceId(String raw) {
  final clean = normalizeDeviceId(raw);
  if (clean.length == 9 && RegExp(r'^\d{9}$').hasMatch(clean)) {
    return '${clean.substring(0, 3)} ${clean.substring(3, 6)} ${clean.substring(6, 9)}';
  }
  return clean;
}

String generateHostDeviceId() {
  final rng = Random.secure();
  final num = 100000000 + rng.nextInt(900000000);
  return num.toString();
}

String generateHostPassword([int len = 6]) {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789abcdefghjkmnpqrstuvwxyz';
  final rng = Random.secure();
  return List.generate(len, (_) => alphabet[rng.nextInt(alphabet.length)])
      .join();
}

String normalizeServerUrl(String raw) {
  var value = raw.trim();
  if (value.isEmpty) {
    return 'ws://127.0.0.1:21115/ws';
  }

  final lower = value.toLowerCase();
  if (lower.startsWith('https://')) {
    value = 'wss://${value.substring(8)}';
  } else if (lower.startsWith('http://')) {
    value = 'ws://${value.substring(7)}';
  } else if (!value.contains('://')) {
    final stripped = value.replaceFirst(RegExp(r'^/+'), '');
    final hostPart = stripped.split('/').first;
    final hostLower = hostPart.toLowerCase();
    final isLocal = hostLower == 'localhost' ||
        hostLower.startsWith('localhost:') ||
        hostLower.startsWith('[::1]');
    final isIpv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}(:\d+)?$').hasMatch(hostPart);
    final portMatch = RegExp(r':(\d+)$').firstMatch(hostPart);
    final hasNon443Port =
        portMatch != null && portMatch.group(1) != '443';
    final scheme = (isLocal || isIpv4 || hasNon443Port) ? 'ws' : 'wss';
    value = '$scheme://$stripped';
  }

  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty) {
    return value;
  }
  if (uri.path.isEmpty || uri.path == '/') {
    return uri.replace(path: '/ws').toString();
  }
  return uri.toString();
}

Uri? serverHealthUri(String raw) {
  final normalized = normalizeServerUrl(raw);
  final uri = Uri.tryParse(normalized);
  if (uri == null || uri.host.isEmpty) return null;
  final scheme = switch (uri.scheme.toLowerCase()) {
    'wss' => 'https',
    'ws' => 'http',
    _ => '',
  };
  if (scheme.isEmpty) return null;
  return uri.replace(
    scheme: scheme,
    path: '/health',
    query: null,
    fragment: null,
  );
}

bool isLocalhostServerUrl(String raw) {
  final normalized = normalizeServerUrl(raw);
  final uri = Uri.tryParse(normalized);
  if (uri == null) return false;
  final host = uri.host.toLowerCase();
  return host == '127.0.0.1' || host == 'localhost' || host == '::1';
}
