import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _VersionNative = ffi.Pointer<Utf8> Function();
typedef _VersionDart = ffi.Pointer<Utf8> Function();

String? loadRustCoreVersion() {
  final candidates = <String>[
    if (Platform.isLinux) ...[
      'libym_ffi.so',
      '../../target/debug/libym_ffi.so',
      '../../target/release/libym_ffi.so',
    ],
    if (Platform.isMacOS) ...[
      'libym_ffi.dylib',
      '../../target/debug/libym_ffi.dylib',
      '../../target/release/libym_ffi.dylib',
    ],
    if (Platform.isWindows) ...[
      'ym_ffi.dll',
      r'..\..\target\debug\ym_ffi.dll',
      r'..\..\target\release\ym_ffi.dll',
    ],
    if (Platform.isAndroid) 'libym_ffi.so',
  ];

  for (final path in candidates) {
    try {
      final lib = ffi.DynamicLibrary.open(path);
      final fn = lib.lookupFunction<_VersionNative, _VersionDart>('ym_ffi_version');
      return fn().toDartString();
    } catch (_) {
      // Optional native accelerator library; gracefully falls back to Dart cryptography.
    }
  }

  if (Platform.isIOS) {
    try {
      final lib = ffi.DynamicLibrary.process();
      final fn = lib.lookupFunction<_VersionNative, _VersionDart>('ym_ffi_version');
      return fn().toDartString();
    } catch (_) {
      return null;
    }
  }
  return null;
}
