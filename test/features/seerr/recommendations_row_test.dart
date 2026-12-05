import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_client/app/app.dart';
import 'package:jellyfin_client/core/seerr/seerr_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_server.dart';

void main() {
  late FakeServer server;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final show = itemJson('ch', 'Chitose', type: 'Series', extra: {
      'ProviderIds': {'Tmdb': '7'},
    });
    final other = itemJson('fr', 'Frieren', type: 'Series', extra: {
      'ProviderIds': {'Tmdb': '30'},
    });
    server = FakeServer({
      '/UserViews': (200, pageJson([itemJson('lib1', 'Anime', type: 'CollectionFolder', extra: {'CollectionType': 'tvshows'})])),
      '/UserItems/Resume': (200, pageJson([])),
      '/Shows/NextUp': (200, pageJson([])),
      '/Items/Latest': (200, [show]),
      // The library index: Frieren is on the server, though Seerr doesn't know.
      '/Items': (200, pageJson([show, other])),
      '/Items/ch': (200, show),
      '/Items/ch/Similar': (200, pageJson([])),
      '/Shows/ch/Seasons': (200, pageJson([])),
      '/Shows/ch/Episodes': (200, pageJson([])),
      '/api/v1/tv/7': (200, {'id': 7, 'name': 'Chitose', 'seasons': <Object>[]}),
      '/api/v1/tv/7/recommendations': (200, {
        'results': [
          {'id': 10, 'name': 'Horimiya', 'firstAirDate': '2021-01-10'},
          {'id': 20, 'name': 'Kaguya', 'mediaInfo': {'status': 5}},
          {'id': 30, 'name': 'Frieren'},
        ],
        'totalPages': 1,
      }),
      '/api/v1/request': (200, {'results': <Object>[]}),
    });
  });

  testWidgets("a show's page suggests titles like it that aren't on the server", (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      ...signedInStorage(),
      'seerr.account': jsonEncode({
        'baseUrl': 'https://seerr.home.arpa',
        'userId': 3,
        'displayName': 'sam',
        'permissions': SeerrPermission.request,
        'cookie': 'connect.sid=s%3Aabc',
      }),
    });
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(overrides: fakeServerOverrides(server));
    addTearDown(c.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const JellyfinClientApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chitose').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Not in your library'), 300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();

    expect(find.text('Not in your library'), findsOneWidget);
    expect(find.text('Horimiya'), findsOneWidget);
    expect(find.text('Kaguya'), findsNothing, reason: 'Seerr says it is available');
    expect(find.text('Frieren'), findsNothing, reason: 'the library has it');
  });

  testWidgets('without Seerr the row is not there', (tester) async {
    FlutterSecureStorage.setMockInitialValues(signedInStorage());
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(overrides: fakeServerOverrides(server));
    addTearDown(c.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const JellyfinClientApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chitose').last);
    await tester.pumpAndSettle();

    expect(find.text('Not in your library'), findsNothing);
    expect(server.requestsTo('/api/v1/tv/7/recommendations'), isEmpty);
  });

  testWidgets("an anime's page suggests only anime", (tester) async {
    server.routes['/api/v1/tv/7'] = (200, {
      'id': 7,
      'name': 'Chitose',
      'originalLanguage': 'ja',
      'genres': [
        {'id': 16, 'name': 'Animation'},
      ],
      'seasons': <Object>[],
    });
    server.routes['/api/v1/tv/7/recommendations'] = (200, {
      'results': [
        {'id': 10, 'name': 'Horimiya', 'genreIds': [16, 35], 'originalLanguage': 'ja'},
        {'id': 40, 'name': 'The Office', 'genreIds': [35], 'originalLanguage': 'en'},
        {'id': 50, 'name': 'Bluey', 'genreIds': [16], 'originalLanguage': 'en'},
      ],
      'totalPages': 2,
    });
    FlutterSecureStorage.setMockInitialValues({
      ...signedInStorage(),
      'seerr.account': jsonEncode({
        'baseUrl': 'https://seerr.home.arpa',
        'userId': 3,
        'displayName': 'sam',
        'permissions': SeerrPermission.request,
        'cookie': 'connect.sid=s%3Aabc',
      }),
    });
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(overrides: fakeServerOverrides(server));
    addTearDown(c.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const JellyfinClientApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chitose').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Not in your library'), 300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();

    expect(find.text('Horimiya'), findsOneWidget, reason: 'once, though page 2 repeats it');
    expect(find.text('The Office'), findsNothing, reason: 'not animation');
    expect(find.text('Bluey'), findsNothing, reason: 'animation, but not anime');
  });
}
