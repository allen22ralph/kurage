import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/providers.dart';
import '../../core/log/app_log.dart';
import '../../core/settings_sync_merge.dart';
import '../../core/storage/session_store.dart';
import '../../theme/theme_choice.dart';
import '../anime/anime_settings.dart';
import '../home/home_actions.dart';
import '../home/home_header_settings.dart';
import '../home/home_layout.dart';
import '../home/this_week.dart';
import '../library/widgets/card_actions.dart';
import '../library/widgets/episode_swipe.dart';
import '../player/player_look.dart';
import '../seerr/request_window.dart';
import '../syncplay/syncplay_service.dart';
import '../update/updater.dart';
import 'appearance.dart';
import 'keybindings.dart';
import 'playback_settings.dart';

/// Whether this device's settings follow the account (on unless turned off
/// here; kept on the device).
const _enabledKey = 'sync.enabled';

/// The settings as both held them at the last sync, per account.
String _baseKey(StoredSession s) => 'sync.base.${s.serverId}.${s.userId}';

/// The server's addresses (kept with the sign-in, not in preferences).
const addressesKey = '_addresses';

/// Settings that follow the account: how the app looks and behaves.
const _synced = [
  'appearance.',
  'theme.',
  'homeHeader.',
  'homeBar.',
  'home.layout.',
  'home.nextUpHidden.',
  'home.thisWeek.source',
  'library.swipe',
  'playerLook.',
  'player.keybindings',
  'playback.',
  'anime.',
  'seerr.requestWindow',
  'syncplay.pauseOnLeave',
  'update.',
];

/// …but not these, which belong to the device: how much it can draw and
/// decode, its sound's delay, MyAnimeList's app ID and logs, and what's
/// already kept on the account another way.
const _deviceOnly = [
  'appearance.effects',
  'playback.hardwareDecoding',
  'playback.seriesTracks',
  'anime.malClientId',
  'anime.syncLog',
  'anime.syncQueue',
];

bool isSyncedSetting(String key) =>
    _synced.any(key.startsWith) && !_deviceOnly.any(key.startsWith);

/// A value too large for the account's preferences (an imported theme with
/// its pictures, say) stays on the device.
const _maxValueLength = 16000;

/// Where they're kept: the account's display preferences for this app, as
/// for the watchlist's order and each show's tracks.
const preferencesId = 'jellyfin-client-settings';
const _client = 'jellyfin-client';

/// Whether the app syncs by itself (off in tests).
final settingsSyncAutoProvider = Provider<bool>((_) => true);

class SettingsSyncState {
  const SettingsSyncState({this.enabled = true, this.syncing = false, this.lastSynced, this.error});

  final bool enabled;
  final bool syncing;
  final DateTime? lastSynced;
  final String? error;

  SettingsSyncState copyWith({bool? enabled, bool? syncing, DateTime? lastSynced, String? error, bool clearError = false}) =>
      SettingsSyncState(
        enabled: enabled ?? this.enabled,
        syncing: syncing ?? this.syncing,
        lastSynced: lastSynced ?? this.lastSynced,
        error: clearError ? null : (error ?? this.error),
      );
}

final settingsSyncProvider = NotifierProvider<SettingsSync, SettingsSyncState>(SettingsSync.new);

/// Keeps this device's settings and the account's in step: pulled when the
/// app starts or comes back and every ten minutes, pushed soon after one
/// changes here (looked for every half minute).
class SettingsSync extends Notifier<SettingsSyncState> {
  Timer? _pull;
  Timer? _look;
  Future<void>? _running;

  @override
  SettingsSyncState build() {
    ref.onDispose(() {
      _pull?.cancel();
      _look?.cancel();
    });
    unawaited(_loadEnabled());
    return const SettingsSyncState();
  }

  Future<void> _loadEnabled() async {
    final on = (await SharedPreferences.getInstance()).getBool(_enabledKey) ?? true;
    state = state.copyWith(enabled: on);
  }

  /// Starts syncing by itself (the app calls this once).
  void start() {
    if (!ref.read(settingsSyncAutoProvider)) return;
    _pull?.cancel();
    _look?.cancel();
    _pull = Timer.periodic(const Duration(minutes: 10), (_) => unawaited(sync()));
    _look = Timer.periodic(const Duration(seconds: 30), (_) => unawaited(_pushIfChanged()));
    unawaited(sync());
  }

  Future<void> setEnabled(bool on) async {
    await (await SharedPreferences.getInstance()).setBool(_enabledKey, on);
    state = state.copyWith(enabled: on, clearError: true);
    if (on) await sync();
  }

  /// Syncs if a setting changed here since the last sync.
  Future<void> _pushIfChanged() async {
    final session = ref.read(sessionControllerProvider).value;
    if (session == null || !state.enabled || _running != null) return;
    final base = await _loadBase(session);
    if (base == null) return; // never synced: the next pull does it
    final local = await _local(session);
    if (local.length == base.length && local.entries.every((e) => base[e.key] == e.value)) return;
    await sync();
  }

  /// Merges this device's settings with the account's, both ways.
  Future<void> sync() {
    return _running ??= _sync().whenComplete(() => _running = null);
  }

