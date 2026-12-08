import 'dart:math' as math;

import 'package:figureout/src/game_modes/endless_game_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('spawn rate follows the ~1/s at 60s, ~3.5/s at 180s curve', () {
    final c = EndlessGameController(random: math.Random(1));
    expect(c.spawnRate(0), closeTo(0.5, 0.01));
    expect(c.spawnRate(60), closeTo(0.96, 0.05));
    expect(c.spawnRate(180), closeTo(3.5, 0.1));
    // Breather right after an unlock slows spawning.
    expect(c.spawnRate(EndlessGameController.blinkUnlock + 1),
        lessThan(c.spawnRate(EndlessGameController.blinkUnlock - 1)));
  });

  test('triangles stay under 10% with HP 1', () {
    final c = EndlessGameController(random: math.Random(2));
    final enemies = List.generate(5000, (_) => c.generateRandomEnemy(130, 1));
    final triangles = enemies.where((e) => e.shape.startsWith('Triangle')).toList();
    expect(triangles.length / enemies.length, lessThan(0.10));
    expect(triangles.where((e) => !e.darkYN).every((e) => e.energy == 1), isTrue);
  });

  test('no gimmicks before they unlock', () {
    final c = EndlessGameController(random: math.Random(3));
    for (var i = 0; i < 500; i++) {
      final e = c.generateRandomEnemy(10, 1);
      expect(e.darkYN, isFalse);
      expect(e.movement, isEmpty);
      expect(e.isBlinking, isFalse);
      expect(e.order, isNull);
      expect(e.energy, inInclusiveRange(1, 2));
      expect(e.shape.startsWith('Triangle') || e.shape.startsWith('Pentagon'), isFalse);
    }
    expect(c.shouldSpawnParabolaVolley(60), isFalse);
  });
}
