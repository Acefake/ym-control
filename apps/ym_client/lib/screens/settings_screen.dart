import 'package:material_ui/material_ui.dart';

import '../models/device.dart';
import '../models/version.dart';
import '../services/update_service.dart';
import '../widgets/update_dialog.dart';

class SettingsScreen extends StatefulWidget {
  final ConnectionSettings initial;

  const SettingsScreen({super.key, required this.initial});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _serverController;
  late final TextEditingController _nameController;
  late final TextEditingController _updateUrlController;
  late String _presetId;
  late TouchInputMode _touchMode;
  late bool _autoCheckUpdates;
  bool _checkingUpdate = false;

  @override
  void initState() {
    super.initState();
    _serverController = TextEditingController(text: widget.initial.serverUrl);
    _nameController = TextEditingController(text: widget.initial.viewerName);
    _updateUrlController = TextEditingController(text: widget.initial.updateUrl);
    _presetId = widget.initial.presetId;
    _touchMode = widget.initial.touchMode;
    _autoCheckUpdates = widget.initial.autoCheckUpdates;
  }

  @override
  void dispose() {
    _serverController.dispose();
    _nameController.dispose();
    _updateUrlController.dispose();
    super.dispose();
  }

  Future<void> _checkNow() async {
    setState(() => _checkingUpdate = true);
    try {
      final res = await UpdateService.checkForUpdate(_updateUrlController.text);
      if (!mounted) return;
      if (res.hasUpdate) {
        await UpdateDialog.show(context, res);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('当前已是最新版本（v${res.currentVersion}）')),
        );
      }
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('检查更新失败：$err')),
      );
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('连接设置'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop(
                widget.initial.copyWith(
                  serverUrl: _serverController.text.trim(),
                  viewerName: _nameController.text.trim(),
                  presetId: _presetId,
                  touchMode: _touchMode,
                  updateUrl: _updateUrlController.text.trim(),
                  autoCheckUpdates: _autoCheckUpdates,
                ),
              );
            },
            child: const Text('保存'),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              TextField(
                controller: _serverController,
                decoration: const InputDecoration(
                  labelText: '自建信令 / 中继服务器 (WebSocket URL)',
                  hintText: 'ws://your-server:21115/ws',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: '本机显示名称',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                '默认画质与帧率',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: QualityPreset.presets.map((preset) {
                  return ChoiceChip(
                    label: Text(preset.label),
                    selected: _presetId == preset.id,
                    onSelected: (_) => setState(() => _presetId = preset.id),
                  );
                }).toList(),
              ),
              const SizedBox(height: 24),
              Text(
                '移动端默认触控模式',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              SegmentedButton<TouchInputMode>(
                segments: const [
                  ButtonSegment(
                    value: TouchInputMode.directTouch,
                    icon: Icon(Icons.mouse),
                    label: Text('直触点击'),
                  ),
                  ButtonSegment(
                    value: TouchInputMode.trackpad,
                    icon: Icon(Icons.touch_app),
                    label: Text('触控板相对移动'),
                  ),
                ],
                selected: {_touchMode},
                onSelectionChanged: (selection) {
                  setState(() => _touchMode = selection.first);
                },
              ),
              const SizedBox(height: 28),
              const Divider(),
              const SizedBox(height: 16),
              Text(
                '应用更新',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                '当前版本：v$ymAppVersion',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启动时自动检查更新'),
                value: _autoCheckUpdates,
                onChanged: (v) => setState(() => _autoCheckUpdates = v),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _updateUrlController,
                decoration: const InputDecoration(
                  labelText: '更新清单 URL (latest.json)',
                  hintText: ymDefaultUpdateUrl,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _checkingUpdate ? null : _checkNow,
                  icon: _checkingUpdate
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 18),
                  label: Text(_checkingUpdate ? '检查中...' : '立即检查更新'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