  Future<void> _sync() async {
    final session = ref.read(sessionControllerProvider).value;
    if (session == null || !(await _isEnabled())) return;
    state = state.copyWith(syncing: true);
    try {
      final api = ref.read(signedInApiProvider);
      final query = {'userId': session.userId, 'client': _client};
      final doc = await api.getJson('/DisplayPreferences/$preferencesId', query: query);
      final remote = <String, String>{
        for (final e in ((doc['CustomPrefs'] as Map?) ?? const {}).entries)
          if (e.value is String && (isSyncedSetting('${e.key}') || e.key == addressesKey)) '${e.key}': e.value as String,
      };
      final local = await _local(session);
      final base = await _loadBase(session);
      final merge = mergeSettings(local: local, remote: remote, base: base);
      if (ref.read(sessionControllerProvider).value?.key != session.key) return; // switched meanwhile
      await _apply(merge);
      if (merge.changesRemote(remote)) {
        await api.postJson('/DisplayPreferences/$preferencesId', query: query, body: {
          'Id': preferencesId,
          'Client': _client,
          'SortOrder': 'Ascending',
          'RememberIndexing': false,
          'RememberSorting': false,
          'ScrollDirection': 'Horizontal',
          'ShowBackdrop': true,
          'ShowSidebar': false,
          'PrimaryImageHeight': 250,
          'PrimaryImageWidth': 250,
          'CustomPrefs': merge.merged,
        });
      }
      await _saveBase(session, merge.merged);
      if (merge.toApply.isNotEmpty || merge.toRemove.isNotEmpty || merge.changesRemote(remote)) {
        AppLog.info(LogArea.app, 'Settings synced with the account: '
            '${merge.toApply.length + merge.toRemove.length} from it, '
            '${merge.changesRemote(remote) ? 'sent changes' : 'nothing to send'}');
      }
      state = state.copyWith(syncing: false, lastSynced: DateTime.now(), clearError: true);
    } on Object catch (e) {
      AppLog.warning(LogArea.app, "Couldn't sync settings with the account", error: e);
      state = state.copyWith(syncing: false, error: "Couldn't reach the server to sync.");
    }
  }

  Future<bool> _isEnabled() async => (await SharedPreferences.getInstance()).getBool(_enabledKey) ?? true;

  /// This device's synced settings, and the server's addresses.
  Future<SyncedSettings> _local(StoredSession session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final out = <String, String>{};
    for (final key in prefs.getKeys()) {
      if (!isSyncedSetting(key)) continue;
      final value = prefs.get(key);
      if (value == null) continue;
      final encoded = encodeSetting(value);
      if (encoded.length <= _maxValueLength) out[key] = encoded;
    }
    out[addressesKey] = encodeSetting([for (final a in session.addresses) a.toString()]);
    return out;
  }

  Future<SyncedSettings?> _loadBase(StoredSession session) async {
    final raw = (await SharedPreferences.getInstance()).getString(_baseKey(session));
    if (raw == null) return null;
    try {
      return (jsonDecode(raw) as Map).cast<String, String>();
    } on Object {
      return null;
    }
  }

  Future<void> _saveBase(StoredSession session, SyncedSettings merged) async =>
      (await SharedPreferences.getInstance()).setString(_baseKey(session), jsonEncode(merged));

  /// Writes what changed on the account here, and has the screens read it.
  Future<void> _apply(SyncMerge merge) async {
    if (merge.toApply.isEmpty && merge.toRemove.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    for (final e in merge.toApply.entries) {
      if (e.key == addressesKey) continue;
      switch (decodeSetting(e.value)) {
        case final bool v:
          await prefs.setBool(e.key, v);
        case final int v:
          await prefs.setInt(e.key, v);
        case final double v:
          await prefs.setDouble(e.key, v);
        case final String v:
          await prefs.setString(e.key, v);
        case final List<String> v:
          await prefs.setStringList(e.key, v);
        case _:
          break;
      }
    }
    for (final key in merge.toRemove) {
      if (key != addressesKey) await prefs.remove(key);
    }
    if (merge.toApply[addressesKey] case final raw?) {
      final list = decodeSetting(raw);
      if (list is List<String>) {
        final addresses = [for (final a in list) ?Uri.tryParse(a)];
        if (addresses.isNotEmpty) await ref.read(sessionControllerProvider.notifier).setAddresses(addresses);
      }
    }
    for (final p in _readers) {
      ref.invalidate(p);
    }
  }
}

/// The providers that read synced settings: reloaded after a sync brings
/// changes, so the app shows them at once.
final List<ProviderOrFamily> _readers = [
  appearanceProvider,
  themeChoiceProvider,
  importedThemesProvider,
  homeHeaderSettingsProvider,
  homeBarSettingsProvider,
  homeLayoutProvider,
  nextUpHiddenProvider,
  weekSourceChoiceProvider,
  episodeSwipesProvider,
  playerLookProvider,
  keybindingsProvider,
  playbackSettingsProvider,
  animeSettingsProvider,
  requestWindowStyleProvider,
  syncPlayPauseOnLeaveProvider,
  updateSettingsProvider,
];
