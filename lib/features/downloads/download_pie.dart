import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'downloads.dart';

/// Over an episode's thumbnail while it downloads: the picture tinted, and
/// a pie filling up with the download (live), paused or waiting its turn.
/// Nothing once it's done, or when it isn't being downloaded.
class DownloadPie extends ConsumerWidget {
  const DownloadPie({super.key, required this.itemId});

  final String itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = ref.watch(downloadsProvider.select((s) => s.value?[itemId]));
    if (record == null || record.status == DownloadStatus.done) return const SizedBox.shrink();
    final accent = Theme.of(context).colorScheme.primary;
    final progress = record.progress;
    final (IconData? icon, String label) = switch (record.status) {
      DownloadStatus.queued => (Icons.schedule, 'Waiting'),
      DownloadStatus.paused => (Icons.pause, progress == null ? 'Paused' : '${(progress * 100).round()}%'),
      DownloadStatus.failed => (Icons.error_outline, 'Failed'),
      _ => (null, progress == null ? '' : '${(progress * 100).round()}%'),
    };
    final active = record.status == DownloadStatus.downloading;
    return IgnorePointer(
      child: Semantics(
        label: 'Download: $label',
        child: ColoredBox(
          color: const Color(0x8C000000),
          child: LayoutBuilder(
            builder: (context, c) {
              final size = math.min(44.0, c.maxHeight * 0.42);
              final small = c.maxHeight < 70;
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: size,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (active && progress == null)
                            CircularProgressIndicator(strokeWidth: 3, color: accent)
                          else
                            CustomPaint(
                              size: Size.square(size),
                              painter: _Pie(
                                progress: progress ?? 0,
                                fill: active ? accent : Colors.white54,
                              ),
                            ),
                          if (icon != null) Icon(icon, size: size * 0.5, color: Colors.white),
                        ],
                      ),
                    ),
                    if (label.isNotEmpty && !small) ...[
                      const SizedBox(height: 4),
                      Text(
                        label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                          shadows: [Shadow(blurRadius: 4)],
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Pie extends CustomPainter {
  _Pie({required this.progress, required this.fill});

  final double progress;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawOval(rect, Paint()..color = Colors.white.withValues(alpha: 0.18));
    if (progress > 0) {
      canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * progress, true, Paint()..color = fill.withValues(alpha: 0.9));
    }
    canvas.drawOval(
      rect.deflate(0.75),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white70,
    );
  }

  @override
  bool shouldRepaint(_Pie old) => old.progress != progress || old.fill != fill;
}
