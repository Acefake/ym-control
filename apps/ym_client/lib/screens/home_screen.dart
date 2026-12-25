import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/device.dart';
import '../services/local_services.dart';
import '../services/native_bridge.dart';
import '../services/storage_service.dart';
import '../services/tray_service.dart';
import '../services/update_service.dart';
import '../widgets/update_dialog.dart';
import 'session_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  final StorageService storage;
  final LocalServicesController? localServices;

  const HomeScreen({
    super.key,
    required this.storage,
    this.localServices,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _deviceIdController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  late final LocalServicesController _services;
  late final bool _ownsServices;

  ConnectionSettings _settings = const ConnectionSettings();
  List<SavedDevice> _recentDevices = [];
  UpdateCheckResult? _availableUpdate;
  bool _updateDismissed = false;
  bool _obscurePassword = true;
  bool _obscureHostPassword = false;
  bool _loading = true;
  bool _servicesDisposed = false;

  @override
  void initState() {
    super.initState();
    _ownsServices = widget.localServices == null;
    _services = widget.localServices ?? createLocalServicesController();
    _services.addListener(_syncTrayTooltip);
    _load();
  }

  void _syncTrayTooltip() {
    if (!_services.isDesktopSupported || _servicesDisposed) return;
    final id = formatDeviceId(_settings.hostDeviceId);
    final label = id.isEmpty ? 'YM Control' : 'YM Control · $id';
    TrayService.setTooltip('$label · ${_services.hostStatusMessage}');
  }

  Future<void> _load() async {
    final settings = await widget.storage.loadSettings();
    final recent = await widget.storage.loadRecentDevices();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _recentDevices = recent;
      _loading = false;
    });
    if (_services.isDesktopSupported) {
      TrayService.setQuitHandler(() async {
        if (!_servicesDisposed && _ownsServices) {
          _servicesDisposed = true;
          _services.removeListener(_syncTrayTooltip);
          _services.dispose();
        }
      });
      TrayService.setMinimizeToTray(settings.minimizeToTray);
      _syncTrayTooltip();
      _services.ensureLocalServerAndStartHost(settings);
    }
    if (settings.autoCheckUpdates && settings.updateUrl.trim().isNotEmpty) {
      _checkUpdateSilently(settings.updateUrl);
    }
  }

  Future<void> _checkUpdateSilently(String url) async {
    try {
      final res = await UpdateService.checkForUpdate(url);
      if (!mounted || !res.hasUpdate) return;
      setState(() {
        _availableUpdate = res;
        _updateDismissed = false;
      });
    } catch (_) {
      // Ignore silent background update check failures (e.g., offline / no release yet).
    }
  }

  @override
  void dispose() {
    _deviceIdController.dispose();
    _passwordController.dispose();
    _services.removeListener(_syncTrayTooltip);
    if (_ownsServices && !_servicesDisposed) {
      _servicesDisposed = true;
      _services.dispose();
    }
    super.dispose();
  }

  Future<void> _updateSettingsAndSyncHost(ConnectionSettings updated) async {
    await widget.storage.saveSettings(updated);
    if (!mounted) return;
    setState(() => _settings = updated);
    if (_services.isDesktopSupported) {
      TrayService.setMinimizeToTray(updated.minimizeToTray);
      _syncTrayTooltip();
      await _services.ensureLocalServerAndStartHost(updated);
    }
  }

  Future<void> _copyText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制$label：$text')),
    );
  }

  Future<void> _refreshHostPassword() async {
    final updated = _settings.copyWith(hostPassword: generateHostPassword());
    await _updateSettingsAndSyncHost(updated);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已刷新随机访问密码')),
    );
  }

  void _promptCustomHostPassword() {
    final controller = TextEditingController(text: _settings.hostPassword);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('设置自定义访问密码'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '访问密码（至少 4 位）',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final next = controller.text.trim();
              if (next.length < 4) return;
              Navigator.of(ctx).pop();
              await _updateSettingsAndSyncHost(
                _settings.copyWith(hostPassword: next),
              );
            },
            child: const Text('保存并重启被控'),
          ),
        ],
      ),
    );
  }

  Future<void> _connectTo(String rawId, String password) async {
    final cleanId = normalizeDeviceId(rawId);
    if (cleanId.isEmpty) return;

    final action = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => SessionScreen(
          settings: _settings,
          targetDeviceId: cleanId,
          password: password,
          onAuthenticated: (hostName, os) async {
            final updated = await widget.storage.upsertRecentDevice(
              SavedDevice(
                deviceId: cleanId,
                alias: hostName,
                os: os,
                lastConnected: DateTime.now(),
              ),
            );
            if (!mounted) return;
            setState(() => _recentDevices = updated);
          },
        ),
      ),
    );
    if (action == 'open_settings' && mounted) {
      await _openSettings();
    }
  }

  void _openDiagnosticsDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.terminal, size: 20),
            SizedBox(width: 8),
            Text('被控服务诊断日志'),
          ],
        ),
        content: SizedBox(
          width: 680,
          height: 360,
          child: ListenableBuilder(
            listenable: _services,
            builder: (context, _) {
              final logs = _services.logs;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '当前信令服务器：${normalizeServerUrl(_settings.serverUrl)}\n状态：${_services.hostStatusMessage}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                        ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: logs.isEmpty
                          ? const Center(
                              child: Text(
                                '暂无日志输出',
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                ),
                              ),
                            )
                          : ListView.builder(
                              itemCount: logs.length,
                              itemBuilder: (_, idx) => SelectableText(
                                logs[idx],
                                style: const TextStyle(
                                  color: Color(0xFFE2E8F0),
                                  fontFamily: 'monospace',
                                  fontSize: 11.5,
                                  height: 1.4,
                                ),
                              ),
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              final text = _services.logs.join('\n');
              if (text.isNotEmpty) {
                Clipboard.setData(ClipboardData(text: text));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已复制诊断日志')),
                );
              }
            },
            icon: const Icon(Icons.copy_outlined, size: 16),
            label: const Text('复制日志'),
          ),
          TextButton(
            onPressed: _services.clearLogs,
            child: const Text('清空'),
          ),
          TextButton.icon(
            onPressed: () => _services.startHost(_settings),
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('重启被控'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _openSettings() async {
    final updated = await Navigator.of(context).push<ConnectionSettings>(
      MaterialPageRoute<ConnectionSettings>(
        builder: (_) => SettingsScreen(initial: _settings),
      ),
    );
    if (updated != null) {
      await _updateSettingsAndSyncHost(updated);
    }
  }

  void _promptPasswordForSaved(SavedDevice device) {
    final pwdController = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
            '连接到 ${device.alias.isEmpty ? device.formattedId : device.alias}'),
        content: TextField(
          controller: pwdController,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: '访问密码',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) {
            Navigator.of(ctx).pop();
            _connectTo(device.deviceId, value);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final pwd = pwdController.text;
              Navigator.of(ctx).pop();
              _connectTo(device.deviceId, pwd);
            },
            child: const Text('连接'),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusPill(BuildContext context, HostServiceStatus status, String label) {
    Color dotColor;
    switch (status) {
      case HostServiceStatus.online:
        dotColor = const Color(0xFF4ADE80);
        break;
      case HostServiceStatus.starting:
      case HostServiceStatus.reconnecting:
        dotColor = const Color(0xFFFACC15);
        break;
      case HostServiceStatus.error:
        dotColor = const Color(0xFFFB7185);
        break;
      case HostServiceStatus.binaryMissing:
        dotColor = const Color(0xFF38BDF8);
        break;
      case HostServiceStatus.stopped:
      case HostServiceStatus.unsupported:
        dotColor = Colors.white54;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: dotColor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: dotColor.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: dotColor, fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThisDeviceCard(BuildContext context) {
    final theme = Theme.of(context);
    final formattedId = formatDeviceId(_settings.hostDeviceId);
    final isDesktop = _services.isDesktopSupported;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: ListenableBuilder(
          listenable: _services,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '允许控制本机',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  if (isDesktop)
                    Switch(
                      value: _settings.hostEnabled,
                      onChanged: (enabled) => _updateSettingsAndSyncHost(
                        _settings.copyWith(hostEnabled: enabled),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (isDesktop) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: _buildStatusPill(
                    context,
                    _services.hostStatus,
                    _services.hostStatusMessage,
                  ),
                ),
                if (_services.lastHostError != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFB7185).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFFFB7185).withValues(alpha: 0.4),
                      ),
                    ),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          _services.lastHostError!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: const Color(0xFFFB7185),
                          ),
                        ),
                        TextButton(
                          onPressed: _openDiagnosticsDialog,
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                          ),
                          child: const Text('查看诊断日志'),
                        ),
                      ],
                    ),
                  ),
                ],
              ] else
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '当前为移动/Web 主控端；在 Windows / macOS 安装打开 YM Control 后，此处会自动显示本机设备控制码与访问密码。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(height: 18),
              Text(
                '本机设备控制码',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        formattedId.isEmpty ? '--- --- ---' : formattedId,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '复制控制码',
                      onPressed: formattedId.isEmpty
                          ? null
                          : () => _copyText(formattedId, '控制码'),
                      icon: const Icon(Icons.copy_outlined),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '访问密码',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        _obscureHostPassword
                            ? '•' * _settings.hostPassword.length
                            : _settings.hostPassword,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: _obscureHostPassword ? '显示密码' : '隐藏密码',
                      onPressed: () => setState(
                        () => _obscureHostPassword = !_obscureHostPassword,
                      ),
                      icon: Icon(
                        _obscureHostPassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                    IconButton(
                      tooltip: '复制密码',
                      onPressed: _settings.hostPassword.isEmpty
                          ? null
                          : () => _copyText(_settings.hostPassword, '访问密码'),
                      icon: const Icon(Icons.copy_outlined),
                    ),
                    IconButton(
                      tooltip: '刷新随机密码',
                      onPressed: _refreshHostPassword,
                      icon: const Icon(Icons.refresh),
                    ),
                    IconButton(
                      tooltip: '自定义密码',
                      onPressed: _promptCustomHostPassword,
                      icon: const Icon(Icons.edit_outlined),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '在另一台设备的 YM Control 中输入上方设备控制码和访问密码，即可远程控制本机。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildControlRemoteCard(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '控制远程设备',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                '输入对方显示的设备控制码与访问密码，建立端到端加密会话。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              TextFormField(
                controller: _deviceIdController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '目标设备控制码',
                  hintText: '例如：100 200 300',
                  prefixIcon: Icon(Icons.devices),
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final clean = normalizeDeviceId(value ?? '');
                  if (clean.length < 3) {
                    return '请输入有效的设备控制码';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                decoration: InputDecoration(
                  labelText: '访问密码',
                  prefixIcon: const Icon(Icons.lock_outline),
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    onPressed: () => setState(
                      () => _obscurePassword = !_obscurePassword,
                    ),
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
                validator: (value) {
                  if ((value ?? '').isEmpty) {
                    return '请输入访问密码';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: () {
                  if (_formKey.currentState?.validate() ?? false) {
                    _connectTo(
                      _deviceIdController.text,
                      _passwordController.text,
                    );
                  }
                },
                icon: const Icon(Icons.play_arrow),
                label: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('连接远程桌面'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildServerBar(BuildContext context, String? rustVersion) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _services,
      builder: (context, _) {
        final lanUrl = _services.lanServerUrls.isNotEmpty
            ? _services.lanServerUrls.first
            : null;
        final serverRunning =
            _services.serverStatus == LocalServerStatus.running;
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.dns_outlined, size: 18),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _settings.serverUrl,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (_services.isDesktopSupported)
                        OutlinedButton.icon(
                          onPressed: () => serverRunning
                              ? _services.stopLocalServer()
                              : _services.startLocalServer(),
                          icon: Icon(
                            serverRunning ? Icons.stop_circle_outlined : Icons.play_circle_outline,
                            size: 16,
                          ),
                          label: Text(serverRunning ? '停止本机中继' : '启动本机中继'),
                        ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          rustVersion != null
                              ? Icons.memory
                              : Icons.shield_outlined,
                          size: 16,
                        ),
                        label: Text(
                          rustVersion != null
                              ? 'Rust Core v$rustVersion'
                              : 'E2E 加密就绪',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (_services.isDesktopSupported && serverRunning && lanUrl != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(
                      '局域网其他设备服务器地址：$lanUrl',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _copyText(lanUrl, '局域网服务器地址'),
                      icon: const Icon(Icons.copy, size: 14),
                      label: const Text('复制'),
                    ),
                  ],
                ),
              ],
              if (isLocalhostServerUrl(_settings.serverUrl)) ...[
                const SizedBox(height: 8),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 15,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    Text(
                      '当前为本机地址（127.0.0.1），跨设备 / 跨网远程请填入同一个共享服务器（支持免费 wss://）。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    TextButton(
                      onPressed: _openSettings,
                      child: const Text('配置跨网服务器'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final rustVersion = NativeBridge.rustCoreVersion;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.desktop_windows, size: 22),
            SizedBox(width: 8),
            Text('YM Control'),
          ],
        ),
        actions: [
          if (_services.isDesktopSupported) ...[
            IconButton(
              tooltip: '诊断日志',
              onPressed: _openDiagnosticsDialog,
              icon: const Icon(Icons.terminal),
            ),
            IconButton(
              tooltip: '隐藏到托盘',
              onPressed: TrayService.hideToTray,
              icon: const Icon(Icons.minimize),
            ),
          ],
          IconButton(
            tooltip: '设置',
            onPressed: _openSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1020),
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    if (_availableUpdate != null && !_updateDismissed) ...[
                      Material(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(14),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.system_update_alt,
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '发现新版本 v${_availableUpdate!.latestVersion}（当前 v${_availableUpdate!.currentVersion}）',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onPrimaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () => UpdateDialog.show(
                                    context, _availableUpdate!),
                                child: const Text('更新'),
                              ),
                              IconButton(
                                tooltip: '忽略',
                                visualDensity: VisualDensity.compact,
                                onPressed: () =>
                                    setState(() => _updateDismissed = true),
                                icon: Icon(
                                  Icons.close,
                                  size: 18,
                                  color: theme.colorScheme.onPrimaryContainer,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    _buildServerBar(context, rustVersion),
                    const SizedBox(height: 20),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        if (constraints.maxWidth >= 820) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: _buildThisDeviceCard(context)),
                              const SizedBox(width: 16),
                              Expanded(child: _buildControlRemoteCard(context)),
                            ],
                          );
                        }
                        return Column(
                          children: [
                            _buildThisDeviceCard(context),
                            const SizedBox(height: 16),
                            _buildControlRemoteCard(context),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                    Text(
                      '最近连接',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    if (_recentDevices.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: theme.colorScheme.outlineVariant,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Center(
                          child: Text('暂无最近设备，完成一次连接后会自动保存在这里。'),
                        ),
                      )
                    else
                      ..._recentDevices.map(
                        (device) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: const CircleAvatar(
                              child: Icon(Icons.computer),
                            ),
                            title: Text(
                              device.alias.isEmpty
                                  ? device.formattedId
                                  : device.alias,
                            ),
                            subtitle: Text(
                              '${device.formattedId} · ${device.os ?? 'unknown'}',
                            ),
                            trailing: IconButton(
                              tooltip: '移除',
                              icon: const Icon(Icons.close),
                              onPressed: () async {
                                final updated = await widget.storage
                                    .removeRecentDevice(device.deviceId);
                                if (!mounted) return;
                                setState(() => _recentDevices = updated);
                              },
                            ),
                            onTap: () => _promptPasswordForSaved(device),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}
