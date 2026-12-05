import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/log/app_log.dart';

/// Android: keeps Kurage running while it downloads, with an ongoing
/// notification showing what's downloading (DownloadService.kt). Phones
/// freeze an app soon after it leaves the screen, which stalled downloads.
/// Nothing elsewhere.
class DownloadService {
  DownloadService._();

  static const _channel = MethodChannel('jellyfin_client/download_service');

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  static bool _on = false;
  static DateTime _shown = DateTime(0);
  static int? _percent;

  /// What's downloading: [title], [received] of [total] bytes, with [more]
  /// waiting after it. Often is fine: the notification changes about once a
  /// second, or when the percentage does.
  static void show(String title, {required int received, int? total, int more = 0}) {
    if (!_supported) return;
    final percent = total == null || total <= 0 ? null : (received * 100 ~/ total).clamp(0, 100);
    final now = DateTime.now();
    if (_on && percent == _percent && now.difference(_shown) < const Duration(seconds: 1)) return;
    _on = true;
    _shown = now;
    _percent = percent;
    final parts = [
      if (percent != null) '$percent%',
      if (more > 0) '$more more after this',
    ];
    _channel.invokeMethod<void>('show', {
      'title': title,
      'text': parts.isEmpty ? null : parts.join(' · '),
      'progress': percent ?? -1,
    }).catchError((Object e) {
      // E.g. Android refusing a start from the background: the download
      // carries on, only without the guard.
      _on = false;
      AppLog.warning(LogArea.downloads, "Couldn't keep downloading in the background", error: e);
    });
  }

  /// Nothing downloading any more.
  static void stop() {
    if (!_supported || !_on) return;
    _on = false;
    _percent = null;
    _channel.invokeMethod<void>('stop').catchError((Object _) {});
  }
}
