import 'dart:async';
import 'dart:math' as math;

import 'package:figureout/src/components/circle_shape.dart';
import 'package:figureout/src/components/pentagon_shape.dart';
import 'package:figureout/src/components/prepared_enemy.dart';
import 'package:figureout/src/components/rectangle_shape.dart';
import 'package:figureout/src/components/triangle_shape.dart';
import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/game_modes/one_second_game.dart';
import 'package:figureout/src/services/random_context.dart';
import 'package:figureout/src/services/sheet_service.dart';
import 'package:flame/components.dart';
import 'package:flame/effects.dart';
import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HoldTestGame extends OneSecondGame {
  _HoldTestGame(
    BuildContext context, {
    StageData? stage,
    super.missionIndex = 0,
  }) : super(
         navigatorContext: context,
         stages: [
           stage ??
               StageData(
                 name: 'Pentagon hold',
                 reward: '',
                 timeLimit: '60',
                 missions: const {1: []},
                 missionTimeLimits: const {1: 60},
                 missionTitle: const {},
                 missionIsBoss: const {},
               ),
         ],
         stageIndex: 0,
       );

  final penalties = <double>[];

  @override
  Future<void> runStageWithAftermath(int stageIndex, int missionIndex) async {}

  @override
  void applyTimePenalty(double seconds) {
    penalties.add(seconds);
    super.applyTimePenalty(seconds);
  }
}

Future<_HoldTestGame> _startGame(
  WidgetTester tester, {
  StageData? stage,
  int missionIndex = 0,
}) async {
  dotenv.testLoad();
  SharedPreferences.setMockInitialValues({});
  late _HoldTestGame game;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) {
          game = _HoldTestGame(
            context,
            stage: stage,
            missionIndex: missionIndex,
          );
          return GameWidget(
            game: game,
            overlayBuilderMap: {
              'aftermath': (_, __) => const SizedBox.shrink(),
            },
          );
        },
      ),
    ),
  );
  await tester.runAsync(() => game.loaded);
  await tester.pump(const Duration(milliseconds: 1));
  game.startMissionTimer(60);
  return game;
}

Future<void> _spawn(
  WidgetTester tester,
  _HoldTestGame game,
  String type,
  Vector2 point,
  int energy, {
  String movement = '',
  double? offscreenExitPenalty,
  Vector2? size,
  bool sheetPosition = false,
}) async {
  final prepared = sheetPosition
      ? game.buildPreparedEnemy(
          enemy: EnemyData(
            command: '',
            shape: type,
            movement: movement,
            position: '(${point.x.toInt()}, ${point.y.toInt()})',
            mission: 1,
            energy: energy,
            darkYN: energy < 0,
            offscreenExitPenalty: offscreenExitPenalty,
          ),
          flipY: game.flipY,
          toPlayArea: game.toPlayArea,
          checkBehavior: game.checkBehavior,
        )!
      : PreparedEnemy(
          shapeType: type,
          energy: energy,
          isDark: energy < 0,
          actPosition: point,
          attackDamage: 7,
          order: null,
          behavior: game.checkBehavior(
            movement,
            point,
            offscreenExitPenalty: offscreenExitPenalty,
          ),
          customSize: size ?? Vector2.all(80),
        );
  await tester.runAsync(
    () => game.spawnPreparedEnemy(
      prepared,
      <Component>{},
      <Component>{},
      runId: 1,
    ),
  );
  await tester.pump();
}

