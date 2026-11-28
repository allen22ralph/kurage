import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_client/features/library/depth/detail_parts.dart';

void main() {
  Future<void> pump(WidgetTester tester, int count) => tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: RoundActions(
              children: [for (var i = 0; i < count; i++) RoundAction(label: 'A$i', icon: Icons.check, onPressed: () {})],
            ),
          ),
        ),
      ));

  testWidgets('four fit across the width', (tester) async {
    await pump(tester, 4);
    expect({for (var i = 0; i < 4; i++) tester.getTopLeft(find.text('A$i')).dy}, hasLength(1));
    expect(tester.getCenter(find.text('A3')).dx, closeTo(390 * 7 / 8, 1));
    expect(find.byType(Scrollable), findsNothing);
  });

  testWidgets('more stay in the row, the fifth peeking in, and slide into view', (tester) async {
    await pump(tester, 6);
    final first = tester.getCenter(find.text('A0'));
    expect({for (var i = 0; i < 6; i++) tester.getCenter(find.text('A$i')).dy}, {first.dy});
    // The fifth starts on screen but runs past the edge.
    final fifth = tester.getTopLeft(find.text('A4')).dx;
    expect(fifth, lessThan(390));
    expect(tester.getCenter(find.text('A5')).dx, greaterThan(390));

    await tester.drag(find.byType(Scrollable), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('A5')).dx, lessThan(390));
  });
}
