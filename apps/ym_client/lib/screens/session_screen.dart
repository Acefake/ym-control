import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/device.dart';
import '../models/protocol.dart';
import '../services/remote_session.dart';
import '../widgets/mobile_toolbar.dart';
import '../widgets/remote_canvas.dart';
import '../widgets/stats_overlay.dart';

class SessionScreen extends StatefulWidget {
  final ConnectionSettings settings;
  final String targetDeviceId;
  final String password;
  final void Function(String hostName, String os)? onAuthenticated;

  const SessionScreen({
    super.key,
    required this.settings,
    required this.targetDeviceId,
    required this.password,
    this.onAuthenticated,
  });

  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends State<SessionScreen> {
  late final RemoteSessionController _session;
  late TouchInputMode _touchMode;
  late QualityPreset _activePreset;

  @override
  void initState() {
    super.initState();
    _touchMode = widget.settings.touchMode;
    _activePreset = widget.settings.preset;
    _session = RemoteSessionController(
      settings: widget.settings,
      targetDeviceId: widget.targetDeviceId,
      password: widget.password,
      onAuthenticated: widget.onAuthenticated,
      onClipboardReceived: (text) {
        Clipboard.setData(ClipboardData(text: text));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已同步远程剪贴板')),
        );
      },
    )..connect();
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  void _openTextInputDialog() {
    final controller = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('发送文本到远程设备'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: '输入要键入的文字...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final text = controller.text;
              if (text.isNotEmpty) {
                _session.sendInput(InputEvents.text(text));
              }
              Navigator.of(ctx).pop();
            },
            child: const Text('发送'),
          ),
        ],
      ),
    );
  }

  Future<void> _sendClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('本地剪贴板为空')),
      );
      return;
    }
    _session.sendClipboard(text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已发送剪贴板内容到远程')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _session,
          builder: (context, _) {
            if (_session.phase == SessionPhase.error ||
                _session.phase == SessionPhase.disconnected) {
              final normalizedUrl = normalizeServerUrl(widget.settings.serverUrl);
              final isLocal = isLocalhostServerUrl(normalizedUrl);
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _session.phase == SessionPhase.error
                              ? Icons.error_outline
                              : Icons.link_off,
                          size: 52,
                          color: const Color(0xFFFB7185),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _session.statusMessage,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '信令服务器：$normalizedUrl',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                            fontFamily: 'monospace',
                          ),
                        ),
                        if (isLocal) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFACC15).withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFFFACC15).withValues(alpha: 0.5),
                              ),
                            ),
                            child: const Text(
                              '提示：当前使用的是本机地址（127.0.0.1），只能连接本机自己。跨设备 / 跨网远程时，被控端与主控端必须在「设置」中填入同一个共享信令服务器地址（支持免费 wss://）。',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Color(0xFFFDE047),
                                fontSize: 13,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: () => _session.connect(),
                              icon: const Icon(Icons.refresh),
                              label: const Text('重试连接'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  Navigator.of(context).pop('open_settings'),
                              icon: const Icon(Icons.settings_outlined),
                              label: const Text('去设置服务器'),
                            ),
                            TextButton.icon(
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.arrow_back),
                              label: const Text('返回首页'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }

            return Stack(
              children: [
                Positioned.fill(
                  child: RemoteCanvas(
                    session: _session,
                    touchMode: _touchMode,
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 12,
                  child: StatsOverlay(
                    stats: _session.stats,
                    hostLabel: _session.hostName ?? formatDeviceId(widget.targetDeviceId),
                  ),
                ),
                Positioned(
                  bottom: 16,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: MobileToolbar(
                        touchMode: _touchMode,
                        activePreset: _activePreset,
                        onToggleTouchMode: () {
                          setState(() {
                            _touchMode = _touchMode == TouchInputMode.trackpad
                                ? TouchInputMode.directTouch
                                : TouchInputMode.trackpad;
                          });
                        },
                        onRightClick: () {
                          _session.sendInput(InputEvents.mouseButton('right', true));
                          _session.sendInput(InputEvents.mouseButton('right', false));
                        },
                        onOpenKeyboard: _openTextInputDialog,
                        onSendClipboard: _sendClipboard,
                        onShortcut: (keys) {
                          _session.sendInput(InputEvents.shortcut(keys));
                        },
                        onSelectPreset: (preset) {
                          setState(() => _activePreset = preset);
                          _session.updateQualityPreset(preset);
                        },
                        onDisconnect: () async {
                          await _session.disconnect();
                          if (!context.mounted) return;
                          Navigator.of(context).pop();
                        },
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
