import 'package:material_ui/material_ui.dart';

import '../models/device.dart';

class MobileToolbar extends StatelessWidget {
  final TouchInputMode touchMode;
  final QualityPreset activePreset;
  final VoidCallback onToggleTouchMode;
  final VoidCallback onRightClick;
  final VoidCallback onOpenKeyboard;
  final VoidCallback onSendClipboard;
  final void Function(List<String> keys) onShortcut;
  final void Function(QualityPreset preset) onSelectPreset;
  final VoidCallback onDisconnect;

  const MobileToolbar({
    super.key,
    required this.touchMode,
    required this.activePreset,
    required this.onToggleTouchMode,
    required this.onRightClick,
    required this.onOpenKeyboard,
    required this.onSendClipboard,
    required this.onShortcut,
    required this.onSelectPreset,
    required this.onDisconnect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A).withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ToolButton(
            icon: touchMode == TouchInputMode.trackpad
                ? Icons.touch_app
                : Icons.mouse,
            tooltip: touchMode == TouchInputMode.trackpad ? '切换直触模式' : '切换触控板模式',
            active: touchMode == TouchInputMode.trackpad,
            onPressed: onToggleTouchMode,
          ),
          _ToolButton(
            icon: Icons.ads_click,
            tooltip: '右键单击',
            onPressed: onRightClick,
          ),
          _ToolButton(
            icon: Icons.keyboard,
            tooltip: '输入文字 / 按键',
            onPressed: onOpenKeyboard,
          ),
          PopupMenuButton<List<String>>(
            tooltip: '快捷键',
            icon: const Icon(Icons.keyboard_command_key,
                color: Colors.white, size: 20),
            onSelected: onShortcut,
            itemBuilder: (_) => const [
              PopupMenuItem(value: ['Control', 'c'], child: Text('Ctrl + C')),
              PopupMenuItem(value: ['Control', 'v'], child: Text('Ctrl + V')),
              PopupMenuItem(value: ['Escape'], child: Text('Esc')),
              PopupMenuItem(value: ['Alt', 'Tab'], child: Text('Alt + Tab')),
              PopupMenuItem(
                value: ['Control', 'Alt', 'Delete'],
                child: Text('Ctrl + Alt + Del'),
              ),
            ],
          ),
          _ToolButton(
            icon: Icons.content_paste_go,
            tooltip: '同步剪贴板到远程',
            onPressed: onSendClipboard,
          ),
          PopupMenuButton<QualityPreset>(
            tooltip: '画质 / 帧率',
            icon: const Icon(Icons.tune, color: Colors.white, size: 20),
            onSelected: onSelectPreset,
            itemBuilder: (_) => QualityPreset.presets
                .map(
                  (preset) => PopupMenuItem(
                    value: preset,
                    child: Row(
                      children: [
                        if (preset.id == activePreset.id)
                          const Icon(Icons.check, size: 16)
                        else
                          const SizedBox(width: 16),
                        const SizedBox(width: 6),
                        Text(preset.label),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: '断开连接',
            onPressed: onDisconnect,
            icon: const Icon(Icons.call_end, color: Color(0xFFFB7185), size: 20),
          ),
        ],
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool active;

  const _ToolButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: 20,
        color: active ? const Color(0xFF38BDF8) : Colors.white,
      ),
    );
  }
}
