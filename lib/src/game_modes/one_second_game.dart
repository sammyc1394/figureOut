import 'package:figureout/src/services/logger_service.dart';
import 'package:figureout/src/behaviors/b_command.dart'
    show BounceMoveComponent;
import 'package:figureout/src/behaviors/parabola_command.dart'
    show ParabolaMotion;
import 'package:flame/components.dart';

import 'dart:async';
import 'dart:collection' show IterableExtensions;
import 'package:flame/collisions.dart';
import 'package:flame/effects.dart';
import 'package:flame/events.dart';
import 'package:flame/game.dart';
import 'package:figureout/src/temp/refresh_button.dart';
import 'package:flutter/gestures.dart' as gestures;
import 'package:flutter/material.dart';
import 'dart:math' as math;

import 'package:figureout/main.dart';

import 'package:figureout/src/components/circle_shape.dart';
import 'package:figureout/src/components/attack_timer_gate.dart';
import 'package:figureout/src/components/user_removable.dart';
import 'package:figureout/src/components/hexagon_shape.dart';
import 'package:figureout/src/components/pentagon_shape.dart';
import 'package:figureout/src/components/rectangle_shape.dart';
import 'package:figureout/src/components/triangle_shape.dart';
import 'package:figureout/src/components/game_timer_component.dart';
import 'package:figureout/src/effect/attack_explosion_effect.dart';
import 'package:figureout/src/effect/encircle_slice_effect.dart';
import 'package:figureout/src/effect/circle_disappear_effect.dart';
import 'package:figureout/src/effect/falling_clipped_piece.dart';
import 'package:figureout/src/effect/hexagon_burst_effect.dart';
import 'package:figureout/src/effect/pentagon_burst_effect.dart';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';
import 'package:figureout/src/functions/gesture_geometry.dart'
    as gesture_geometry;
import 'package:figureout/src/functions/play_coordinates.dart'
    as play_coordinates;

import 'package:figureout/src/services/sheet_service.dart';
import 'package:figureout/src/services/sheet_store.dart';
import 'package:figureout/src/behaviors/orbiting_component.dart';
import 'package:figureout/src/behaviors/blinking_behavior.dart';
import 'package:figureout/src/components/pause_button.dart';
import 'package:go_router/go_router.dart';
import '../behaviors/movement_command_parser.dart';
import '../behaviors/shape_behavior.dart';
import '../components/prepared_enemy.dart';
import '../effect/penalty_effect.dart';
import 'package:figureout/src/components/orderable_shape.dart';
import 'package:figureout/src/components/resizable_shape.dart';
import 'package:figureout/src/services/analytics_service.dart';
import 'package:figureout/src/components/blink_alpha_target.dart';
import '../services/audio_manager.dart';
import 'package:figureout/src/routes/route_args.dart';
import 'package:figureout/src/services/stage_lock_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'mission_rewind.dart';
part 'enemy_spawner.dart';
part 'game_overlays.dart';
part 'game_pause.dart';
part 'gesture_controller.dart';
part 'hexagon_gesture.dart';
part 'mission_controller.dart';
part 'mission_result.dart';
part 'mission_timer.dart';

class _GameTapDispatcher extends MultiTapDispatcher {
  @override
  ComponentKey get key => const MultiTapDispatcherKey();

  @override
  double get longTapDelay => 0.5;

  @override
  void onTapDown(TapDownEvent event) {
    event.continuePropagation = true;
    super.onTapDown(event);
    if (event.continuePropagation) {
      (game as OneSecondGame)._handleBackgroundTap(event);
    }
  }
}

class OneSecondGame extends FlameGame with DragCallbacks, CollisionCallbacks {
  final BuildContext navigatorContext;
  final List<StageData> stages;
  final int stageIndex;
  final int missionIndex;

  OneSecondGame({
    required this.navigatorContext,
    required this.stages,
    required this.stageIndex,
    required this.missionIndex,
  });

  //Mission execution lock
  bool _isMissionRunning = false;

  HexagonShape? _pinchedHexagon;
  final _hexagonTouches = <int, Vector2>{};
  int? _hexagonMousePointer;
  double _pinchStartDistance = 0;
  double _pinchStartScale = 1;