Future<void> _advance(WidgetTester tester, int milliseconds) async {
  for (var i = 0; i < milliseconds; i += 10) {
    await tester.pump(const Duration(milliseconds: 10));
    // Spawned behaviors resume their awaits in the real async zone used
    // to load sprites. Let those continuations run between game frames.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}

Future<void> _drag(WidgetTester tester, List<Offset> path) async {
  final finger = await tester.startGesture(path.first);
  for (final point in path.skip(1)) {
    await finger.moveTo(point);
    await tester.pump(const Duration(milliseconds: 10));
  }
  await finger.up();
  await tester.pump();
}

void _mockAudioChannels(WidgetTester tester) {
  final messenger = tester.binding.defaultBinaryMessenger;
  const audio = 'xyz.luan/audioplayers';
  for (final name in ['$audio.global', '$audio.global/events']) {
    messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
  }
  messenger.setMockMethodCallHandler(const MethodChannel(audio), (call) async {
    if (call.method == 'create') {
      final id = (call.arguments as Map)['playerId'];
      messenger.setMockMethodCallHandler(
        MethodChannel('$audio/events/$id'),
        (_) async => null,
      );
    }
    return null;
  });
}

void main() {
  for (final failEarly in [false, true]) {
    testWidgets(
      failEarly
          ? 'continue before five seconds starts the mission again at full energy'
          : 'continue restores the circle from five seconds earlier at full energy',
      (tester) async {
        _mockAudioChannels(tester);
        final stage = StageData(
          name: 'Continue rewind',
          reward: '',
          timeLimit: '60',
          missions: {
            3: [
              EnemyData(
                command: 'e',
                shape: 'Circle',
                movement: 'P(0, 100, 150)',
                position: '(0, 0)',
                mission: 3,
                energy: 3,
                darkYN: false,
              ),
            ],
          },
          missionTimeLimits: const {3: 60},
          missionTitle: const {},
          missionIsBoss: const {},
        );
        final game = await _startGame(tester, stage: stage, missionIndex: 2);
        await _spawn(tester, game, 'Circle', Vector2(400, 300), 1);
        await tester.runAsync(() async {
          unawaited(game.runSingleMissions(stage, 3));
        });
        await _advance(tester, 300);
        final circle = game.children.whereType<CircleShape>().single;
        final spawnY = game.toPlayArea(Vector2.zero(), circle.size.x / 2).y;
        circle.count = 2;
        await _advance(tester, 1700);
        final earlierY = circle.position.y;
        circle.count = 1;
        if (!failEarly) await _advance(tester, 5000);
        game.applyTimePenalty(60);
        await _advance(tester, 150);
        expect(game.currentAftermathResult, StageResult.fail);

        // The route calls this only after the ad reward and dismissal.
        game.handleAftermathContinue();
        await _advance(tester, 200);
        final resumed = game.children.whereType<CircleShape>().single;
        expect(resumed, isNot(same(circle)));
        expect(resumed.count, failEarly ? 3 : 2);
        expect(resumed.position.y, closeTo(failEarly ? spawnY : earlierY, 22));
        expect(game.currentMissionTime, 60);
        expect(game.overlays.isActive('aftermath'), isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 120));
      },
    );
  }

  test('Reordered stage columns keep attack, position and wave commands', () {
    final stage = SheetService().parseStage('Stage 1', [
      [
        '타임',
        '이동 (Move)',
        'Missions',
        'Stage 1',
        '최초 위치 (Initial X, Initial Y)',
        '공격 (Attack)',
        '도형 (Shapes)',
      ],
      ['45', '', 'M1'],
      ['', 'Z(20,30,100)', '', '', 'Top_(10,20)', '(3,5)', 'Triangle4 (2)'],
      ['', '', '', '', '', '', 'Wait 0'],
    ]);
    final wave = stage.missions[1]!;
    expect(stage.missionTimeLimits[1], 45);
    expect(wave, hasLength(2));
    expect(wave.first.energy, 2);
    expect(wave.first.position, '(10,20)');
    expect(wave.first.zOrder, ShapeZOrder.top);
    expect(wave.first.attackSeconds, 3);
    expect(wave.first.attackDamage, 5);
    expect(wave.first.movement, 'Z(20,30,100)');
    expect(wave.last.command, 'wait');
  });

  test('rectangle angle parsing resolves RD and RND and keeps health', () {
    dotenv.testLoad();
    final service = SheetService();
    final context = RandomContext();

    expect(
      service.resolveShape('Rectangle 35:200/RD(-45, -45) (-1)', context),
      'Rectangle35:200/-45(-1)',
    );
    expect(
      service.resolveShape('Rectangle 35:200/RND(45, 45)_2 (3)', context),
      'Rectangle35:200/45_2(3)',
    );
    expect(
      service.resolveShape('Rectangle 35:200/45 (-1)', context),
      'Rectangle35:200/45(-1)',
    );
  });

  testWidgets('a forbidden shape crossing a held finger ends the mission', (
    tester,
  ) async {
    final game = await _startGame(tester);
    final left = Vector2(150, 280);
    final right = Vector2(350, 280);
    await _spawn(tester, game, 'Pentagon', left, 5);
    await _spawn(tester, game, 'Pentagon', right, 5);
    await _spawn(tester, game, 'Circle', Vector2(50, 280), -1);
    final pentagons = game.children.whereType<PentagonShape>().toList();
    final forbidden = game.children.whereType<CircleShape>().single;

    final quickTap = await tester.startGesture(left.toOffset(), pointer: 3);
    await tester.pump(const Duration(milliseconds: 150));
    await quickTap.up();
    expect(pentagons.map((shape) => shape.energy), [5, 5]);

    final leftFinger = await tester.startGesture(left.toOffset(), pointer: 1);
    final rightFinger = await tester.startGesture(right.toOffset(), pointer: 2);
    await tester.pump(const Duration(milliseconds: 499));
    expect(pentagons.map((shape) => shape.energy), [5, 5]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(pentagons.map((shape) => shape.energy), [4, 4]);
    expect(game.penalties, isEmpty);
    await forbidden.add(
      MoveEffect.to(left.clone(), EffectController(duration: 0.25)),
    );
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(game.penalties, isEmpty);
    expect(game.currentMissionTime, 0);
    expect(game.currentAftermathResult, StageResult.fail);
    expect(game.overlays.isActive('aftermath'), isTrue);

    // Neither held pentagon takes more damage after game over.
    for (var frame = 0; frame < 70; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(game.penalties, isEmpty);
    expect(pentagons.map((shape) => shape.energy), [4, 4]);

    await leftFinger.up();
    await rightFinger.up();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('sheet Y aligns different shapes and sizes at spawn', (
    tester,
  ) async {
    final game = await _startGame(tester);
    await _spawn(
      tester,
      game,
      'Triangle5',
      Vector2(-120, 150),
      -1,
      sheetPosition: true,
    );
    await _spawn(
      tester,
      game,
      'Pentagon',
      Vector2(0, 150),
      2,
      sheetPosition: true,
    );
    final triangle = game.children.whereType<TriangleShape>().single;
    final pentagon = game.children.whereType<PentagonShape>().single;
    expect(triangle.size.y, isNot(pentagon.size.y));
    expect(
      triangle.toRect().center.dy,
      closeTo(pentagon.toRect().center.dy, 1e-6),
    );
    expect(triangle.toRect().center.dy, lessThan(game.playArea.position.y));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a slash crosses the exposed rectangle beside a forbidden one', (
    tester,
  ) async {
    final game = await _startGame(tester);
    await _spawn(
      tester,
      game,
      'Rectangle',
      Vector2(400, 280),
      1,
      size: Vector2(160, 24),
    );
    await _spawn(
      tester,
      game,
      'Rectangle',
      Vector2(400, 252),
      -1,
      size: Vector2(160, 24),
    );
    final target = game.children.whereType<RectangleShape>().first;
    await _drag(tester, [
      for (var x = 290.0; x <= 510; x += 20) Offset(x, 280),
    ]);
    expect(target.wasRemovedByUser, isTrue);
    expect(game.penalties, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a closed drag encloses and removes the normal triangle', (
    tester,
  ) async {
    final game = await _startGame(tester);
    await _spawn(tester, game, 'Triangle', Vector2(400, 300), 1);
    final triangle = game.children.whereType<TriangleShape>().single;
    await _drag(tester, [
      for (var i = 0; i <= 32; i++)
        Offset(
          400 + 80 * math.cos(i * math.pi / 16),
          300 + 80 * math.sin(i * math.pi / 16),
        ),
    ]);
    expect(triangle.wasRemovedByUser, isTrue);
    expect(game.penalties, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a loop grazing one triangle vertex removes a 1 HP triangle', (
    tester,
  ) async {
    final game = await _startGame(tester);
    await _spawn(tester, game, 'Triangle', Vector2(400, 300), 1);
    final triangle = game.children.whereType<TriangleShape>().single;
    final vertices = triangle.getTriangleVertices();
    final top = vertices[0].y;
    final left = vertices[1].x - 24;
    final right = vertices[2].x + 24;
    final bottom = vertices[1].y + 30;
    final centerX = vertices[0].x;

    // The upper segment passes through the apex. The other two vertices
    // have clearance from the sides and the bottom.
    await _drag(tester, [
      for (var x = centerX; x < right; x += 4) Offset(x, top),
      for (var y = top; y < bottom; y += 4) Offset(right, y),
      for (var x = right; x > left; x -= 4) Offset(x, bottom),
      for (var y = bottom; y > top; y -= 4) Offset(left, y),
      for (var x = left; x < centerX; x += 4) Offset(x, top),
      Offset(centerX, top),
    ]);
    await tester.pump(const Duration(milliseconds: 16));

    expect(triangle.wasRemovedByUser, isTrue);
    expect(game.children.whereType<TriangleShape>(), isEmpty);
    expect(game.penalties, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a tight loop hits a small triangle only without an obstacle', (
    tester,
  ) async {
    final game = await _startGame(tester);
    await _spawn(
      tester,
      game,
      'Triangle',
      Vector2(400, 300),
      1,
      size: Vector2.all(40),
    );
    final triangle = game.children.whereType<TriangleShape>().single;

    await _drag(tester, const [Offset(377, 300), Offset(423, 300)]);
    expect(triangle.wasRemovedByUser, isFalse);

    // The top edge misses the original apex and the loop is below 8000.
    final loop = [
      for (var x = 400.0; x < 432; x += 4) Offset(x, 282),
      for (var y = 282.0; y < 330; y += 4) Offset(432, y),
      for (var x = 432.0; x > 368; x -= 4) Offset(x, 330),
      for (var y = 330.0; y > 282; y -= 4) Offset(368, y),
      for (var x = 368.0; x <= 400; x += 4) Offset(x, 282),
    ];
    await _spawn(
      tester,
      game,
      'Circle',
      Vector2(442, 306),
      2,
      size: Vector2.all(30),
    );
    final obstacle = game.children.whereType<CircleShape>().single;
    await _drag(tester, loop);
    expect(triangle.wasRemovedByUser, isFalse);
    expect(game.penalties, [2.0]);

    obstacle.removeFromParent();
    await tester.pump();
    await _drag(tester, loop);
    expect(triangle.wasRemovedByUser, isTrue);
    expect(game.penalties, [2.0]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final keepUnrelatedEffect in [false, true]) {
    testWidgets('Stage 4 M3 advances through Wait 0'
        '${keepUnrelatedEffect ? ' with an unrelated effect running' : ''}', (
      tester,
    ) async {
      _mockAudioChannels(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 852);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final game = await _startGame(tester);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'figureout.audio-preferences.v1',
        '{"all":false,"effects":false,"bgm":false}',
      );
      // Warm the sprite cache outside fake time, as the real mission loads
      // assets asynchronously. The mission removes the warm-up triangle.
      await _spawn(tester, game, 'Triangle', Vector2(400, 300), 1);

      EnemyData wait(String command) => EnemyData(
        command: 'wait',
        shape: command,
        movement: '',
        position: '',
        mission: 3,
        energy: 1,
        darkYN: false,
      );
      EnemyData triangle(String movement, {bool dark = false}) => EnemyData(
        command: 'e',
        shape: dark ? 'Triangle4 (-1)' : 'Triangle4 (1)',
        movement: movement,
        position: '(0, 0)',
        mission: 3,
        energy: dark ? -1 : 1,
        darkYN: dark,
        zOrder: dark ? ShapeZOrder.top : ShapeZOrder.normal,
        attackSeconds: dark ? null : 3,
        attackDamage: dark ? null : -10,
      );
      final mission = StageData(
        name: 'Stage 4',
        reward: '',
        timeLimit: '40',
        missions: {
          3: [
            triangle('', dark: true),
            wait('Wait 2'),
            triangle('Z(-125, 0, 1000)'),
            triangle('Z(125, 0, 1000)'),
            wait('Wait 0'),
            triangle('', dark: true),
            wait('Wait 2'),
            triangle('Z(0, 125, 1000)'),
            triangle('Z(0, -125, 1000)'),
            wait('Wait 0'),
            triangle('', dark: true),
            wait('Wait 2'),
            for (final x in [-125, 125])
              for (final y in [-125, 125]) triangle('Z($x, $y, 1000)'),
          ],
        },
        missionTimeLimits: const {3: 40},
        missionTitle: const {3: 'Dakota'},
        missionIsBoss: const {},
      );
      Iterable<TriangleShape> targets() =>
          game.children.whereType<TriangleShape>().where((s) => !s.isDark);
      TriangleShape obstacle() =>
          game.children.whereType<TriangleShape>().singleWhere((s) => s.isDark);
      Future<void> enclose(TriangleShape shape) async {
        final center = shape.absoluteCenter;
        final radius =
            shape
                .getTriangleVertices()
                .map((corner) => corner.distanceTo(center))
                .reduce(math.max) +
            14;
        await _drag(tester, [
          for (var i = 0; i <= 32; i++)
            Offset(
              center.x + radius * math.cos(i * math.pi / 16),
              center.y + radius * math.sin(i * math.pi / 16),
            ),
        ]);
        expect(shape.wasRemovedByUser, isTrue);
      }

      // Mission delays use wall time and Z waits for a Flame mount. Pump
      // frames alongside the real async mission so both can advance.
      Future<void> advanceMission(int milliseconds) async {
        final elapsed = Stopwatch()..start();
        var previous = Duration.zero;
        while (elapsed.elapsedMilliseconds < milliseconds) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 16)),
          );
          final now = elapsed.elapsed;
          await tester.pump(now - previous);
          previous = now;
        }
      }

      // A fixed delay can catch the next wave mid-move on a busy host.
      // Start each gesture only after every target reaches its Z endpoint.
      Future<void> waitForWave(int count, double dx, double dy) async {
        bool ready() {
          final shapes = targets().toList();
          if (shapes.length != count) return false;
          return shapes.every((shape) {
            final padding = shape.size.x / 2;
            final center = game.toPlayArea(Vector2.zero(), padding);
            final target = game.toPlayArea(
              Vector2(
                shape.x < center.x ? -dx : dx,
                shape.y < center.y ? -dy : dy,
              ),
              padding,
              clampInside: false,
            );
            return shape.position.distanceTo(target) < 0.01;
          });
        }

        final elapsed = Stopwatch()..start();
        while (!ready() && elapsed.elapsedMilliseconds < 5000) {
          await advanceMission(32);
        }
        expect(ready(), isTrue, reason: 'Wave of $count at ($dx, $dy)');
      }

      late Future<StageResult> result;
      await tester.runAsync(() async {
        result = game.runSingleMissions(mission, 3);
      });
      await waitForWave(2, 125, 0);
      final first = targets().toList();
      expect(first, hasLength(2));
      final firstObstacle = obstacle();
      final unrelated = MoveEffect.to(
        Vector2(-100, 0),
        EffectController(duration: 15),
      );
      if (keepUnrelatedEffect) {
        await game.add(PositionComponent(children: [unrelated]));
        await tester.pump();
      }

      for (final shape in first) {
        await enclose(shape);
      }
      await advanceMission(1250);
      expect(targets(), isEmpty);
      expect(obstacle(), isNot(same(firstObstacle)));
      await waitForWave(2, 0, 125);
      final second = targets().toList();
      expect(second, hasLength(2));
      expect(
        second.every((shape) => (shape.x - obstacle().x).abs() < 1),
        isTrue,
      );

      final secondObstacle = obstacle();
      for (final shape in second) {
        await enclose(shape);
      }
      await waitForWave(4, 125, 125);
      final third = targets().toList();
      expect(third, hasLength(4));
      expect(obstacle(), isNot(same(secondObstacle)));
      if (keepUnrelatedEffect) expect(unrelated.isMounted, isTrue);
      for (final shape in third) {
        await enclose(shape);
      }
      await advanceMission(1300);
      expect(
        await tester.runAsync(() => result.timeout(const Duration(seconds: 2))),
        StageResult.success,
      );
      expect(game.penalties, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Wait, Z, Back returns to spawn and waits before repeating', (
    tester,
  ) async {
    final game = await _startGame(tester);
    await _spawn(
      tester,
      game,
      'Circle4',
      Vector2(-100, 0),
      3,
      sheetPosition: true,
      movement: 'Wait 1\nZ(100, 0, 200)\nBack',
    );
    final circle = game.children.whereType<CircleShape>().single;
    final start = circle.position.x;
    final end = game.toPlayArea(Vector2(100, 0), circle.size.x / 2).x;
    await _advance(tester, 800);
    expect(circle.position.x, closeTo(start, 1e-6));
    await _advance(tester, 700);
    expect(circle.position.x, inExclusiveRange(start, end));
    await _advance(tester, 400);
    expect(circle.position.x, closeTo(end, 3));
    await _advance(tester, 1100);
    expect(circle.position.x, closeTo(start, 0.01));
    await _advance(tester, 550);
    expect(circle.position.x, closeTo(start, 0.01));
    await _advance(tester, 350);
    expect(circle.position.x, inExclusiveRange(start + 5, end));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a slice uses where a rising rectangle was crossed', (
    tester,
  ) async {
    final game = await _startGame(tester);
    await _spawn(
      tester,
      game,
      'Rectangle',
      Vector2(0, 0),
      1,
      movement: 'P(0, 800, 650)',
      sheetPosition: true,
    );
    final rectangle = game.children.whereType<RectangleShape>().single;
    final center = rectangle.absoluteCenter.clone();
    final halfWidth = rectangle.size.x / 2;
    final finger = await tester.startGesture(
      Offset(center.x - halfWidth - 60, center.y),
    );
    await finger.moveTo(Offset(center.x - halfWidth - 30, center.y));
    await tester.pump(const Duration(milliseconds: 10));
    await finger.moveTo(Offset(center.x, center.y));
    await tester.pump(const Duration(milliseconds: 10));
    await finger.moveTo(Offset(center.x + halfWidth + 60, center.y));
    await _advance(tester, 280);
    expect(rectangle.toRect().bottom, lessThan(center.y));
    await finger.up();
    await tester.pump();
    expect(rectangle.wasRemovedByUser, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('P holds a pentagon in place during long press recognition', (
    tester,
  ) async {
    final game = await _startGame(tester);
    await _spawn(
      tester,
      game,
      'Pentagon',
      Vector2(0, 0),
      3,
      movement: 'P(0, 800, 650)',
      sheetPosition: true,
    );
    final pentagon = game.children.whereType<PentagonShape>().single;
    final initialPosition = pentagon.position.clone();
    final finger = await tester.startGesture(
      pentagon.absoluteCenter.toOffset(),
    );
    await _advance(tester, 490);
    expect(pentagon.position.distanceTo(initialPosition), closeTo(0, 0.1));
    expect(pentagon.energy, 3);
    await _advance(tester, 30);
    expect(pentagon.energy, 2);
    await finger.up();
    await _advance(tester, 60);
    expect(pentagon.position.y, lessThan(initialPosition.y));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('P and PX enter and leave through their launch edge', (
    tester,
  ) async {
    final game = await _startGame(tester);
    final sheet = SheetService();
    final random = RandomContext();
    final launches = [
      (Vector2(-95, -490), 'P(22, 840, 28.823529411765)', 5.0, true),
      (Vector2(95, 670), 'P(-22, -840, 151.176470588235)', null, true),
      (Vector2(-100, 280), 'Wait 0.2\nPX(640, -100, 680)', null, false),
      (Vector2(game.size.x + 100, 280), 'PX(-640, -100, -680)', null, false),
    ];
    for (final (start, movement, exitPenalty, sheetPosition) in launches) {
      await _spawn(
        tester,
        game,
        'Circle',
        start.clone(),
        1,
        movement: sheet.resolveMovement(movement, random),
        offscreenExitPenalty: exitPenalty,
        sheetPosition: sheetPosition,
      );
    }

    final circles = game.children.whereType<CircleShape>().toList();
    expect(circles, hasLength(4));
    await _advance(tester, 100);
    expect(circles[2].position.x, closeTo(-100, 1e-6));
    expect(game.penalties, isEmpty);

    await _advance(tester, 750);
    for (final circle in circles) {
      expect(circle.position.x, inExclusiveRange(0, game.size.x));
      expect(circle.position.y, inExclusiveRange(0, game.size.y));
    }
    expect(game.penalties, isEmpty);

    await _advance(tester, 2400);
    expect(circles[0].position.y, greaterThan(game.size.y));
    expect(circles[1].position.y, lessThan(0));
    expect(circles[2].position.x, lessThan(0));
    expect(circles[3].position.x, greaterThan(game.size.x));
    expect(game.children.whereType<CircleShape>(), isEmpty);
    expect(game.penalties, [5.0]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('P reverses at the requested Y and preserves horizontal speed', (
    tester,
  ) async {
    final game = await _startGame(tester);
    await _spawn(
      tester,
      game,
      'Circle',
      Vector2(-80, -300),
      1,
      movement: 'P(22, 400, 100)',
      sheetPosition: true,
    );
    final circle = game.children.whereType<CircleShape>().single;
    final start = circle.position.clone();
    final padding = circle.size.x / 2;
    Vector2 world(double x, double y) =>
        game.toPlayArea(Vector2(x, -y), padding, clampInside: false);
    final speedX = world(-58, -300).x - start.x;
    final targetY = world(-80, 100).y;

    await _advance(tester, 1000);
    final ascending = circle.position.clone();
    expect(ascending.y, greaterThan(targetY));
    expect(ascending.x - start.x, closeTo(speedX, 1));

    await _advance(tester, 1000);
    expect(circle.position.y, closeTo(targetY, 0.1));
    expect(circle.position.x - ascending.x, closeTo(speedX, 0.1));

    await _advance(tester, 1000);
    expect(circle.position.y, closeTo(ascending.y, 2));
    expect(circle.position.x - ascending.x, closeTo(speedX * 2, 0.1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('C and CC orbit in opposite directions', (tester) async {
    final game = await _startGame(tester);
    await _spawn(
      tester,
      game,
      'Circle',
      Vector2(330, 280),
      3,
      movement: 'C(40, 90)',
    );
    await _spawn(
      tester,
      game,
      'Circle',
      Vector2(470, 280),
      3,
      movement: 'CC(40, 90)',
    );
    await _advance(tester, 300);
    final circles = game.children.whereType<CircleShape>().toList();
    expect(circles.first.position.y, greaterThan(280));
    expect(circles.last.position.y, lessThan(280));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('D fades in place while DR fades and respawns elsewhere', (
    tester,
  ) async {
    final game = await _startGame(tester);
    final fixed = Vector2(330, 280);
    final random = Vector2(470, 280);
    await _spawn(
      tester,
      game,
      'Circle',
      fixed.clone(),
      3,
      movement: 'D(0.5, 0.5)',
    );
    await _spawn(
      tester,
      game,
      'Circle',
      random.clone(),
      3,
      movement: 'DR(0.5, 0.5)',
    );
    final circles = game.children.whereType<CircleShape>().toList();
    await _advance(tester, 200);
    expect(circles.map((c) => c.blinkAlpha), everyElement(greaterThan(0)));
    await _advance(tester, 470);
    expect(circles.map((c) => c.blinkAlpha), everyElement(0));
    await _advance(tester, 550);
    expect(circles.map((c) => c.blinkAlpha), everyElement(greaterThan(0)));
    expect(circles.first.position.distanceTo(fixed), closeTo(0, 1e-6));
    expect(circles.last.position.distanceTo(random), greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
