import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_client/app/layout.dart';
import 'package:jellyfin_client/app/providers.dart';
import 'package:jellyfin_client/core/jellyfin/items.dart';
import 'package:jellyfin_client/features/library/widgets/card_actions.dart';
import 'package:jellyfin_client/features/library/widgets/media_card.dart';
import 'package:jellyfin_client/features/library/widgets/media_row.dart';
import 'package:jellyfin_client/features/library/widgets/side_scroll.dart';
import 'package:jellyfin_client/features/settings/appearance.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_server.dart';

void main() {
  final items = [
    for (var i = 0; i < 20; i++)
      BaseItem.fromJson(itemJson('m$i', 'Movie $i', extra: {
        'RunTimeTicks': 24 * 600000000,
        'UserData': {'Played': false, 'PlaybackPositionTicks': 6 * 600000000, 'PlayedPercentage': 25.0},
      })),
  ];

  Future<ProviderContainer> pump(WidgetTester tester, RowStyle style, {Size size = const Size(1200, 800)}) async {
    SharedPreferences.setMockInitialValues({'appearance.rowStyle': style.name});
    FlutterSecureStorage.setMockInitialValues(signedInStorage());
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(overrides: [...fakeServerOverrides(FakeServer({})), isTvProvider.overrideWithValue(false)]);
    addTearDown(c.dispose);
    await c.read(appearanceProvider.future);
    await c.read(sessionControllerProvider.future);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        home: Scaffold(
          body: MediaRow(
            title: 'Continue watching',
            items: AsyncData(items),
            onItemPressed: (_) {},
            cardRow: CardRow.continueWatching,
            shape: CardShape.landscape,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets('Paged: ‹ › by the title move the row a page; time left on Continue watching', (tester) async {
    await pump(tester, RowStyle.paged);
    expect(find.byTooltip('More'), findsOneWidget);
    final back = tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left));
    expect(back.onPressed, isNull, reason: 'at the start: nothing back');
    final list = tester.widget<ListView>(find.byType(ListView));
    final controller = list.controller!;
    expect(controller.offset, 0);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(800), reason: 'about a page on');
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left)).onPressed, isNotNull);
    expect(find.text('18m left'), findsWidgets);
  });

  testWidgets('Classic: rows as before (no pager, no time left)', (tester) async {
    await pump(tester, RowStyle.classic);
    expect(find.byType(RowPager), findsOneWidget);
    expect(find.byTooltip('More'), findsNothing);
    expect(find.text('18m left'), findsNothing);
    expect(find.byType(MediaCard), findsWidgets);
  });

  for (final style in RowStyle.values) {
    testWidgets('${style.name}: cards scrolled in later are there at once (no entrance)', (tester) async {
      await pump(tester, style);
      final controller = tester.widget<ListView>(find.byType(ListView)).controller!;
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final late = tester.widgetList<RowItem>(find.byType(RowItem)).where((r) => r.index >= 12).toList();
      expect(late, isNotEmpty);
      for (final r in late) {
        final row = find.byWidget(r);
        final opacity = tester.widget<Opacity>(find.descendant(of: row, matching: find.byType(Opacity)).first);
        expect(opacity.opacity, 1, reason: 'card ${r.index} waits for no entrance');
      }
    });
  }

  testWidgets('a phone: the card at the front of Continue watching previews, whichever it is after a swipe', (tester) async {
    await pump(tester, RowStyle.classic, size: const Size(400, 800));
    MediaCard card(int i) => tester.widget<MediaCard>(find.byWidgetPredicate((w) => w is MediaCard && w.item.id == 'm$i'));
    expect(card(0).previewBySelf, isTrue, reason: 'the first card, at the start');
    final controller = tester.widget<ListView>(find.byType(ListView)).controller!;
    final stride = tester.getTopLeft(find.byWidget(card(1))).dx - tester.getTopLeft(find.byWidget(card(0))).dx;
    controller.jumpTo(stride * 2);
    await tester.pump();
    expect(card(2).previewBySelf, isTrue, reason: 'swiped on two: the third is at the front');
    expect(find.byWidgetPredicate((w) => w is MediaCard && w.previewBySelf), findsOneWidget, reason: 'only one plays');
  });
}
