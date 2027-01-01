import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_client/app/providers.dart';
import 'package:jellyfin_client/core/jellyfin/items.dart';
import 'package:jellyfin_client/features/library/library_providers.dart';
import 'package:jellyfin_client/features/player/widgets/episode_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_server.dart';

Map<String, dynamic> episode(String id, int season, int number, {bool played = false}) => itemJson(
      id,
      'Episode $number',
      type: 'Episode',
      extra: {
        'SeriesId': 'show',
        'SeriesName': 'Frieren',
        'SeasonId': 's$season',
        'ParentIndexNumber': season,
        'IndexNumber': number,
        'RunTimeTicks': 24 * 600000000,
        'UserData': {'Played': played, 'PlaybackPositionTicks': 0},
      },
    );

void main() {
  late FakeServer server;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues(signedInStorage());
    server = FakeServer({
      '/Shows/show/Seasons': (
        200,
        pageJson([
          itemJson('s0', 'Specials', type: 'Season', extra: {'IndexNumber': 0}),
          itemJson('s1', 'Season 1', type: 'Season', extra: {'IndexNumber': 1}),
          itemJson('s2', 'Season 2', type: 'Season', extra: {'IndexNumber': 2}),
        ]),
      ),
      '/Shows/show/Episodes': (200, pageJson([episode('e21', 2, 1, played: true), episode('e22', 2, 2), episode('e23', 2, 3)])),
      '/Users/Me': (200, {'Id': 'u1', 'Name': 'sam', 'Policy': {'EnableContentDeletion': true}}),
      'POST /UserPlayedItems/e23': (200, <String, Object?>{}),
    });
  });

  Future<BaseItem?> open(WidgetTester tester, {required BaseItem current}) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(overrides: fakeServerOverrides(server));
    addTearDown(c.dispose);
    await c.read(sessionControllerProvider.future);
    BaseItem? picked;
    var closed = false;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                picked = await showEpisodePanel(context, library: c.read(libraryApiProvider), current: current);
                closed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(EpisodePanel), findsOneWidget);
    expect(find.text('Season 1'), findsOneWidget);
    expect(find.text('Season 2'), findsOneWidget);
    final tabs = tester.getTopLeft(find.text('Specials')).dx;
    expect(tabs, greaterThan(tester.getTopLeft(find.text('Season 2')).dx), reason: 'specials after the seasons');
    expect(find.text('E2 · Episode 2'), findsOneWidget, reason: "opens on the current episode's season");
    expect(find.textContaining('Playing'), findsOneWidget);
    expect(find.textContaining('Watched'), findsOneWidget);
    await tester.tap(find.text('E3 · Episode 3'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    return picked;
  }

  Future<ProviderContainer> show(WidgetTester tester, BaseItem current) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(overrides: fakeServerOverrides(server));
    addTearDown(c.dispose);
    await c.read(sessionControllerProvider.future);
    await tester.runAsync(() => c.read(currentUserProvider.future));
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showEpisodePanel(context, library: c.read(libraryApiProvider), current: current),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> rightClick(WidgetTester tester, String text) async {
    await tester.tapAt(tester.getCenter(find.text(text)), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
  }

  testWidgets("right-click on an episode: its menu; Mark watched tells the server and reloads the list", (tester) async {
    await show(tester, BaseItem.fromJson(episode('e22', 2, 2)));
    await rightClick(tester, 'E3 · Episode 3');
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Mark watched'), findsOneWidget);
    expect(find.text('Delete from server…'), findsOneWidget);
    expect(find.text('Go to Frieren'), findsNothing, reason: "nothing that leaves the player");
    final before = server.requestsTo('/Shows/show/Episodes').length;
    await tester.tap(find.text('Mark watched'));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.method == 'POST' && r.uri.path == '/UserPlayedItems/e23'), hasLength(1));
    expect(server.requestsTo('/Shows/show/Episodes').length, greaterThan(before), reason: 'the list loads again');
    expect(find.byType(EpisodePanel), findsOneWidget, reason: 'the list stays open');
  });

  testWidgets("the one playing: no Play, and it can't be deleted from the player", (tester) async {
    await show(tester, BaseItem.fromJson(episode('e22', 2, 2)));
    await rightClick(tester, 'E2 · Episode 2');
    expect(find.text('Mark watched'), findsOneWidget);
    expect(find.text('Play'), findsNothing);
    expect(find.text('Resume'), findsNothing);
    expect(find.text('Delete from server…'), findsNothing);
  });

  testWidgets("Play in an episode's menu switches to it, as a tap does", (tester) async {
    BaseItem? picked;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(overrides: fakeServerOverrides(server));
    addTearDown(c.dispose);
    await c.read(sessionControllerProvider.future);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showEpisodePanel(
              context,
              library: c.read(libraryApiProvider),
              current: BaseItem.fromJson(episode('e22', 2, 2)),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await rightClick(tester, 'E3 · Episode 3');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(picked?.id, 'e23');
    expect(find.byType(EpisodePanel), findsNothing);
  });

  testWidgets("the player's episode list: seasons, then specials; picking another episode returns it", (tester) async {
    final current = BaseItem.fromJson(episode('e22', 2, 2));
    final picked = await open(tester, current: current);
    expect(picked?.id, 'e23');
    expect(server.requests.any((r) => r.uri.queryParameters['seasonId'] == 's2'), isTrue, reason: 'asked for season 2');
  });
}
