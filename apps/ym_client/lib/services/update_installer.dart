import 'update_service.dart';
import 'update_installer_web.dart'
    if (dart.library.io) 'update_installer_io.dart' as impl;

String currentPlatformKey() => impl.currentPlatformKeyImpl();

List<String> preferredPlatformKeys() => impl.preferredPlatformKeysImpl();

Future<UpdateInstallOutcome> downloadAndInstallUpdate(
  UpdateAsset asset,
  void Function(double progress, String stage) onProgress,
) {
  return impl.downloadAndInstallUpdateImpl(asset, onProgress);
}
