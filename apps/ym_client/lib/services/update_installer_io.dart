import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'update_service.dart';

const MethodChannel _androidUpdaterChannel = MethodChannel('com.ymcontrol/updater');

String currentPlatformKeyImpl() {
  if (Platform.isWindows) return 'windows-x64';
  if (Platform.isMacOS) return 'macos-arm64';
  if (Platform.isLinux) return 'linux-x64';
  if (Platform.isAndroid) return 'android';
  if (Platform.isIOS) return 'ios';
  return 'unknown';
}

List<String> preferredPlatformKeysImpl() {
  if (Platform.isWindows) {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final hasUninstaller = File('$exeDir\\unins000.exe').existsSync();
    return hasUninstaller
        ? const ['windows-x64-setup', 'windows-x64']
        : const ['windows-x64', 'windows-x64-setup'];
  }
  if (Platform.isMacOS) return const ['macos-arm64', 'macos-arm64-dmg'];
  if (Platform.isLinux) return const ['linux-x64'];
  if (Platform.isAndroid) return const ['android'];
  if (Platform.isIOS) return const ['ios'];
  return const ['unknown'];
}

Future<UpdateInstallOutcome> downloadAndInstallUpdateImpl(
  UpdateAsset asset,
  void Function(double progress, String stage) onProgress,
) async {
  if (Platform.isIOS) {
    return UpdateInstallOutcome(
      startedInstaller: false,
      requiresManualStep: true,
      message: 'iOS 需通过 App Store / TestFlight 或重新侧载安装新版本。',
    );
  }

  onProgress(0.0, '正在连接下载源...');
  final tempDir = await getTemporaryDirectory();
  final safeName = asset.name.isEmpty ? 'ym-control-update.bin' : asset.name;
  final outFile = File('${tempDir.path}${Platform.pathSeparator}$safeName');

  final client = http.Client();
  IOSink? sink;
  try {
    final req = http.Request('GET', Uri.parse(asset.url));
    final streamed = await client.send(req).timeout(const Duration(seconds: 30));
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw HttpExceptionLike('下载失败（HTTP ${streamed.statusCode}）');
    }

    final totalBytes = streamed.contentLength ?? 0;
    var receivedBytes = 0;
    final hashSink = _DigestAccumulator();
    final digestStream = sha256.startChunkedConversion(hashSink);
    sink = outFile.openWrite();

    await for (final chunk in streamed.stream) {
      sink.add(chunk);
      digestStream.add(chunk);
      receivedBytes += chunk.length;
      if (totalBytes > 0) {
        final p = (receivedBytes / totalBytes).clamp(0.0, 1.0);
        final mbDone = (receivedBytes / 1048576).toStringAsFixed(1);
        final mbTotal = (totalBytes / 1048576).toStringAsFixed(1);
        onProgress(p, '正在下载 $mbDone / $mbTotal MB...');
      } else {
        final mbDone = (receivedBytes / 1048576).toStringAsFixed(1);
        onProgress(0.5, '已下载 $mbDone MB...');
      }
    }
    await sink.flush();
    await sink.close();
    sink = null;
    digestStream.close();

    onProgress(1.0, '正在校验 SHA-256...');
    final expected = asset.sha256.trim().toLowerCase();
    final actual = hashSink.digest?.toString().toLowerCase() ?? '';
    if (expected.isEmpty || actual != expected) {
      if (await outFile.exists()) await outFile.delete();
      throw StateError('SHA-256 校验失败：安装包可能已损坏或被篡改');
    }
  } catch (e) {
    await sink?.close();
    if (await outFile.exists()) {
      await outFile.delete();
    }
    rethrow;
  } finally {
    client.close();
  }

  if (Platform.isAndroid) {
    onProgress(1.0, '正在拉起系统安装器...');
    final ok = await _androidUpdaterChannel.invokeMethod<bool>(
      'installApk',
      {'path': outFile.path},
    );
    return UpdateInstallOutcome(
      startedInstaller: ok ?? false,
      requiresManualStep: !(ok ?? false),
      message: (ok ?? false)
          ? '已启动系统安装器，请按提示完成更新。'
          : '未能自动启动安装器，安装包已保存至：${outFile.path}',
    );
  }

  if (Platform.isWindows) {
    if (outFile.path.toLowerCase().endsWith('.exe')) {
      return _installWindowsSetupExe(outFile, onProgress);
    }
    return _installWindowsZip(outFile, tempDir, onProgress);
  }

  if (Platform.isMacOS || Platform.isLinux) {
    return _installUnixTarball(outFile, tempDir, onProgress);
  }

  return UpdateInstallOutcome(
    startedInstaller: false,
    requiresManualStep: true,
    message: '安装包已下载并校验完成：${outFile.path}',
  );
}

