import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/log/app_log.dart';
import 'notifications.dart';

/// The bell's news (a download done, a request available, an update, an
/// invite) also as the phone's or PC's own notification, while Kurage
/// isn't the app in front. Tapping one opens Kurage on what it's about.
///
/// Android and Windows only; off on TVs. A switch in Settings >
/// Notifications (per device: not synced).
class SystemNotifications {
  SystemNotifications._();

  static const enabledKey = 'notifications.system';
  static const _askedKey = 'notifications.asked';

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  /// Whether this device shows them (Settings); on unless turned off.
  static final enabled = ValueNotifier<bool>(true);

  /// Where they can show at all (not in tests, not on TVs).
  static bool get supported => _ready;

  /// Ids for the system (whole numbers) by the bell's ids, so a repeat
  /// ("Downloading…" then "Downloaded") replaces the one before.
  static final _ids = <String, int>{};

  static const _android = AndroidNotificationDetails(
    'news',
    'Downloads and news',
    channelDescription: 'Downloads finished or failed, requests now available, updates and watch-together invites',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
    icon: 'ic_launcher_monochrome',
  );

  /// From main(), before the app runs.
  static Future<void> init({required bool isTv}) async {
    if (kIsWeb || isTv || !(Platform.isAndroid || Platform.isWindows)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(enabledKey) ?? true;
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_launcher_monochrome'),
          windows: WindowsInitializationSettings(
            appName: 'Kurage',
            appUserModelId: 'Kurage.Kurage',
            guid: '6f1b5a62-3c7e-4f0e-9d8a-2b7c4e1a9f35',
          ),
        ),
        onDidReceiveNotificationResponse: _tapped,
      );
      _ready = true;
      NotificationHistory.onAdded = _show;
      // Android 13+: asks once, the first time this version starts.
      if (enabled.value && prefs.getBool(_askedKey) != true) {
        await prefs.setBool(_askedKey, true);
        // Not awaited: the app starts behind Android's question.
        unawaited(_askPermission().catchError((Object _) => null));
      }
    } on Object catch (e) {
      AppLog.warning(LogArea.notification, "System notifications aren't available", error: e);
    }
  }

  /// Settings' switch. Turning it on asks Android for permission if needed;
  /// false when that was refused.
  static Future<bool> setEnabled(bool on) async {
    enabled.value = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, on);
    if (!on || !_ready) return true;
    return await _askPermission() ?? true;
  }

  static Future<bool?> _askPermission() async => _plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.requestNotificationsPermission();

  /// Android: whether the phone lets the app notify (null elsewhere).
  static Future<bool?> allowedByPhone() async => _ready
      ? _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.areNotificationsEnabled()
      : null;

  /// Android: the app's notification settings on the phone.
  static Future<void> openPhoneSettings() async => _plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.openAppNotificationSettings();

  static bool get _inFront => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  static void _show(AppNotification n) {
    if (!_ready || !enabled.value || _inFront) return;
    final id = _ids.putIfAbsent(n.id, () => _ids.length + 1);
    _plugin
        .show(
          id: id,
          title: 'Kurage',
          body: n.message,
          notificationDetails: const NotificationDetails(android: _android, windows: WindowsNotificationDetails()),
          payload: n.id,
        )
        .catchError((Object e) => AppLog.warning(LogArea.notification, 'System notification not shown', error: e));
  }

  static void _tapped(NotificationResponse response) {
    if (Platform.isWindows) {
      const MethodChannel('jellyfin_client/window').invokeMethod<void>('bringToFront').catchError((Object _) {});
    }
    final n = NotificationHistory.items.value.where((n) => n.id == response.payload).firstOrNull;
    AppLog.info(LogArea.notification, 'System notification opened: ${n?.message ?? response.payload}');
    n?.onTap?.call();
  }
}