  void onHexagonPointerDown(gestures.PointerDownEvent event) =>
      _onHexagonPointerDown(event);

  void onHexagonPointerMove(gestures.PointerMoveEvent event) =>
      _onHexagonPointerMove(event);

  void onHexagonPointerEnd(gestures.PointerEvent event) =>
      _onHexagonPointerEnd(event);

  // temporary function
  late RefreshButton refreshButton;
  // bool debugYN = true;

  //pause
  late PauseButton pauseButton;

  // aftermath overlay state
  StageResult? _currentAftermathResult;
  int _currentAftermathStars = 0;
  int _currentAftermathStgIndex = 0;
  int _currentAftermathMsnIndex = 0;

  // how-to-play intro (stage 1 mission 1)
  Completer<void>? _howToPlayCompleter;
  // black-shapes intro (stage 1 mission 2), shown once ever
  Completer<void>? _darkIntroCompleter;

  String? _startIntroSeenKey;
  // ordered-shapes intro (stage 1 mission 2, when ordered shapes first appear)
  Completer<void>? _orderIntroCompleter;

  StageResult? get currentAftermathResult => _currentAftermathResult;
  bool get canContinueAfterFailure =>
      !_restoringRewind &&
      overlays.isActive('aftermath') &&
      _currentAftermathResult == StageResult.fail;
  bool get hasEarnedContinueReward => _continueRewardEarned;
  int get currentAftermathStars => _currentAftermathStars;
  int get currentAftermathStgIndex => _currentAftermathStgIndex;
  int get currentAftermathMsnIndex => _currentAftermathMsnIndex;
  bool get currentAftermathIsBoss =>
      _allStages[_currentAftermathStgIndex]
          .missionIsBoss[_currentAftermathMsnIndex] ==
      true;

  late int _selectedStageIndex;
  late int _selectedMissionIndex;

  int _runToken = 0;

  List<StageData> _allStages = [];

  // temp data

  // for Refresh
  Completer<void>? _refreshCompleter;

  //timer data
  double remainingTime = 0;
  late GameTimerComponent timerBar;
  late double _accumulator = 0;
  double _lastShownTime = -1;
  bool _timerEndedNotified = false;

  bool _timerPaused = false;
  bool _isPausedGlobally = false;
  bool get isPausedGlobally => _isPausedGlobally;

  bool _isTimeOver = false;

  // effect
  late ForbiddenShapeEffect forbiddenShapeEffect;

  // For Continue feature
  double initialMaxTime = 0.0;
  double currentMissionTime = 0.0;
  double elapsedGameTime = 0.0;
  _MissionRewind? _missionRewind;
  bool _restoringRewind = false;
  bool _continueRewardEarned = false;
  bool _isContinuing = false;

  final Map<PositionComponent, BlinkingBehaviorComponent> blinkingMap = {};

  final ValueNotifier<Map<String, int>> shapeCountNotifier = ValueNotifier({});

  // screen data
  late PositionComponent screenArea;
  late PositionComponent playArea;

  late double playAreaScaleX;
  late double playAreaScaleY;
  double _lastValidRangeX = 1;

  // order (circle / other shapes)
  List<OrderableShape> _orderedShapes = [];
  int _currentOrderIndex = 0;
  bool _hasOrder = false;

  // gestures
  final List<Vector2> _userPath = [];
  final _parabolaPositionsByShape = <PositionComponent, List<Vector2>>{};
  Path? _gestureDashes;
  final Paint _gesturePathPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 4
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = const Color(0xFF757575);

  int _globalSpawnCounter = 100;

