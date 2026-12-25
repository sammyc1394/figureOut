import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/config/translation_data.dart';
import 'package:figureout/src/routes/tutorial_demos.dart';
import 'package:figureout/src/services/localization_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Tutorial pages retain their order and translated captions', () {
    final gestures = shapeDemos();
    expect(gestures.map((demo) => demo.captionKey(0)), [
      'tutorial_circle',
      'tutorial_triangle',
      'tutorial_rectangle',
      'tutorial_pentagon',
      'tutorial_hexagon',
    ]);
    final pages = [
      ...gestures,
      ...darkDemos(),
      ...movementDemos(),
      ...timerDemos(),
      ...orderDemos(),
    ];
    expect(pages, hasLength(23));
    for (final demo in pages) {
      for (final t in [0.0, 0.5, demo.end]) {
        expect(translationData[demo.captionKey(t)]?['en'], isNotEmpty);
        expect(demo.stage(t), isNotEmpty, reason: demo.captionKey(t));
      }
    }
  });

  testWidgets('Tap hint unlocks after the gesture and stays on during replay', (
    tester,
  ) async {
    i18n = LocalizationService('en', translationData);
    final demo = circleDemo();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(child: SizedBox(width: 240, child: demo)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 2999));
    expect(demo.ended.value, isFalse);
    await tester.pump(const Duration(milliseconds: 2));
    expect(demo.ended.value, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(demo.ended.value, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