Future<UpdateInstallOutcome> _installWindowsSetupExe(
  File exeFile,
  void Function(double progress, String stage) onProgress,
) async {
  onProgress(1.0, '即将退出并启动安装程序完成升级...');
  await Process.start(
    exeFile.path,
    const [
      '/VERYSILENT',
      '/SUPPRESSMSGBOXES',
      '/NORESTART',
      '/CLOSEAPPLICATIONS',
      '/RESTARTAPPLICATIONS',
    ],
    mode: ProcessStartMode.detached,
  );
  Timer(const Duration(milliseconds: 300), () => exit(0));

  return const UpdateInstallOutcome(
    startedInstaller: true,
    requiresManualStep: false,
    message: '已启动静默安装程序，完成后将自动重启。',
  );
}

Future<UpdateInstallOutcome> _installWindowsZip(
  File zipFile,
  Directory tempDir,
  void Function(double progress, String stage) onProgress,
) async {
  final currentExe = File(Platform.resolvedExecutable);
  final appDir = currentExe.parent.path;
  final scriptFile = File('${tempDir.path}\\apply_update.ps1');

  final script = '''
\$ErrorActionPreference = 'SilentlyContinue'
\$targetPid = $pid
while (Get-Process -Id \$targetPid -ErrorAction SilentlyContinue) {
  Start-Sleep -Milliseconds 300
}
Expand-Archive -Path '${zipFile.path.replaceAll("'", "''")}' -DestinationPath '${appDir.replaceAll("'", "''")}' -Force
Start-Process -FilePath '${currentExe.path.replaceAll("'", "''")}'
Remove-Item -Path '${zipFile.path.replaceAll("'", "''")}' -Force
''';

  await scriptFile.writeAsString(script);
  onProgress(1.0, '即将退出并自动替换重启...');
  await Process.start(
    'powershell.exe',
    [
      '-WindowStyle',
      'Hidden',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      scriptFile.path,
    ],
    mode: ProcessStartMode.detached,
  );
  Timer(const Duration(milliseconds: 200), () => exit(0));

  return const UpdateInstallOutcome(
    startedInstaller: true,
    requiresManualStep: false,
    message: '正在应用更新并自动重启...',
  );
}

Future<UpdateInstallOutcome> _installUnixTarball(
  File tarFile,
  Directory tempDir,
  void Function(double progress, String stage) onProgress,
) async {
  final staging = Directory('${tempDir.path}/ym_update_stage');
  if (await staging.exists()) {
    await staging.delete(recursive: true);
  }
  await staging.create(recursive: true);

  onProgress(1.0, '正在解压更新包...');
  final extract = await Process.run('tar', ['-xzf', tarFile.path, '-C', staging.path]);
  if (extract.exitCode != 0) {
    return UpdateInstallOutcome(
      startedInstaller: false,
      requiresManualStep: true,
      message: '已校验下载完成，但自动解压失败，请手动解压：${tarFile.path}',
    );
  }

  final currentExe = File(Platform.resolvedExecutable);
  final installDir = currentExe.parent;
  final isMacApp = Platform.isMacOS && currentExe.path.contains('.app/Contents/MacOS/');

  if (isMacApp) {
    final appMarker = '.app/Contents/MacOS/';
    final idx = currentExe.path.indexOf(appMarker);
    final appPath = currentExe.path.substring(0, idx + 4);
    final appParent = Directory(appPath).parent;
    final foundApp = staging
        .listSync(recursive: true)
        .whereType<Directory>()
        .where((d) => d.path.endsWith('.app'))
        .firstOrNull;
    if (foundApp != null && await _isDirectoryWritable(appParent)) {
      final scriptFile = File('${tempDir.path}/apply_update.sh');
      final sh = '''#!/bin/sh
TARGET_PID=$pid
while kill -0 "\$TARGET_PID" 2>/dev/null; do
  sleep 0.3
done
rm -rf "$appPath"
cp -R "${foundApp.path}" "$appPath"
open "$appPath"
rm -rf "${staging.path}" "${tarFile.path}"
''';
      await scriptFile.writeAsString(sh);
      await Process.run('chmod', ['+x', scriptFile.path]);
      await Process.start('/bin/sh', [scriptFile.path], mode: ProcessStartMode.detached);
      Timer(const Duration(milliseconds: 200), () => exit(0));
      return const UpdateInstallOutcome(
        startedInstaller: true,
        requiresManualStep: false,
        message: '正在替换应用并自动重启...',
      );
    }
  } else if (await _isDirectoryWritable(installDir)) {
    return UpdateInstallOutcome(
      startedInstaller: false,
      requiresManualStep: true,
      message: '新版本已下载、校验并解压至：${staging.path}\n请关闭应用后用解压文件替换或运行 CLI --self-update。',
    );
  }

  return UpdateInstallOutcome(
    startedInstaller: false,
    requiresManualStep: true,
    message: '新版本已下载并校验完成：${tarFile.path}\n当前目录无写入权限，请手动覆盖更新。',
  );
}

Future<bool> _isDirectoryWritable(Directory dir) async {
  try {
    final probe = File('${dir.path}${Platform.pathSeparator}.ym_write_probe');
    await probe.writeAsString('');
    await probe.delete();
    return true;
  } catch (_) {
    return false;
  }
}

class _DigestAccumulator implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) {
    digest = data;
  }

  @override
  void close() {}
}
