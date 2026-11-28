import 'dart:async';

import 'package:flutter/material.dart';

/// What a player key just did, shown over the video for a moment.
sealed class KeyFeedback {
  const KeyFeedback(this.serial);

  /// Changes on every press, so a repeat restarts the animation.
  final int serial;
}

/// Play / pause: a big icon in the middle that grows and fades.
class PlayPauseFeedback extends KeyFeedback {
  const PlayPauseFeedback(super.serial, {required this.playing});

  /// Whether the video is now playing.
  final bool playing;
}

/// A seek: how far, on the side it went to.
class SeekFeedback extends KeyFeedback {
  const SeekFeedback(super.serial, {required this.seconds});

  /// Negative is back. Presses in a row in the same direction add up.
  final int seconds;
}

/// The volume (0–100), with a level bar.
class VolumeFeedback extends KeyFeedback {
  const VolumeFeedback(super.serial, {required this.volume});

  final double volume;
}

/// Holds the feedback being shown and clears it after a moment.
class KeyFeedbackNotifier extends ValueNotifier<KeyFeedback?> {
  KeyFeedbackNotifier() : super(null);

  Timer? _timer;
  int _serial = 0;

  void playPause({required bool playing}) =>
      _show(PlayPauseFeedback(++_serial, playing: playing), const Duration(milliseconds: 700));

  void seek(int seconds) {
    final last = value;
    // Same direction again while it's still up: add to it (+2s, +4s, …).
    final total = last is SeekFeedback && last.seconds.sign == seconds.sign ? last.seconds + seconds : seconds;
    _show(SeekFeedback(++_serial, seconds: total), const Duration(milliseconds: 900));
  }

  void volume(double volume) => _show(VolumeFeedback(++_serial, volume: volume), const Duration(milliseconds: 900));

  void _show(KeyFeedback feedback, Duration shownFor) {
    value = feedback;
    _timer?.cancel();
    _timer = Timer(shownFor, () => value = null);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Draws [feedback] over the video. Takes no clicks.
class KeyFeedbackView extends StatelessWidget {
  const KeyFeedbackView({super.key, required this.feedback});

  final KeyFeedbackNotifier feedback;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ValueListenableBuilder<KeyFeedback?>(
          valueListenable: feedback,
          builder: (context, value, _) => switch (value) {
            null => const SizedBox.shrink(),
            PlayPauseFeedback(:final serial, :final playing) => Center(
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(serial),
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 650),
                  curve: Curves.easeOut,
                  builder: (context, t, child) => Opacity(
                    opacity: 1 - t,
                    child: Transform.scale(scale: 0.85 + 0.35 * t, child: child),
                  ),
                  child: _bubble(
                    shape: BoxShape.circle,
                    padding: const EdgeInsets.all(18),
                    child: Icon(playing ? Icons.play_arrow_rounded : Icons.pause_rounded, color: Colors.white, size: 56),
                  ),
                ),
              ),
            VolumeFeedback(:final volume) => Center(
                child: _bubble(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        switch (volume) {
                          0 => Icons.volume_off_rounded,
                          < 50 => Icons.volume_down_rounded,
                          _ => Icons.volume_up_rounded,
                        },
                        color: Colors.white,
                        size: 26,
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 120,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: volume / 100,
                            minHeight: 6,
                            color: Colors.white,
                            backgroundColor: Colors.white24,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 44,
                        child: Text(
                          '${volume.round()}%',
                          textAlign: TextAlign.end,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            SeekFeedback(:final seconds) => Align(
                alignment: Alignment(seconds < 0 ? -0.6 : 0.6, 0),
                child: _bubble(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (seconds < 0) const Icon(Icons.fast_rewind_rounded, color: Colors.white, size: 28),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          '${seconds < 0 ? '−' : '+'}${seconds.abs()}s',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (seconds > 0) const Icon(Icons.fast_forward_rounded, color: Colors.white, size: 28),
                    ],
                  ),
                ),
              ),
          },
        ),
      );

  static Widget _bubble({required Widget child, required EdgeInsets padding, BoxShape shape = BoxShape.rectangle}) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black54,
          shape: shape,
          borderRadius: shape == BoxShape.circle ? null : BorderRadius.circular(24),
        ),
        child: Padding(padding: padding, child: child),
      );
}
