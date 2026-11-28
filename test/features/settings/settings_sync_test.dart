import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_client/app/providers.dart';
import 'package:jellyfin_client/core/settings_sync_merge.dart';
import 'package:jellyfin_client/features/settings/appearance.dart';
import 'package:jellyfin_client/features/settings/settings_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_server.dart';

void main() {
  group('merging', () {
    test('first sync on a device: the account wins, this device fills in the rest', () {
      final m = mergeSettings(
        local: {'theme.id': '"classic"', 'playback.autoPlayNext': 'false'},
        remote: {'theme.id': '"depth"'},
      );
      expect(m.merged, {'theme.id': '"depth"', 'playback.autoPlayNext': 'false'});
      expect(m.toApply, {'theme.id': '"depth"'});
    });

    test('changed on one side: that side; on both: this device', () {
      final base = {'a': '1', 'b': '1', 'c': '1', 'd': '1'};
      final m = mergeSettings(
        base: base,
        local: {'a': '2', 'b': '1', 'c': '3', 'd': '1'},
        remote: {'a': '1', 'b': '5', 'c': '4'},
      );
      expect(m.merged, {'a': '2', 'b': '5', 'c': '3'}, reason: 'd was removed on the account');
      expect(m.toApply, {'b': '5'});
      expect(m.toRemove, {'d'});
      expect(m.changesRemote({'a': '1', 'b': '5', 'c': '4'}), isTrue);
    });

    test('values come back as the types they were', () {
      for (final v in [true, 3, 0.5, 'x', ['a', 'b']]) {
        expect(decodeSetting(encodeSetting(v)), v);
      }
      expect(decodeSetting('{"not":"a setting"}'), isNull);
    });
  });

  test('what follows the account, and what stays on the device', () {
    for (final k in ['theme.id', 'appearance.accent', 'playback.defaultQuality', 'home.layout.srv1.u1', 'player.keybindings']) {
      expect(isSyncedSetting(k), isTrue, reason: k);
    }
    for (final k in ['appearance.effects', 'playback.hardwareDecoding', 'anime.malClientId', 'syncplay.audioDelayMs',
        'device_id', 'sync.base.srv1.u1']) {
      expect(isSyncedSetting(k), isFalse, reason: k);
    }
  });

  group('with the server', () {
    late FakeServer server;

    Future<ProviderContainer> signedIn(Map<String, Object> prefs, Map<String, String> remote) async {
      SharedPreferences.setMockInitialValues(prefs);
      FlutterSecureStorage.setMockInitialValues(signedInStorage());
      server = FakeServer({
        '/DisplayPreferences/$preferencesId': (200, {'Id': preferencesId, 'CustomPrefs': remote}),
        'POST /DisplayPreferences/$preferencesId': (204, null),
      });
      final c = ProviderContainer(overrides: [
        clientInfoProvider.overrideWithValue(testClientInfo),
        dioFactoryProvider.overrideWithValue(() => Dio()..httpClientAdapter = server),
      ]);
      addTearDown(c.dispose);
      await c.read(sessionControllerProvider.future);
      return c;
    }

    Map<String, dynamic> sent() =>
        (server.requests.lastWhere((r) => r.method == 'POST').data as Map)['CustomPrefs'] as Map<String, dynamic>;

    test("a new device takes the account's look, and sends what the account didn't have", () async {
      final c = await signedIn(
        {'appearance.accent': 'red', 'playback.autoPlayNext': false, 'appearance.effects': 'lite'},
        {'appearance.accent': '"violet"'},
      );
      expect((await c.read(appearanceProvider.future)).accent.name, isNot('violet'));
      await c.read(settingsSyncProvider.notifier).sync();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('appearance.accent'), 'violet');
      expect(sent(), containsPair('playback.autoPlayNext', 'false'));
      expect(sent().keys, isNot(contains('appearance.effects')), reason: "this device's own");
      expect(sent(), contains(addressesKey));
      expect(c.read(settingsSyncProvider).lastSynced, isNotNull);
    });

    test('a change here is sent; nothing new on either side sends nothing', () async {
      final c = await signedIn({'playback.autoPlayNext': true}, {});
      await c.read(settingsSyncProvider.notifier).sync();
      final posts = server.requests.where((r) => r.method == 'POST').length;
      final remote = sent().map((k, v) => MapEntry(k, v as String));
      server.routes['/DisplayPreferences/$preferencesId'] = (200, {'CustomPrefs': remote});

      await c.read(settingsSyncProvider.notifier).sync();
      expect(server.requests.where((r) => r.method == 'POST').length, posts, reason: 'nothing changed');

      await (await SharedPreferences.getInstance()).setBool('playback.autoPlayNext', false);
      await c.read(settingsSyncProvider.notifier).sync();
      expect(sent(), containsPair('playback.autoPlayNext', 'false'));
    });

    test('turned off: no sync', () async {
      final c = await signedIn({'sync.enabled': false}, {'appearance.accent': '"violet"'});
      await c.read(settingsSyncProvider.notifier).sync();
      expect(server.requests, isEmpty);
    });

    test("the server's addresses follow too", () async {
      final c = await signedIn({}, {addressesKey: jsonEncode(['https://jellyfin.home.arpa', 'https://jf.example.ts.net'])});
      await c.read(settingsSyncProvider.notifier).sync();
      expect(c.read(sessionControllerProvider).value!.addresses.map((a) => a.host),
          containsAll(['jellyfin.home.arpa', 'jf.example.ts.net']));
    });
  });
}
