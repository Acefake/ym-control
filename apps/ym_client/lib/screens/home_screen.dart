import 'package:material_ui/material_ui.dart';

import '../models/device.dart';
import '../services/native_bridge.dart';
import '../services/storage_service.dart';
import '../services/update_service.dart';
import '../widgets/update_dialog.dart';
import 'session_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  final StorageService storage;

  const HomeScreen({super.key, required this.storage});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _deviceIdController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  ConnectionSettings _settings = const ConnectionSettings();
  List<SavedDevice> _recentDevices = [];
  UpdateCheckResult? _availableUpdate;
  bool _updateDismissed = false;
  bool _obscurePassword = true;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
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
    super.dispose();
  }

  void _connectTo(String rawId, String password) {
    final cleanId = normalizeDeviceId(rawId);
    if (cleanId.isEmpty) return;

    Navigator.of(context).push(
      MaterialPageRoute<void>(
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
  }

  Future<void> _openSettings() async {
    final updated = await Navigator.of(context).push<ConnectionSettings>(
      MaterialPageRoute<ConnectionSettings>(
        builder: (_) => SettingsScreen(initial: _settings),
      ),
    );
    if (updated != null) {
      await widget.storage.saveSettings(updated);
      if (!mounted) return;
      setState(() => _settings = updated);
    }
  }

  void _promptPasswordForSaved(SavedDevice device) {
    final pwdController = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('连接到 ${device.alias.isEmpty ? device.formattedId : device.alias}'),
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
                constraints: const BoxConstraints(maxWidth: 680),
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
                                onPressed: () =>
                                    UpdateDialog.show(context, _availableUpdate!),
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
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 6,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.dns_outlined, size: 18),
                              const SizedBox(width: 8),
                              Text(
                                _settings.serverUrl,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ],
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
                    ),
                    const SizedBox(height: 20),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '发起远程控制',
                                style: theme.textTheme.titleLarge,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '输入被控端显示的设备 ID 与访问密码，建立端到端加密会话。',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 18),
                              TextFormField(
                                controller: _deviceIdController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: '目标设备 ID',
                                  hintText: '例如：100 200 300',
                                  prefixIcon: Icon(Icons.devices),
                                  border: OutlineInputBorder(),
                                ),
                                validator: (value) {
                                  final clean = normalizeDeviceId(value ?? '');
                                  if (clean.length < 3) {
                                    return '请输入有效的设备 ID';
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
