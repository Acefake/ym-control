import 'package:shared_preferences/shared_preferences.dart';

import '../models/device.dart';
import '../models/version.dart';

class StorageService {
  static const _keyServerUrl = 'ym_server_url';
  static const _keyViewerName = 'ym_viewer_name';
  static const _keyPresetId = 'ym_preset_id';
  static const _keyTouchMode = 'ym_touch_mode';
  static const _keyUpdateUrl = 'ym_update_url';
  static const _keyAutoCheckUpdates = 'ym_auto_check_updates';
  static const _keyHostDeviceId = 'ym_host_device_id';
  static const _keyHostPassword = 'ym_host_password';
  static const _keyHostEnabled = 'ym_host_enabled';
  static const _keyMinimizeToTray = 'ym_minimize_to_tray';
  static const _keyRecentDevices = 'ym_recent_devices';

  Future<ConnectionSettings> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final modeStr = prefs.getString(_keyTouchMode);

    var hostDeviceId = prefs.getString(_keyHostDeviceId) ?? '';
    var hostPassword = prefs.getString(_keyHostPassword) ?? '';
    var changed = false;
    if (hostDeviceId.trim().isEmpty) {
      hostDeviceId = generateHostDeviceId();
      await prefs.setString(_keyHostDeviceId, hostDeviceId);
      changed = true;
    }
    if (hostPassword.trim().isEmpty) {
      hostPassword = generateHostPassword();
      await prefs.setString(_keyHostPassword, hostPassword);
      changed = true;
    }
    if (changed) {
      hostDeviceId = normalizeDeviceId(hostDeviceId);
    }

    final rawServerUrl =
        prefs.getString(_keyServerUrl) ?? 'ws://127.0.0.1:21115/ws';

    return ConnectionSettings(
      serverUrl: normalizeServerUrl(rawServerUrl),
      viewerName: prefs.getString(_keyViewerName) ?? 'ym-client',
      presetId: prefs.getString(_keyPresetId) ?? 'balanced',
      touchMode: modeStr == 'trackpad'
          ? TouchInputMode.trackpad
          : TouchInputMode.directTouch,
      updateUrl: prefs.getString(_keyUpdateUrl) ?? ymDefaultUpdateUrl,
      autoCheckUpdates: prefs.getBool(_keyAutoCheckUpdates) ?? true,
      hostDeviceId: hostDeviceId,
      hostPassword: hostPassword,
      hostEnabled: prefs.getBool(_keyHostEnabled) ?? true,
      minimizeToTray: prefs.getBool(_keyMinimizeToTray) ?? true,
    );
  }

  Future<void> saveSettings(ConnectionSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyServerUrl, normalizeServerUrl(settings.serverUrl));
    await prefs.setString(_keyViewerName, settings.viewerName.trim());
    await prefs.setString(_keyPresetId, settings.presetId);
    await prefs.setString(
      _keyTouchMode,
      settings.touchMode == TouchInputMode.trackpad ? 'trackpad' : 'direct',
    );
    await prefs.setString(_keyUpdateUrl, settings.updateUrl.trim());
    await prefs.setBool(_keyAutoCheckUpdates, settings.autoCheckUpdates);
    await prefs.setString(
      _keyHostDeviceId,
      normalizeDeviceId(settings.hostDeviceId),
    );
    await prefs.setString(_keyHostPassword, settings.hostPassword);
    await prefs.setBool(_keyHostEnabled, settings.hostEnabled);
    await prefs.setBool(_keyMinimizeToTray, settings.minimizeToTray);
  }

  Future<List<SavedDevice>> loadRecentDevices() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyRecentDevices);
    if (raw == null || raw.isEmpty) return [];
    try {
      return SavedDevice.decodeList(raw);
    } catch (_) {
      return [];
    }
  }

  Future<List<SavedDevice>> upsertRecentDevice(SavedDevice device) async {
    final list = await loadRecentDevices();
    list.removeWhere(
      (d) => normalizeDeviceId(d.deviceId) == normalizeDeviceId(device.deviceId),
    );
    list.insert(0, device);
    if (list.length > 12) {
      list.removeRange(12, list.length);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyRecentDevices, SavedDevice.encodeList(list));
    return list;
  }

  Future<List<SavedDevice>> removeRecentDevice(String deviceId) async {
    final list = await loadRecentDevices();
    list.removeWhere(
      (d) => normalizeDeviceId(d.deviceId) == normalizeDeviceId(deviceId),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyRecentDevices, SavedDevice.encodeList(list));
    return list;
  }
}
