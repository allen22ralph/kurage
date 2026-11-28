import 'dart:io';

import 'package:flutter/material.dart';

import '../../app/system_notifications.dart';

/// Settings > Notifications: the bell's news as the phone's / PC's own
/// notifications too, while Kurage isn't in front.
class NotificationSettingsSection extends StatefulWidget {
  const NotificationSettingsSection({super.key});

  @override
  State<NotificationSettingsSection> createState() => _NotificationSettingsSectionState();
}

class _NotificationSettingsSectionState extends State<NotificationSettingsSection> with WidgetsBindingObserver {
  /// Android: the phone lets the app notify (null: unknown or not Android).
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from the phone's settings: read it again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final allowed = await SystemNotifications.allowedByPhone().catchError((Object _) => null);
    if (mounted) setState(() => _allowed = allowed);
  }

  Future<void> _set(bool on) async {
    await SystemNotifications.setEnabled(on);
    await _check();
  }

  @override
  Widget build(BuildContext context) {
    final device = Platform.isAndroid ? 'phone' : 'PC';
    if (!SystemNotifications.supported) {
      return const ListTile(
        leading: Icon(Icons.notifications_off_outlined),
        title: Text('Not available on this device'),
        subtitle: Text("News stays in the app's bell"),
      );
    }
    return ValueListenableBuilder<bool>(
      valueListenable: SystemNotifications.enabled,
      builder: (context, on, _) => Column(
        children: [
          SwitchListTile(
            secondary: const Icon(Icons.notifications_outlined),
            title: Text('Show on your $device too'),
            subtitle: Text(
              "While Kurage isn't the app in front: downloads finished or failed, requests now available, "
              'new versions and watch-together invites. Tap one to open what it is about.',
            ),
            value: on,
            onChanged: _set,
          ),
          if (on && _allowed == false)
            ListTile(
              leading: Icon(Icons.warning_amber_rounded, color: Theme.of(context).colorScheme.error),
              title: const Text('Your phone has notifications off for Kurage'),
              subtitle: const Text('Turn them on in its settings'),
              trailing: const Icon(Icons.open_in_new),
              onTap: SystemNotifications.openPhoneSettings,
            ),
        ],
      ),
    );
  }
}
