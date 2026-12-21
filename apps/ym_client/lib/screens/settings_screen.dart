import 'package:material_ui/material_ui.dart';

import '../models/device.dart';

class SettingsScreen extends StatefulWidget {
  final ConnectionSettings initial;

  const SettingsScreen({super.key, required this.initial});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _serverController;
  late final TextEditingController _nameController;
  late String _presetId;
  late TouchInputMode _touchMode;

  @override
  void initState() {
    super.initState();
    _serverController = TextEditingController(text: widget.initial.serverUrl);
    _nameController = TextEditingController(text: widget.initial.viewerName);
    _presetId = widget.initial.presetId;
    _touchMode = widget.initial.touchMode;
  }

  @override
  void dispose() {
    _serverController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
                style: Theme.of(context).textTheme.titleMedium,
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
                style: Theme.of(context).textTheme.titleMedium,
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
            ],
          ),
        ),
      ),
    );
  }
}
