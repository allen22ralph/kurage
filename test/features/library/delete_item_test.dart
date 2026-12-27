import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_client/app/providers.dart';
import 'package:jellyfin_client/core/jellyfin/items.dart';
import 'package:jellyfin_client/core/jellyfin/models.dart';
import 'package:jellyfin_client/features/library/widgets/delete_item.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_server.dart';

void main() {
  group('who may delete', () {
    JellyfinUser user(Map<String, Object?> policy) =>
        JellyfinUser.fromJson({'Id': 'u1', 'Name': 'sam', 'Policy': policy});

    test('administrators and users allowed to delete', () {
      expect(user({'IsAdministrator': true}).canDeleteContent, isTrue);
      expect(user({'EnableContentDeletion': true}).canDeleteContent, isTrue);
      expect(
        user({'EnableContentDeletionFromFolders': ['lib1']}).canDeleteContent,
        isTrue,
        reason: 'allowed in some libraries',
      );
    });

    test('everyone else not', () {
      expect(user({}).canDeleteContent, isFalse);
      expect(user({'EnableContentDeletion': false, 'EnableContentDeletionFromFolders': <String>[]}).canDeleteContent, isFalse);
    });
  });

  test('films, shows, seasons and episodes can be deleted; other things not', () {
    for (final type in ['Movie', 'Series', 'Season', 'Episode']) {
      expect(canDeleteFromServer(BaseItem.fromJson(itemJson('x', 'X', type: type))), isTrue, reason: type);
    }
    expect(canDeleteFromServer(BaseItem.fromJson(itemJson('x', 'X', type: 'Playlist'))), isFalse);
  });

  test('the warning says what goes', () {
    final show = deleteWording(BaseItem.fromJson(itemJson('s', 'Frieren', type: 'Series')));
    expect(show.title, 'Delete "Frieren" from the server?');
    expect(show.body, contains('Every season and episode of Frieren'));
    expect(show.body, contains("can't be undone"));
    final ep = deleteWording(BaseItem.fromJson(itemJson('e', 'The Journey', type: 'Episode', extra: {
      'SeriesName': 'Frieren',
      'ParentIndexNumber': 1,
      'IndexNumber': 3,
    })));
    expect(ep.title, 'Delete this episode from the server?');
    expect(ep.body, startsWith('Frieren · S1:E3: "The Journey"'));
  });

  group('asking first', () {
    late FakeServer server;
    final episode = BaseItem.fromJson(itemJson('ep1', 'First', type: 'Episode'));
    bool? result;

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> open(WidgetTester tester) async {
      result = null;
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues(signedInStorage());
      final c = ProviderContainer(overrides: fakeServerOverrides(server));
      addTearDown(c.dispose);
      await tester.runAsync(() => c.read(sessionControllerProvider.future));
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => result = await confirmDeleteItem(context, episode),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    setUp(() => server = FakeServer({'DELETE /Items/ep1': (204, null)}));

    testWidgets('Cancel deletes nothing', (tester) async {
      await open(tester);
      expect(find.text('Delete this episode from the server?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(server.requestsTo('/Items/ep1'), isEmpty);
      expect(result, isFalse);
    });

    testWidgets('Delete deletes it and lists load again', (tester) async {
      final before = itemsDeleted.value;
      await open(tester);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      final sent = server.requestsTo('/Items/ep1');
      expect(sent, hasLength(1));
      expect(sent.single.method, 'DELETE');
      expect(result, isTrue);
      expect(itemsDeleted.value, greaterThan(before));
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a refusal is shown and nothing is reported deleted', (tester) async {
      server = FakeServer({'DELETE /Items/ep1': (403, null)});
      final before = itemsDeleted.value;
      await open(tester);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(result, isFalse);
      expect(itemsDeleted.value, before);
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
