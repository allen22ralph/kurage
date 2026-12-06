import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_client/features/home/depth/preview.dart';

void main() {
  const screen = Size(400, 800);

  test('a card on screen plays', () {
    expect(mostlyOnScreen(const Rect.fromLTWH(16, 300, 300, 170), screen), isTrue);
  });

  test('a card swiped off to the side stops, though still level on screen', () {
    expect(mostlyOnScreen(const Rect.fromLTWH(-320, 300, 300, 170), screen), isFalse, reason: 'swiped left, gone');
    expect(mostlyOnScreen(const Rect.fromLTWH(-200, 300, 300, 170), screen), isFalse, reason: 'two thirds off');
    expect(mostlyOnScreen(const Rect.fromLTWH(-100, 300, 300, 170), screen), isTrue, reason: 'a third off: still mostly there');
    expect(mostlyOnScreen(const Rect.fromLTWH(350, 300, 300, 170), screen), isFalse, reason: 'off the right');
  });

  test('a card scrolled off the top or bottom stops', () {
    expect(mostlyOnScreen(const Rect.fromLTWH(16, -150, 300, 170), screen), isFalse);
    expect(mostlyOnScreen(const Rect.fromLTWH(16, 750, 300, 170), screen), isFalse);
  });
}
