import 'dart:math' as math;

import 'package:figureout/src/game_modes/endless_game_controller.dart';
import 'package:figureout/src/routes/nickname_dialog.dart';
import 'package:figureout/src/services/leaderboard_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Nickname edits only persist on save and do not add scores', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await LeaderboardService.updateNickname('Original');
    final saved = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    NicknameDialog(nickname: 'Original', onSaved: saved.add),
              ),
              child: const Text('Edit'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.casino));
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(await LeaderboardService.getOrCreateNickname(), 'Original');

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  Player  ');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(saved, ['Player']);
    expect(await LeaderboardService.getOrCreateNickname(), 'Player');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('user_scores_history_json'), isFalse);
    expect(find.byType(NicknameDialog), findsNothing);
  });

  test('spawn rate follows the ~1/s at 60s, ~3.5/s at 180s curve', () {
    final c = EndlessGameController(random: math.Random(1));
    expect(c.spawnRate(0), closeTo(0.5, 0.01));
    expect(c.spawnRate(60), closeTo(0.96, 0.05));
    expect(c.spawnRate(180), closeTo(3.5, 0.1));
    // Breather right after an unlock slows spawning.
    expect(
      c.spawnRate(EndlessGameController.blinkUnlock + 1),
      lessThan(c.spawnRate(EndlessGameController.blinkUnlock - 1)),
    );
  });

  test('triangles stay under 10% with HP 1', () {
    final c = EndlessGameController(random: math.Random(2));
    final enemies = List.generate(5000, (_) => c.generateRandomEnemy(130, 1));
    final triangles = enemies
        .where((e) => e.shape.startsWith('Triangle'))
        .toList();
    expect(triangles.length / enemies.length, lessThan(0.10));
    expect(
      triangles.where((e) => !e.darkYN).every((e) => e.energy == 1),
      isTrue,
    );
  });

  test('attack timers mix long and short and shrink over time', () {
    final c = EndlessGameController(random: math.Random(4));
    List<double> timers(double t) =>
        List.generate(2000, (_) => c.generateRandomEnemy(t, 1))
            .where((e) => !e.darkYN && !e.shape.startsWith('Pentagon'))
            .map((e) => e.attackSeconds!)
            .toList();
    final early = timers(0);
    final late = timers(200);
    expect(early.reduce(math.min), greaterThanOrEqualTo(4.0));
    expect(early.reduce(math.max), lessThanOrEqualTo(7.0));
    expect(early.reduce(math.max) - early.reduce(math.min), greaterThan(2.0));
    expect(late.reduce(math.max), lessThanOrEqualTo(3.5));
    expect(late.reduce(math.min), greaterThanOrEqualTo(1.5));
  });

  test('no gimmicks before they unlock', () {
    final c = EndlessGameController(random: math.Random(3));
    for (var i = 0; i < 500; i++) {
      final e = c.generateRandomEnemy(5, 1);
      expect(e.darkYN, isFalse);
      expect(e.movement, isEmpty);
      expect(e.isBlinking, isFalse);
      expect(e.order, isNull);
      expect(e.energy, inInclusiveRange(1, 2));
      expect(
        e.shape.startsWith('Triangle') || e.shape.startsWith('Pentagon'),
        isFalse,
      );
    }
    expect(c.shouldSpawnParabolaVolley(50), isFalse);
  });
}
