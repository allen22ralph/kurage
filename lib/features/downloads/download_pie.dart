import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'downloads.dart';

/// Over an episode's thumbnail while it downloads: the whole picture tinted,
/// the tint clearing like a clock hand sweeping round as the download
/// comes in (live), with the percentage in a corner. Waiting, paused and
/// failed say so there. Nothing once it's done, or when it isn't being
/// downloaded.
class DownloadPie extends ConsumerWidget {
  const DownloadPie({super.key, required this.itemId});

  final String itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = ref.watch(downloadsProvider.select((s) => s.value?[itemId]));
    if (record == null || record.status == DownloadStatus.done) return const SizedBox.shrink();
    final progress = record.progress ?? 0;
    final percent = record.progress == null ? null : '${(progress * 100).round()}%';
    final (IconData icon, String label) = switch (record.status) {
      DownloadStatus.queued => (Icons.schedule, 'Waiting'),
      DownloadStatus.paused => (Icons.pause, percent ?? 'Paused'),
      DownloadStatus.failed => (Icons.error_outline, 'Failed'),
      _ => (Icons.download, percent ?? 'Starting'),
    };
    return IgnorePointer(
      child: Semantics(
        label: 'Download: $label',
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _Sweep(
                progress: progress,
                tint: Colors.black.withValues(alpha: record.status == DownloadStatus.downloading ? 0.6 : 0.7),
                edge: Theme.of(context).colorScheme.primary,
              ),
            ),
            Positioned(
              right: 6,
              top: 6,
              child: DecoratedBox(
                decoration: BoxDecoration(color: const Color(0xCC000000), borderRadius: BorderRadius.circular(999)),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 2, 8, 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 13, color: Colors.white),
                      const SizedBox(width: 3),
                      Text(
                        label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The tint over what hasn't come in yet: the part of a pie the size of the
/// whole thumbnail from where the sweep has got to round to twelve o'clock.
class _Sweep extends CustomPainter {
  _Sweep({required this.progress, required this.tint, required this.edge});

  final double progress;
  final Color tint;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.clipRect(rect);
    final centre = rect.center;
    // A circle reaching every corner.
    final radius = math.sqrt(size.width * size.width + size.height * size.height) / 2 + 1;
    final pie = Rect.fromCircle(center: centre, radius: radius);
    const top = -math.pi / 2;
    final done = 2 * math.pi * progress.clamp(0.0, 1.0);
    canvas.drawArc(pie, top + done, 2 * math.pi - done, true, Paint()..color = tint);
    if (progress > 0 && progress < 1) {
      // The hand: a line from the middle to where it has got to.
      final angle = top + done;
      canvas.drawLine(
        centre,
        centre + Offset(math.cos(angle), math.sin(angle)) * radius,
        Paint()
          ..color = edge.withValues(alpha: 0.9)
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_Sweep old) => old.progress != progress || old.tint != tint || old.edge != edge;
}
