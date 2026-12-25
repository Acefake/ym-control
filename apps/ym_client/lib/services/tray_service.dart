import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class TrayService {
  static const MethodChannel _channel = MethodChannel('com.ymcontrol/tray');
  static Future<void> Function()? _onQuitRequested;
  static bool _handlerRegistered = false;

  static void setQuitHandler(Future<void> Function() onQuit) {
    if (kIsWeb) return;
    _onQuitRequested = onQuit;
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    try {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onQuitRequested') {
          try {
            await _onQuitRequested?.call();
          } catch (_) {}
          await quitApp();
        }
      });
    } catch (_) {
      // Ignore on unsupported platforms / test environments.
    }
  }

  static Future<void> setMinimizeToTray(bool enabled) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('setMinimizeToTray', enabled);
    } catch (_) {}
  }

  static Future<void> setTooltip(String tooltip) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('setTooltip', tooltip);
    } catch (_) {}
  }

  static Future<void> hideToTray() async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('hideToTray');
    } catch (_) {}
  }

  static Future<void> quitApp() async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('quitApp');
    } catch (_) {}
  }
}
