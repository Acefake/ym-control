import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/update_service.dart';

class UpdateDialog extends StatefulWidget {
  final UpdateCheckResult check;

  const UpdateDialog({super.key, required this.check});

  static Future<void> show(BuildContext context, UpdateCheckResult check) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => UpdateDialog(check: check),
    );
  }

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _installing = false;
  double _progress = 0;
  String? _stage;
  String? _resultMessage;
  bool _isError = false;

  Future<void> _startUpdate() async {
    final asset = widget.check.asset;
    if (asset == null) {
      await _copyLink(widget.check.releaseUrl);
      return;
    }

    setState(() {
      _installing = true;
      _progress = 0;
      _stage = '正在准备下载...';
      _resultMessage = null;
      _isError = false;
    });

    try {
      final outcome = await UpdateService.downloadAndInstall(
        asset,
        (progress, stage) {
          if (!mounted) return;
          setState(() {
            _progress = progress;
            _stage = stage;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _installing = false;
        _resultMessage = outcome.message;
        _isError = false;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _resultMessage = '更新失败：$err';
        _isError = true;
      });
    }
  }

  Future<void> _copyLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制下载链接')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final check = widget.check;
    final asset = check.asset;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.system_update_alt, size: 22),
          const SizedBox(width: 8),
          Text('发现新版本 v${check.latestVersion}'),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '当前版本：v${check.currentVersion}  →  最新版本：v${check.latestVersion}',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (asset != null) ...[
              const SizedBox(height: 6),
              Text(
                '安装包：${asset.name}（含 SHA-256 校验）',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (check.notes.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 160),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    check.notes.trim(),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ),
            ],
            if (_installing) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _progress > 0 ? _progress : null),
              if (_stage != null) ...[
                const SizedBox(height: 8),
                Text(_stage!, style: theme.textTheme.bodySmall),
              ],
            ],
            if (_resultMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                _resultMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _isError
                      ? theme.colorScheme.error
                      : const Color(0xFF4ADE80),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (check.releaseUrl.isNotEmpty)
          TextButton(
            onPressed: _installing
                ? null
                : () => _copyLink(asset?.url.isNotEmpty == true
                    ? asset!.url
                    : check.releaseUrl),
            child: const Text('复制下载链接'),
          ),
        TextButton(
          onPressed: _installing ? null : () => Navigator.of(context).pop(),
          child: const Text('稍后'),
        ),
        if (asset != null)
          FilledButton.icon(
            onPressed: _installing ? null : _startUpdate,
            icon: const Icon(Icons.download, size: 18),
            label: const Text('立即下载并安装'),
          ),
      ],
    );
  }
}
