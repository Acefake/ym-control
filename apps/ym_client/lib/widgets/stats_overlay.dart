import 'package:material_ui/material_ui.dart';

import '../models/device.dart';

class StatsOverlay extends StatelessWidget {
  final SessionStats stats;
  final String hostLabel;

  const StatsOverlay({
    super.key,
    required this.stats,
    required this.hostLabel,
  });

  @override
  Widget build(BuildContext context) {
    final rttColor = stats.rttMs <= 40
        ? const Color(0xFF4ADE80)
        : stats.rttMs <= 100
            ? const Color(0xFFFACC15)
            : const Color(0xFFFB7185);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(
          fontSize: 11.5,
          color: Colors.white,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock, size: 13, color: Color(0xFF38BDF8)),
                const SizedBox(width: 4),
                Text(
                  hostLabel,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            Text(
              '${stats.rttMs.toStringAsFixed(1)} ms',
              style: TextStyle(color: rttColor, fontWeight: FontWeight.w600),
            ),
            Text('${stats.fps.toStringAsFixed(0)} FPS'),
            Text('${stats.mbps.toStringAsFixed(2)} Mbps'),
            if (stats.width > 0) Text('${stats.width}×${stats.height}'),
            Text(stats.codec.toUpperCase(),
                style: const TextStyle(color: Colors.white70)),
          ],
        ),
      ),
    );
  }
}
