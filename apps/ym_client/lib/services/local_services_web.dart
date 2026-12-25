import '../models/device.dart';
import 'local_services.dart';

class _WebLocalServicesController extends LocalServicesController {
  @override
  bool get isDesktopSupported => false;

  @override
  HostServiceStatus get hostStatus => HostServiceStatus.unsupported;

  @override
  String get hostStatusMessage => 'Web 端仅支持作为主控端使用';

  @override
  LocalServerStatus get serverStatus => LocalServerStatus.unsupported;

  @override
  String get serverStatusMessage => 'Web 端不支持启动本机中继服务';

  @override
  List<String> get lanServerUrls => const [];

  @override
  List<String> get logs => const [];

  @override
  String? get lastHostError => null;

  @override
  void clearLogs() {}

  @override
  Future<void> ensureLocalServerAndStartHost(
      ConnectionSettings settings) async {}

  @override
  Future<void> startHost(ConnectionSettings settings) async {}

  @override
  Future<void> stopHost() async {}

  @override
  Future<void> startLocalServer() async {}

  @override
  Future<void> stopLocalServer() async {}
}

LocalServicesController createLocalServicesControllerImpl() =>
    _WebLocalServicesController();
