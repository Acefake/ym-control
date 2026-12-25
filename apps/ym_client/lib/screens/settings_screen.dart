import 'dart:convert';

import 'package:http/http.dart' as http;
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
  late bool _minimizeToTray;
  bool _checkingUpdate = false;
  bool _testingServer = false;
  bool? _serverTestOk;
  String? _serverTestMessage;

  @override
  void initState() {
    super.initState();
    _serverController = TextEditingController(text: widget.initial.serverUrl);
    _nameController = TextEditingController(text: widget.initial.viewerName);
    _updateUrlController = TextEditingController(text: widget.initial.updateUrl);
    _presetId = widget.initial.presetId;
    _touchMode = widget.initial.touchMode;
    _autoCheckUpdates = widget.initial.autoCheckUpdates;
    _minimizeToTray = widget.initial.minimizeToTray;
  }

  @override
  void dispose() {
    _serverController.dispose();
    _nameController.dispose();
    _updateUrlController.dispose();
    super.dispose();
  }

  Future<void> _testServerConnection() async {
    final normalized = normalizeServerUrl(_serverController.text);
    final healthUri = serverHealthUri(normalized);
    if (healthUri == null) {
      setState(() {
        _serverTestOk = false;
        _serverTestMessage = '服务器地址格式无效：$normalized';
      });
      return;
    }

    setState(() {
      _testingServer = true;
      _serverTestOk = null;
      _serverTestMessage = '正在探测 $healthUri ...';
    });

    final sw = Stopwatch()..start();
    try {
      final resp =
          await http.get(healthUri).timeout(const Duration(seconds: 8));
      sw.stop();
      if (!mounted) return;
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        String detail = 'HTTP ${resp.statusCode} · ${sw.elapsedMilliseconds} ms';
        try {
          final json = jsonDecode(resp.body) as Map<String, dynamic>;
          final hosts = json['online_hosts'];
          final sessions = json['active_sessions'];
          if (hosts != null && sessions != null) {
            detail =
                '连接正常 · ${sw.elapsedMilliseconds} ms · 在线设备 $hosts / 会话 $sessions';
          }
        } catch (_) {}
        setState(() {
          _serverTestOk = true;
          _serverTestMessage = '$detail ($normalized)';
        });
      } else {
        setState(() {
          _serverTestOk = false;
          _serverTestMessage =
              '服务器响应异常：HTTP ${resp.statusCode}（${sw.elapsedMilliseconds} ms）';
        });
      }
    } catch (err) {
      sw.stop();
      if (!mounted) return;
      setState(() {
        _serverTestOk = false;
        _serverTestMessage = '连接失败：$err';
      });
    } finally {
      if (mounted) setState(() => _testingServer = false);
    }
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
              final normalized = normalizeServerUrl(_serverController.text);
              Navigator.of(context).pop(
                widget.initial.copyWith(
                  serverUrl: normalized,
                  viewerName: _nameController.text.trim(),
                  presetId: _presetId,
                  touchMode: _touchMode,
                  updateUrl: _updateUrlController.text.trim(),
                  autoCheckUpdates: _autoCheckUpdates,
                  minimizeToTray: _minimizeToTray,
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
                  hintText: 'wss://your-app.onrender.com/ws',
                  helperText: '支持 ws:// 与 wss://；直接粘贴 https:// 域名也会自动转为 wss://.../ws',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _testingServer ? null : _testServerConnection,
                    icon: _testingServer
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.network_check, size: 18),
                    label: Text(_testingServer ? '测试中...' : '测试服务器连通性'),
                  ),
                  if (_serverTestMessage != null)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: (_serverTestOk == true
                                  ? const Color(0xFF4ADE80)
                                  : _serverTestOk == false
                                      ? const Color(0xFFFB7185)
                                      : const Color(0xFFFACC15))
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _serverTestMessage!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _serverTestOk == true
                                ? const Color(0xFF4ADE80)
                                : _serverTestOk == false
                                    ? const Color(0xFFFB7185)
                                    : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: '本机显示名称',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('关闭窗口时最小化到系统托盘（保持被控在线）'),
                subtitle: const Text('桌面端生效；可在右下角托盘 / 菜单栏图标右键彻底退出'),
                value: _minimizeToTray,
                onChanged: (v) => setState(() => _minimizeToTray = v),
              ),
              const SizedBox(height: 16),
              Card(
                color: theme.colorScheme.surfaceContainerHighest,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.public, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            '免费跨网配置指南（无需购买云服务器）',
                            style: theme.textTheme.titleSmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '1. 免费云托管 wss://（推荐长期使用）：在 Render 导入 GitHub 仓库的 render.yaml 一键部署免费服务，两台设备都填入生成的 https://xxx.onrender.com 即可。\n'
                        '2. 零账号临时穿透：在被控端运行 scripts/quick_tunnel.ps1（或 .sh），把打印的 https://xxx.trycloudflare.com 填到主控端这里。\n'
                        '3. 免费组网工具（Tailscale / EasyTier）：两台设备加入同一虚拟局域网，主控端填入 ws://<被控端虚拟IP>:21115/ws。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          height: 1.5,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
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