  void _updateShapeCount() {
    final Map<String, int> counts = {};

    void countShape(PositionComponent shape) {
      if (shape is CircleShape && !shape.isDark) {
        counts['Circle'] = (counts['Circle'] ?? 0) + 1;
      } else if (shape is PentagonShape && !shape.isDark) {
        counts['Pentagon'] = (counts['Pentagon'] ?? 0) + 1;
      } else if (shape is HexagonShape && !shape.isDark) {
        counts['Hexagon'] = (counts['Hexagon'] ?? 0) + 1;
      } else if (shape is RectangleShape && !shape.isDark) {
        counts['Rectangle'] = (counts['Rectangle'] ?? 0) + 1;
      } else if (shape is TriangleShape && !shape.isDark) {
        counts['Triangle'] = (counts['Triangle'] ?? 0) + 1;
      }
    }

    // 현재 화면에 있는 도형 카운트
    for (final child in children) {
      if (child is PositionComponent) countShape(child);
    }

    // 블링킹으로 일시적으로 사라진 도형도 카운트 (사용자가 제거한 게 아니므로)
    for (final entry in blinkingMap.entries) {
      final shape = entry.key;
      final blink = entry.value;
      if (!shape.isMounted && blink.willReappear) {
        countShape(shape);
      }
    }

    final snapshot = Map<String, int>.unmodifiable(counts);
    // 컴포넌트 제거/추가는 Flame의 update() 도중(위젯 build phase 중)에도 발생할 수 있어,
    // 그 자리에서 바로 notifier.value를 갱신하면 "setState() called during build" 예외가 난다.
    // 프레임이 끝난 뒤로 미뤄서 안전하게 갱신한다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      shapeCountNotifier.value = snapshot;
    });
  }

  @override
  void onChildrenChanged(Component child, ChildrenChangeType type) {
    super.onChildrenChanged(child, type);
    // 새 컴포넌트가 추가될 때마다 현재 디버그 상태를 그대로 적용
    if (type == ChildrenChangeType.added) {
      _applyDebugToTree(child, debugMode);
    }
    if (child is CircleShape ||
        child is PentagonShape ||
        child is HexagonShape ||
        child is RectangleShape ||
        child is TriangleShape) {
      _updateShapeCount();
    }
  }

  //toggle debug
  int _debugTapCount = 0;
  double _lastTapTime = 0;

  Vector2? _dragLastPos; // 마지막 드래그 좌표
  Vector2? _dragStartPos; // 드래그 시작 좌표
  int _dragStartTimeMs = 0;

  StageResult? _pendingResult;
  bool _missionResolved = false;

  void _applyDebugToTree(Component root, bool value) {
    root.debugMode = value;
    for (final child in root.children) {
      _applyDebugToTree(child, value);
    }
  }

  @override
  Future<void> onLoad() async {
    await super.onLoad();
    if (!navigatorContext.mounted) return;

    // Preserve Flame's per-pointer cancellation with the game's hold threshold.
    add(_GameTapDispatcher());

    screenArea = RectangleComponent(
      position: Vector2(size.x / 2, size.y / 2),
      size: size,
      anchor: Anchor.center,
      paint: Paint()..color = Colors.transparent,
      priority: 0,
    );
    add(screenArea);

    final availWidth = size.x - (uiSidePadding * 2);
    final availHeight = size.y - (uiTopPadding);

    double playWidth, playHeight;

    if (size.x > rangeX) {
      double actualRatio = availWidth / availHeight;
      debugPrint("actual ratio = $actualRatio, aspectRatio = $aspectRatio");
      if (availWidth / availHeight > aspectRatio) {
        playHeight = availHeight;
        playWidth = playHeight * aspectRatio;
      } else {
        playWidth = availWidth;
        playHeight = playWidth / aspectRatio;
      }
    } else {
      if (availWidth / availHeight > aspectRatio) {
        playHeight = availHeight;
        playWidth = playHeight * aspectRatio;
      } else {
        playWidth = availWidth;
        playHeight = playWidth / aspectRatio;
      }
    }

    playWidth = math.min(playWidth, targetPlayWidth);
    playHeight = math.min(playHeight, targetPlayHeight);

    double playCenterX = size.x / 2;
    double playCenterY = uiTopPadding + (playHeight / 2);

    // debugPrint('play area = ($playWidth, $playHeight)');
    playArea = RectangleComponent(
      position: Vector2(playCenterX, playCenterY),
      size: Vector2(playWidth, playHeight),
      anchor: Anchor.center,
      paint: Paint()..color = Colors.transparent,
      priority: 0,
    );
    add(playArea);

    // 로그 s
    double playX = playArea.width;
    double playY = playArea.height;

    debugPrint("playArea size = ($playX, $playY)");
    // 로그 e

    playAreaScaleX = playWidth / targetPlayWidth;
    playAreaScaleY = playHeight / targetPlayHeight;

    // Add refresh button to top-right corner
    refreshButton = RefreshButton(
      position: Vector2(size.x - 60, 40),
      onPressed: onRefresh,
    )..priority = 3000;
    add(refreshButton);

    pauseButton = PauseButton(
      position: Vector2(size.x * 0.11, 40),
      onPressed: pauseGame,
    )..priority = 3000;
    add(pauseButton);

    final timerBarHeight = size.x * 0.022;
    timerBar = GameTimerComponent(
      totalTime: 60, // 기본값, 나중에 startMissionTimer에서 정확히 설정됨
      position: Vector2(20, 90 - timerBarHeight / 2),
      sizePx: Vector2(size.x - 40, timerBarHeight),
      isDarkMode: ThemeModeScope.of(navigatorContext),
    )..priority = 3000;
    add(timerBar);

    forbiddenShapeEffect = ForbiddenShapeEffect()..size = size;

    add(forbiddenShapeEffect);

    try {
      _allStages = stages;

      IndexError.check(stageIndex, _allStages.length, indexable: _allStages);

      _selectedStageIndex = stageIndex;
      _selectedMissionIndex = missionIndex + 1;

      if (_allStages.isNotEmpty) {
        debugPrint('Fetched stages: ${_allStages.toString()}');

        _runToken++;
        runStageWithAftermath(_selectedStageIndex, _selectedMissionIndex);
      }
    } catch (e) {
      debugPrint('Sheet fetch error: $e');
    }

    debugMode = false;

    Future.delayed(Duration.zero, () {
      debugMode = false;
      _applyDebugToTree(this, false);
    });
  }

  void _handleBackgroundTap(TapDownEvent event) {
    final tapPos = event.canvasPosition;
    final now = DateTime.now().millisecondsSinceEpoch.toDouble();

    // 오른쪽 위 구석 감지 (화면 폭/높이의 일부 영역)
    if (tapPos.x > size.x * 0.8 && tapPos.y < size.y * 0.2) {
      if (now - _lastTapTime < 1500) {
        debugPrint('tapped');
        _debugTapCount++;
      } else {
        _debugTapCount = 1;
      }
      _lastTapTime = now;

      if (_debugTapCount >= 5) {
        toggleDebug();
        _debugTapCount = 0;
      }
    }

    // 사각형 슬라이스 시작 위치 추가
    // userPath.clear();
    // userPath.add(event.canvasPosition);
    // debugPrint("=== userPath start point added : ${userPath.first} ==========");
  }

  //시간 패널티
  void applyTimePenalty(double seconds) => _applyTimePenalty(seconds);

  void resetGameState() {
    _isTimeOver = false;
    _timerEndedNotified = false;
    _timerPaused = false;
    elapsedGameTime = 0.0;
  }

  // Endless mode overrides this hook to award bonus time.
  void addTimeReward(double seconds) {}

  void _onTimeOver() {
    // if (_missionResolved) return;

    // if (_isPausedGlobally) return;
    if (_isTimeOver) return;
    // if (_timerPaused) return;
    // _missionResolved = true;
    _isTimeOver = true;
    _timerPaused = true; // 타이머 틱 중단
    _missionRewind?.finishWait();

    _stopEnemyBehaviors(); // Blink 등 중단

    for (final b in blinkingMap.values) {
      b.isPaused = true;
    }

    if (_isPausedGlobally) {
      _pendingResult = StageResult.fail;
      return;
    }

    showTimeOverResult();
  }

  @protected
  void showTimeOverResult() {
    _removeAftermathOverlay();

    Future.microtask(() async {
      // if (_isPausedGlobally){
      //   _pendingResult=StageResult.fail;
      //   return;
      // }
      final starRating = _calculateStarRating(StageResult.fail);
      showAftermathScreen(
        StageResult.fail,
        starRating,
        _selectedStageIndex,
        _selectedMissionIndex,
      );
    });
  }

  Future<void> runStageWithAftermath(int stageIndex, int missionIndex) =>
      _runStageWithAftermath(stageIndex, missionIndex);

  Future<StageResult> runSingleMissions(StageData stage, int missionIndex) =>
      _runSingleMissions(stage, missionIndex);

  Future<StageResult> finishCurrentWave(
    Set<Component> currentWave,
    Set<Component> spawnedThisMission, {
    required int runId,
    bool waitForVisualEffects = true,
  }) => _finishCurrentWave(
    currentWave,
    spawnedThisMission,
    runId: runId,
    waitForVisualEffects: waitForVisualEffects,
  );

  PreparedEnemy? buildPreparedEnemy({
    required EnemyData enemy,
    required Vector2 Function(Vector2) flipY,
    required Vector2 Function(Vector2, double, {bool clampInside}) toPlayArea,
    required ShapeBehavior? Function(
      String movement,
      Vector2 actPosition, {
      double? offscreenExitPenalty,
    })
    checkBehavior,
  }) => _buildPreparedEnemy(
    enemy: enemy,
    flipY: flipY,
    toPlayArea: toPlayArea,
    checkBehavior: checkBehavior,
  );

  Future<void> spawnPreparedEnemy(
    PreparedEnemy enemy,
    Set<Component> spawnedThisMission,
    Set<Component> currentWave, {
    required int runId,
    int? rewindRow,
  }) => _spawnPreparedEnemy(
    enemy,
    spawnedThisMission,
    currentWave,
    runId: runId,
    rewindRow: rewindRow,
  );

  late final _movementParser = MovementCommandParser(
    flipY: flipY,
    toPlayArea: toPlayArea,
    worldToVirtualPlay: worldToVirtualPlay,
    gameSize: () => size,
    playAreaRect: () => playArea.toRect(),
    timerRectWorld: () => timerBar.toRect(),
    blinkingMap: blinkingMap,
    onDisappear: _disappearShape,
    onParabolaMiss: (shape, offscreenExitPenalty) {
      if (offscreenExitPenalty != null && !_isDarkShape(shape)) {
        applyTimePenalty(offscreenExitPenalty);
      }
    },
  );

  ShapeBehavior? checkBehavior(
    String raw,
    Vector2 actPosition, {
    double? offscreenExitPenalty,
  }) {
    return _movementParser.parse(
      raw,
      actPosition,
      offscreenExitPenalty: offscreenExitPenalty,
    );
  }

  // 그냥 도형 다 죽였는지 여부
  Future<StageResult> waitUntilMissionCleared(
    Set<Component> targets, {
    required int runId,
    bool waitForVisualEffects = true,
  }) => _waitUntilMissionCleared(
    targets,
    runId: runId,
    waitForVisualEffects: waitForVisualEffects,
  );

  VoidCallback? _findForbiddenTouchAbove(PentagonShape held, Vector2 point) {
    if (_isPausedGlobally || _isTimeOver || _missionResolved) return null;

    // Match the tap order. Only a visible shape above the held pentagon can
    // intercept the touch, and a normal shape can cover a forbidden one.
    for (final component in children.reversed()) {
      if (identical(component, held)) break;
      if (component is! PositionComponent ||
          component.isRemoving ||
          (component is BlinkAlphaTarget && component.blinkAlpha <= 0)) {
        continue;
      }
      if (component case UserRemovable(wasRemovedByUser: true)) continue;

      final VoidCallback? onHit = switch (component) {
        CircleShape s => s.onForbiddenTouch,
        RectangleShape s => s.onForbiddenTouch,
        TriangleShape s => s.onForbiddenTouch,
        PentagonShape s => s.onForbiddenTouch,
        HexagonShape s => s.onForbiddenTouch,
        _ => null,
      };
      if (onHit == null || !component.containsPoint(point)) continue;
      return _isDarkShape(component) ? onHit : null;
    }

    return null;
  }

  bool _onOrderInteracted(OrderableShape c) {
    // order 없는 도형은 항상 패스

    debugPrint(
      '[GAME] shape order YN(c.order == null) check = ${c.order == null}',
    );
    if (c.order == null) return true;

    // 1) order 퍼즐인지 아닌지 판단
    debugPrint('[GAME] order shape YN(_hasOrder) = $_hasOrder');
    debugPrint(
      '[GAME] _currentOrderIndex = $_currentOrderIndex, _orderedShapes.length = ${_orderedShapes.length}',
    );

    // 만약 모든 순서 도형을 제거한 상태라면 남은 도형 자유 터치 가능
    if (_currentOrderIndex >= _orderedShapes.length) {
      return true;
    }

    debugPrint('[GAME] order shape YN (order from shape)= ${c.order == null}');

    // 순서 도형이 남아있는데, 순서 없는 다른 도형을 눌렀다면 터치 금지 (패널티 처리 유도)
    if (c.order == null) return false;

    // 2) order 퍼즐이고 순서가 맞는지 판단
    final expected = _orderedShapes[_currentOrderIndex];

    debugPrint(
      '[GAME] shape input checking for validity. validity = ${identical(c, expected)}',
    );
    return identical(c.order, expected.order);
  }

  void _onOrderedShapeRemoved() {
    _currentOrderIndex++;
    debugPrint('[ORDER] next index = $_currentOrderIndex');
  }

  void _initOrder() {
    debugPrint("[ORDER] order reset");
    _orderedShapes =
        children
            .whereType<OrderableShape>()
            // RectangleShape는 슬라이스 전용 순서(_orderedRects)로 관리, 여기설 제외
            .where((c) => c.order != null && c is! RectangleShape)
            .toList()
          ..sort((a, b) => a.order!.compareTo(b.order!));

    _currentOrderIndex = 0;
    _hasOrder = _orderedShapes.isNotEmpty;
  }

  // 화면에 살아있는 사각형 중 가장 낮은 order 반환
  RectangleShape? _getExpectedRect() {
    RectangleShape? expected;
    for (final rect in children.whereType<RectangleShape>()) {
      if (rect.order != null && rect.count > 0 && rect.parent != null) {
        if (expected == null || rect.order! < expected.order!) {
          expected = rect;
        }
      }
    }
    return expected;
  }

  // Convert from your coordinate system to play area coordinates
  Vector2 toPlayArea(
    Vector2 yourCoordinates,
    double actShapePadding, {
    bool clampInside = true,
  }) {
    if (rangeX > 0 && rangeY > 0) {
      _lastValidRangeX = rangeX;
    }

    final safeRangeX = _lastValidRangeX;

    debugPrint(
      "[COORDINATE] my coordinate = (${yourCoordinates.x}, ${yourCoordinates.y}), shape size = $actShapePadding",
    );

    final playPoint = play_coordinates.editorToPlayArea(
      yourCoordinates,
      playCenter: playArea.position,
      playSize: playArea.size,
      safeRangeX: safeRangeX,
      playAreaScaleY: playAreaScaleY,
      actShapePadding: actShapePadding,
      clampInside: clampInside,
    );

    final virtual = worldToVirtualPlay(playPoint);
    debugPrint(
      "Max (x,y) = (${virtual.x.toStringAsFixed(1)}, ${virtual.y.toStringAsFixed(1)})",
    );

    return playPoint;
  }

  Vector2 worldToPlayLocal(Vector2 worldPos) {
    return play_coordinates.worldToPlayLocal(
      worldPos,
      playCenter: playArea.position,
      playSize: playArea.size,
    );
  }

  Vector2 worldToVirtualPlay(Vector2 worldPos) {
    final local = worldToPlayLocal(worldPos);
    return play_coordinates.playLocalToVirtual(local, playArea.size);
  }

  void toggleDebug() {
    debugMode = !debugMode; // Toggle debugMode
    _applyDebugToTree(this, debugMode);
    if (debugMode) {
      debugPrint('Debug mode is now ON');
    } else {
      debugPrint('Debug mode is now OFF');
    }
  }

  Future<void> onRefresh() => _onRefresh();

  void startMissionTimer(double seconds) => _startMissionTimer(seconds);

  void updateTimerUI() {
    timerBar.updateTime(currentMissionTime, record: elapsedGameTime);
    remainingTime = currentMissionTime; // Sync with legacy if needed
  }

  // Forbidden touch feedback: red flash + buzzer + brief screen shake.
  static const double _shakeDuration = 0.35;
  static const double _shakeAmplitude = 10.0;
  double _shakeLeft = 0;

  void _forbiddenHit() {
    forbiddenShapeEffect.flash();
    AudioManager.instance.playForbiddenTouch();
    _shakeLeft = _shakeDuration;
  }

  void _hitForbiddenShape() {
    if (paused ||
        _isPausedGlobally ||
        _isTimeOver ||
        _missionResolved ||
        _restoringRewind) {
      return;
    }
    currentMissionTime = 0;
    _timerEndedNotified = true;
    updateTimerUI();
    _forbiddenHit();
    _onTimeOver();
    _pauseAllGameplayComponents();
  }

  @override
  void updateTree(double dt) {
    final history =
        !_timerPaused && !_isPausedGlobally && !_isTimeOver && !_missionResolved
        ? _missionRewind
        : null;
    if (history != null) {
      final tick = history.deltas.length;
      for (final entry in history.actors.entries) {
        final shape = entry.key;
        entry.value.recordHold(
          tick,
          shape is PentagonShape && shape.isPressedForMovement,
        );
      }
      history.deltas.add(dt);
      history.elapsed += dt;
    }
    super.updateTree(dt);
    if (history != null && identical(_missionRewind, history) && !_isTimeOver) {
      history.record(children, _rewindBlinkFor);
      final deadline = history.waitUntil;
      if (deadline != null && history.elapsed >= deadline) history.finishWait();
    }
  }

  @override
  void update(double dt) {
    super.update(dt);
    final hexagon = _pinchedHexagon;
    if (hexagon != null && (!hexagon.canPinch || _hexagonInputBlocked)) {
      _resetHexagonPinch();
    }
    if (_shakeLeft > 0) _shakeLeft = math.max(0, _shakeLeft - dt);

    _advanceTimer(dt);
  }

  Future<void> showAftermathScreen(
    StageResult result,
    int starCount,
    int stgIndex,
    int msnIndex,
  ) => _showAftermathScreen(result, starCount, stgIndex, msnIndex);

  @override
  void onRemove() {
    _runToken++;
    _missionRewind?.finishWait();
    _missionRewind = null;
    _restoringRewind = false;
    _continueRewardEarned = false;
    _isMissionRunning = false;
    super.onRemove();
  }

  // ===========================================================================================================

  Vector2 flipY(Vector2 point) {
    return Vector2(point.x, -point.y);
  }

  @override
  void onDragStart(DragStartEvent event) {
    super.onDragStart(event);
    _beginDrag(event);
  }

  @override
  void onDragEnd(DragEndEvent event) {
    super.onDragEnd(event);
    _finishDrag();
  }

  @override
  void onDragUpdate(DragUpdateEvent event) {
    super.onDragUpdate(event);

    final p = event.canvasEndPosition;
    _dragLastPos = p;
    _appendDragPoint(p);
    _gestureDashes = null;
  }

  void pauseGame() => _pauseGame();

  void resumeGame() => _resumeGame();

  void handleOrderIntroContinue() => _handleOrderIntroContinue();

  void handleDarkIntroContinue() => _handleDarkIntroContinue();

  void handleHowToPlayContinue(bool dontShowAgain) =>
      _handleHowToPlayContinue(dontShowAgain);

  void handleAftermathContinue() {
    if (!canContinueAfterFailure) return;
    _continueRewardEarned = true;
    unawaited(_resumeFromFailure());
  }

  Future<void> handleAftermathRetry() async {
    await AnalyticsService.instance.logEvent('Aftermath_Restart_Clicked');
    _removeAftermathOverlay();
    runStageWithAftermath(_selectedStageIndex, _selectedMissionIndex);
  }

  Future<void> handleAftermathPlay() => _handleAftermathPlay();

  void handleAftermathMenu() {
    _removeAftermathOverlay();
    rootNavigatorKey.currentContext!.pop();
  }

  void handlePauseResume() => resumeGame();

  Future<void> handlePauseRetry() => _handlePauseRetry();

  void handlePauseMenu() {
    _removeAftermathOverlay();
    rootNavigatorKey.currentContext!.pop();
  }

  @override
  void render(Canvas canvas) {
    canvas.save();
    if (_shakeLeft > 0) {
      final fade = _shakeLeft / _shakeDuration;
      final phase = (_shakeDuration - _shakeLeft) * 90;
      canvas.translate(
        math.sin(phase) * _shakeAmplitude * fade,
        math.cos(phase * 0.8) * _shakeAmplitude * 0.6 * fade,
      );
    }
    super.render(canvas);
    canvas.restore();

    if (_userPath.length > 1) {
      final dashes = _gestureDashes ??= _buildGestureDashes();
      canvas.drawPath(dashes, _gesturePathPaint);
    }
  }
}
