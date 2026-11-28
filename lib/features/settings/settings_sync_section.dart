import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/time_ago.dart';
import 'settings_sync.dart';

/// Settings > Account & server: whether this device's settings follow the
/// account, when they last synced, and Sync now.
class SettingsSyncSection extends ConsumerWidget {
  const SettingsSyncSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(settingsSyncProvider);
    final theme = Theme.of(context);
    final String status;
    if (!sync.enabled) {
      status = 'Off: settings here stay on this device.';
    } else if (sync.syncing) {
      status = 'Syncing…';
    } else if (sync.error != null) {
      status = sync.error!;
    } else if (sync.lastSynced != null) {
      status = 'Synced ${timeAgo(sync.lastSynced!)}';
    } else {
      status = 'Not synced yet';
    }
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.sync),
          title: const Text('Sync settings with your account'),
          subtitle: const Text(
            'Theme and look, Home, the player, playback, anime and update settings, and the '
            "server's addresses follow you to every device signed in as you. Hardware decoding, "
            'Effects and the watch-together audio delay stay on each device.',
          ),
          isThreeLine: true,
          value: sync.enabled,
          onChanged: (on) => ref.read(settingsSyncProvider.notifier).setEnabled(on),
        ),
        ListTile(
          leading: const SizedBox(width: 24),
          title: Text(
            status,
            style: sync.error != null && sync.enabled
                ? TextStyle(color: theme.colorScheme.error)
                : theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          trailing: TextButton(
            onPressed: !sync.enabled || sync.syncing ? null : () => ref.read(settingsSyncProvider.notifier).sync(),
            child: const Text('Sync now'),
          ),
        ),
      ],
    );
  }
}
