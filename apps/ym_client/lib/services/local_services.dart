import 'package:material_ui/material_ui.dart';

import '../models/device.dart';
import 'local_services_web.dart'
    if (dart.library.io) 'local_services_io.dart' as impl;

enum HostServiceStatus {
  unsupported,
  stopped,
  starting,
  online,
  reconnecting,
  binaryMissing,
  error,
}

enum LocalServerStatus {
  unsupported,
  stopped,
  starting,
  running,
  binaryMissing,
  error,
}

abstract class LocalServicesController extends ChangeNotifier {
  bool get isDesktopSupported;
  HostServiceStatus get hostStatus;
  String get hostStatusMessage;
  LocalServerStatus get serverStatus;
  String get serverStatusMessage;
  List<String> get lanServerUrls;
  List<String> get logs;
  String? get lastHostError;

  void clearLogs();
  Future<void> ensureLocalServerAndStartHost(ConnectionSettings settings);
  Future<void> startHost(ConnectionSettings settings);
  Future<void> stopHost();
  Future<void> startLocalServer();
  Future<void> stopLocalServer();
}

LocalServicesController createLocalServicesController() =>
    impl.createLocalServicesControllerImpl();
