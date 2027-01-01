import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_client/app/middle_click_scroll.dart';

void main() {
  late ScrollController down;
  late ScrollController across;
  late int taps;

  Future<void> pumpPage(WidgetTester tester) async {
    down = ScrollController();
    across = ScrollController();
    taps = 0;
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MiddleClickScroll(
        child: Scaffold(body: ListView(
          controller: down,
          children: [
            SizedBox(
              height: 200,
              child: ListView(
                controller: across,
                scrollDirection: Axis.horizontal,
                children: [for (var i = 0; i < 30; i++) SizedBox(width: 150, child: Text('card $i'))],
              ),
            ),
            for (var i = 0; i < 60; i++)
              ListTile(title: Text('row $i'), onTap: () => taps++),
          ],
        )),
      ),
    ));
  }

  Future<void> frames(WidgetTester tester, int n) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('a middle click scrolls towards the mouse until the next click, which goes nowhere', (tester) async {
    await pumpPage(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse, buttons: kMiddleMouseButton);
    await mouse.addPointer(location: const Offset(400, 400));
    await mouse.down(const Offset(400, 400));
    await mouse.up();
    await tester.pump();
    expect(find.byIcon(Icons.unfold_more), findsOneWidget, reason: 'the marker, up and down only');
    await mouse.moveTo(const Offset(400, 550));
    await frames(tester, 30);
    expect(down.offset, greaterThan(100), reason: 'the mouse below the marker: the page scrolls down');
    expect(across.hasClients ? across.offset : 0.0, 0, reason: 'the row (if still there) stays put');

    await mouse.removePointer();
    final left = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await left.addPointer(location: const Offset(400, 550));
    await left.down(const Offset(400, 550));
    await left.up();
    await tester.pump();
    final stoppedAt = down.offset;
    await frames(tester, 30);
    expect(down.offset, stoppedAt, reason: 'the click stopped it');
    expect(taps, 0, reason: "the click that stopped it didn't reach the row under it");
    expect(find.byIcon(Icons.unfold_more), findsNothing);
  });

  testWidgets('held and dragged over a row: it scrolls both ways while held, and stops on release', (tester) async {
    await pumpPage(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse, buttons: kMiddleMouseButton);
    await mouse.addPointer(location: const Offset(400, 100));
    await mouse.down(const Offset(400, 100));
    await tester.pump();
    expect(find.byIcon(Icons.open_with), findsOneWidget, reason: 'over the row: both ways');
    await mouse.moveTo(const Offset(600, 160));
    await frames(tester, 10);
    expect(across.offset, greaterThan(50), reason: 'right of the marker: the row scrolls on');
    expect(down.offset, greaterThan(10), reason: 'below it: the page scrolls down');
    await mouse.up();
    await tester.pump();
    final (a, d) = (across.offset, down.offset);
    await frames(tester, 30);
    expect((across.offset, down.offset), (a, d), reason: 'released: stopped');

    // Scrolled far enough that the row goes: the page carries on alone.
    await mouse.down(const Offset(400, 100));
    await mouse.moveTo(const Offset(400, 590));
    await frames(tester, 60);
    expect(tester.takeException(), isNull);
    expect(across.hasClients, isFalse, reason: 'the row scrolled away');
    expect(down.offset, greaterThan(800));
    await mouse.up();
  });

  testWidgets('a middle click in a gap between widgets (by a heading) still scrolls the page', (tester) async {
    final page = ScrollController();
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MiddleClickScroll(
        child: Scaffold(
          body: ListView(
            controller: page,
            children: [
              for (var i = 0; i < 20; i++) ...[
                // A heading with empty space beside it: nothing there is hit.
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
                  child: Align(alignment: Alignment.centerLeft, child: Text('Row $i')),
                ),
                const SizedBox(height: 100),
              ],
            ],
          ),
        ),
      ),
    ));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse, buttons: kMiddleMouseButton);
    await mouse.addPointer(location: const Offset(600, 36));
    await mouse.down(const Offset(600, 36));
    await mouse.moveTo(const Offset(600, 300));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(page.offset, greaterThan(100));
    await mouse.up();
  });

  test('no speed near the marker; faster further away, either way', () {
    expect(MiddleClickScroll.speedAt(10), 0);
    expect(MiddleClickScroll.speedAt(100), greaterThan(MiddleClickScroll.speedAt(50)));
    expect(MiddleClickScroll.speedAt(-100), -MiddleClickScroll.speedAt(100));
  });
}
