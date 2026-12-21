import 'update_service.dart';

String currentPlatformKeyImpl() => 'web';

List<String> preferredPlatformKeysImpl() => const ['web'];

Future<UpdateInstallOutcome> downloadAndInstallUpdateImpl(
  UpdateAsset asset,
  void Function(double progress, String stage) onProgress,
) async {
  return const UpdateInstallOutcome(
    startedInstaller: false,
    requiresManualStep: true,
    message: 'Web 版本只需刷新页面或部署最新 web.zip 静态包即可完成更新。',
  );
}
