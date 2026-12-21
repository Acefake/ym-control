import 'native_bridge_web.dart'
    if (dart.library.io) 'native_bridge_io.dart' as impl;

class NativeBridge {
  static String? get rustCoreVersion => impl.loadRustCoreVersion();
  static bool get isNativeLoaded => rustCoreVersion != null;
}
