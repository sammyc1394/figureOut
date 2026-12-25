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
  // ← 이것 추가 {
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

  bool get _hexagonInputBlocked =>
      paused ||
      _isPausedGlobally ||
      _isTimeOver ||
      _missionResolved ||
      overlays.isActive('howto') ||
      overlays.isActive('endless_aftermath');

  void onHexagonPointerDown(gestures.PointerDownEvent event) {
    final isMouse =
        event.kind == gestures.PointerDeviceKind.mouse &&
        event.buttons == gestures.kPrimaryMouseButton;
    if (_hexagonInputBlocked ||
        (event.kind != gestures.PointerDeviceKind.touch && !isMouse) ||
        _hexagonMousePointer != null ||
        (isMouse && _hexagonTouches.isNotEmpty) ||
        _hexagonTouches.length >= 2) {
      return;
    }

    final point = _hexagonPointerPosition(event);
    for (final component in children.reversed()) {
      if (component is! PositionComponent ||
          component is! TapCallbacks ||
          component.isRemoving) {
        continue;
      }
      if (component is BlinkAlphaTarget && component.blinkAlpha <= 0) continue;
      if (component case UserRemovable(wasRemovedByUser: true)) continue;
      if (!component.containsPoint(point)) continue;
      if (component is! HexagonShape || !component.canPinch) return;
      if (_pinchedHexagon != null && _pinchedHexagon != component) return;

      _pinchedHexagon = component;
      _hexagonTouches[event.pointer] = point;
      if (isMouse) {
        _hexagonMousePointer = event.pointer;
        component.beginPinch();
      } else if (_hexagonTouches.length == 2) {
        component.beginPinch();
        _pinchStartScale = component.dragScale;
        _pinchStartDistance = _hexagonTouchDistance;
      }
      return;
    }
  }

  double get _hexagonTouchDistance =>
      _hexagonTouches.values.first.distanceTo(_hexagonTouches.values.last);

  Vector2 _hexagonPointerPosition(gestures.PointerEvent event) =>
      convertGlobalToLocalCoordinate(
        Vector2(event.position.dx, event.position.dy),
      );

  void onHexagonPointerMove(gestures.PointerMoveEvent event) {
    final hexagon = _pinchedHexagon;
    if (hexagon == null || !_hexagonTouches.containsKey(event.pointer)) return;
    if (!hexagon.canPinch || _hexagonInputBlocked) {
      _resetHexagonPinch();
      return;
    }

    if (event.pointer == _hexagonMousePointer) {
      hexagon.updatePinchScale(hexagon.dragScale + 0.01);
      return;
    }

    _hexagonTouches[event.pointer] = _hexagonPointerPosition(event);
    if (_hexagonTouches.length != 2) return;

    // Keep very closely placed fingers from making the scale jump.
    final referenceDistance = math.max(
      _pinchStartDistance,
      hexagon.size.x * 0.25,
    );
    final spread = _hexagonTouchDistance - _pinchStartDistance;
    hexagon.updatePinchScale(
      math.max(1.0, _pinchStartScale + spread / referenceDistance),
    );
  }

  void onHexagonPointerEnd(gestures.PointerEvent event) {
    if (_hexagonTouches.remove(event.pointer) == null) return;
    if (_hexagonMousePointer == event.pointer) _hexagonMousePointer = null;
    _pinchedHexagon?.endPinch();
    if (_hexagonTouches.isEmpty) _pinchedHexagon = null;
  }

  void _resetHexagonPinch() {
    _pinchedHexagon?.endPinch();
    _pinchedHexagon = null;
    _hexagonMousePointer = null;
    _hexagonTouches.clear();
  }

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
  static const _darkIntroSeenKey = 'dark_intro_seen';
  // timer intro (stage 1 mission 6) shares the start-intro completer
  static const _timerIntroSeenKey = 'timer_intro_seen';
  String? _startIntroSeenKey;
  // ordered-shapes intro (stage 1 mission 2, when ordered shapes first appear)
  Completer<void>? _orderIntroCompleter;
  static const _orderIntroSeenKey = 'order_intro_seen';
  // "다시 보지 않기": 앱 실행(세션) 동안만 유지되는 플래그. 앱 재시작 시 초기화되어 다시 표시된다.
  static bool _tutorialHiddenThisSession = false;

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

  final SheetService sheetService = SheetService();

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

  static const int _tapWindowMs = 180; // 이 시간 이하면 탭으로 간주
  static const double _tapMoveMax = 18.0; // 이 거리 이하면 탭으로 간주
  static const double _cornerRatio = 0.18; // 화면의 18% 정사각형 영역을 코너로 간주
  static const int _debugWindowMs = 1500; // 디버그 5연타 유효 시간
  static const int _debugNeedTaps = 5;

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
      // _allStages = await sheetService.fetchData();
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
  void applyTimePenalty(double seconds) {
    LoggerService.instance.appLog(
      'one_second_game',
      "[Time penalty check] seconds : $seconds",
    );
    if (_isTimeOver || _missionResolved || _restoringRewind) return;

    // Sync both legacy and new timer variables
    currentMissionTime = math.max(0, currentMissionTime - seconds);
    remainingTime = currentMissionTime;
    LoggerService.instance.appLog(
      'one_second_game',
      "[Time penalty check] currentMissionTime calculated: $currentMissionTime",
    );

    updateTimerUI();
    timerBar.flashPenalty();
    timerBar.showDamageNumber(seconds); // 데미지 숫자 타이머 바 위에 표시

    if (currentMissionTime <= 0 && !_timerEndedNotified) {
      _timerEndedNotified = true;
      // _isTimeOver = true;
      timerBar.updateTime(0);
      _onTimeOver();
    }
  }

  void resetGameState() {
    _isTimeOver = false;
    _timerEndedNotified = false;
    _timerPaused = false;
    elapsedGameTime = 0.0;
  }

  // Endless mode overrides this hook to award bonus time.
  void addTimeReward(double seconds) {}

  //스폰 중단
  void _stopEnemyBehaviors() {
    for (final b in children.whereType<BlinkingBehaviorComponent>()) {
      b.removeFromParent();
    }
    blinkingMap.clear();
  }

  void _clearAllShapes() {
    children.whereType<CircleShape>().toList().forEach(
      (e) => e.removeFromParent(),
    );
    children.whereType<HexagonShape>().toList().forEach(
      (e) => e.removeFromParent(),
    );
    children.whereType<PentagonShape>().toList().forEach(
      (e) => e.removeFromParent(),
    );
    children.whereType<RectangleShape>().toList().forEach(
      (e) => e.removeFromParent(),
    );
    children.whereType<TriangleShape>().toList().forEach(
      (e) => e.removeFromParent(),
    );
  }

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

  void _hardResetMissionState() {
    _missionResolved = false;
    _timerPaused = false;
    _isTimeOver = false;
    _timerEndedNotified = false;
    _globalSpawnCounter = 100;
    _resetPathState();
    _orderedShapes.clear();
    _currentOrderIndex = 0;
    _hasOrder = false;

    for (final b in blinkingMap.values) {
      b.removeFromParent();
    }
    blinkingMap.clear();

    for (final c in children.toList()) {
      if (c is CircleShape ||
          c is RectangleShape ||
          c is PentagonShape ||
          c is TriangleShape ||
          c is HexagonShape ||
          c is FallingClippedPiece ||
          c is Effect ||
          c is AttackExplosionEffect ||
          c is EncircleSliceEffect ||
          c is CircleDisappearEffect ||
          c is HexagonBurstEffect ||
          c is PentagonBurstEffect) {
        c.removeFromParent();
      }
    }
  }

  // ==== running missions ======================================================================================

  // runStageWithAftermath -> runSingleMissions
  // 게임 구조 : stage 안에 자잘한 mission 들 존재, stage 끝나기 전 보스 존재
  Future<void> runStageWithAftermath(int stageIndex, int missionIndex) async {
    if (_refreshCompleter != null) {
      await _refreshCompleter!.future;
    }

    debugPrint("stage index = $stageIndex, mission index = $missionIndex");
    // if (_isPausedGlobally) return;
    if (_isMissionRunning) {
      debugPrint(
        '[BLOCK] runStageWithAftermath ignored: mission already running',
      );
      return;
    }
    _isMissionRunning = true;
    _runToken++;
    final localToken = _runToken;

    try {
      if (stageIndex >= _allStages.length) return;

      _selectedStageIndex = stageIndex;
      _selectedMissionIndex = missionIndex;
      timerBar.setMissionLabel(
        stageNumber: stageIndex + 1,
        missionNumber: missionIndex,
      );

      _isContinuing = false; // Fresh start
      _continueRewardEarned = false;

      final stage = _allStages[stageIndex];
      final result = await runSingleMissions(stage, missionIndex);

      // 다른 실행이 시작됐으면 결과 무시
      if (localToken != _runToken) return;
      if (_isPausedGlobally) {
        _pendingResult = result;
        return;
      }

      if (result != StageResult.cancelled) {
        final starRating = _calculateStarRating(result);
        showAftermathScreen(result, starRating, stageIndex, missionIndex);
      }
    } finally {
      if (localToken == _runToken) {
        _isMissionRunning = false;
      }
    }
  }

  Future<StageResult> runSingleMissions(StageData stage, int missionIndex) =>
      _runSingleMissions(stage, missionIndex);

  Future<StageResult> _runSingleMissions(
    StageData stage,
    int missionIndex, {
    _RewindFrame? rewindFrame,
  }) async {
    if (_refreshCompleter != null) {
      await _refreshCompleter!.future;
    }

    // 게임 시작전 토큰확인
    final runId = _runToken;
    final history = rewindFrame == null ? _MissionRewind() : _missionRewind!;
    _missionRewind?.finishWait();
    _missionRewind = null;

    // 이전 스테이지 혹은 새로고침 전 남은 데이터가 없는지 확인 및 이전 데이터 제거
    _hardResetMissionState();

    _stopEnemyBehaviors();
    _clearAllShapes();

    // Stage 1 Mission 1: show how-to-play before the timer starts
    final canProceed = await _awaitHowToPlayIfNeeded(
      stageIndex,
      missionIndex,
      runId,
    );
    if (!canProceed) {
      return StageResult.cancelled;
    }

    if (!await _awaitDarkIntroIfNeeded(stageIndex, missionIndex, runId)) {
      return StageResult.cancelled;
    }

    // 시간 데이터 분석
    double? missionSeconds = stage.missionTimeLimits[missionIndex];

    double? stageSeconds;
    if (missionSeconds == null) {
      stageSeconds = _parseTimeLimitToSeconds(stage.timeLimit);
    }
    final chosen = missionSeconds ?? stageSeconds;

    if (!_isContinuing) initialMaxTime = chosen ?? 0.0;
    final enemies = stage.missions[missionIndex]!;
    final spawnedThisMission = <Component>{};
    final currentWave = <Component>{};

    if (rewindFrame != null) {
      _timerPaused = true;
      final restored = await _restoreMissionShapes(
        enemies,
        history,
        rewindFrame,
        spawnedThisMission,
        currentWave,
        runId,
      );
      if (!restored) return StageResult.cancelled;
    } else {
      history.record(const [], _rewindBlinkFor);
    }
    if (runId != _runToken) return StageResult.cancelled;
    _missionRewind = history;
    if (_restoringRewind) {
      _continueRewardEarned = false;
      _removeAftermathOverlay();
      _restoringRewind = false;
    }
    currentMissionTime = initialMaxTime;

    // UI Gauge basis: Fix totalTime to the initial mission time
    timerBar.totalTime = initialMaxTime;

    if (currentMissionTime > 0) {
      startMissionTimer(currentMissionTime);
    } else {
      _timerPaused = false;
      debugPrint(
        '[WARNING] Invalid or empty timeLimit: "${stage.timeLimit}" (timer not started)',
      );
    }

    // 게임데이터 분석 시작
    debugPrint('current stage index = $runId');
    debugPrint('mission length = ${stage.missions.length}');

    debugPrint("enemy data = $enemies");
    // final preparedEnemies = <PreparedEnemy>[];

    debugPrint("[BEFORE LOOP] enemy processing start : ${enemies.length}");

    // 에너미 데이터
    // startIndex 를 굳이 파라미터에서 initialize 한 이유가 있나?
    final startIndex = rewindFrame?.row ?? 0;
    for (int i = startIndex; i < enemies.length; i++) {
      history.nextRow = i;
      final enemy = enemies[i];

      // run token 불일치시 취소
      debugPrint(
        "[TOKEN CHECK] runId = $runId, run token = $_runToken, logic survive y/n = ${runId == _runToken}",
      );

      if (runId != _runToken) {
        debugPrint("[TOKEN CHECK] run token not matching, stage cancelled");
        return StageResult.cancelled;
      }

      // 게임 시간 체크
      // 시간 오버시 실패 및 게임 일시정지 정리
      if (_isTimeOver) return StageResult.fail;
      if (_isPausedGlobally) {
        // 게임이 resume될 때까지 기다림
        while (_isPausedGlobally) {
          if (_isTimeOver) return StageResult.fail;
          await Future.delayed(Duration(milliseconds: 100));
        }
      }

      // wait 명령어 체크
      if (enemy.command == 'wait') {
        debugPrint("[WAIT] processing wait command");
        final durationMatch = RegExp(r'(\d+\.?\d*)').firstMatch(enemy.shape);

        final duration = durationMatch != null
            ? double.tryParse(durationMatch.group(1)!) ?? 0.0
            : 0.0;

        if (duration == 0) {
          final result = await finishCurrentWave(
            currentWave,
            spawnedThisMission,
            runId: runId,
          );

          if (result != StageResult.success) {
            return result;
          }
          debugPrint("[WAIT] processing over");

          if (runId != _runToken) return StageResult.cancelled;
        } else {
          final seconds = i == rewindFrame?.row
              ? rewindFrame!.waitRemaining
              : duration;
          await history.wait(seconds);
          if (runId != _runToken) return StageResult.cancelled;
        }

        // Check if failed during wait/clear
        if (_isTimeOver) return StageResult.fail;

        continue;
      }

      final spawnStart = DateTime.now();
      debugPrint(
        '[SPAWN START] index=$i time=${spawnStart.millisecondsSinceEpoch}',
      );

      final prepared = buildPreparedEnemy(
        enemy: enemy,
        flipY: flipY,
        toPlayArea: toPlayArea,
        checkBehavior: checkBehavior,
      );

      if (prepared == null) continue;

      debugPrint(
        "[PREPARED CHECK END] prepared size : (${prepared.customSize.x}, ${prepared.customSize.y})",
      );

      await spawnPreparedEnemy(
        prepared,
        spawnedThisMission,
        currentWave,
        runId: runId,
        rewindRow: i,
      );

      // This spawn's awaits (add/loaded/behavior) may take long enough that
      // a fail->continue happened while it was in flight, superseding this
      // run. spawnPreparedEnemy already removed the shape it just added in
      // that case, so stop immediately instead of spawning further enemies
      // (which would otherwise leak the *next* round's shapes into the
      // freshly-resumed scene).
      if (runId != _runToken) return StageResult.cancelled;

      final loopEnd = DateTime.now();
      debugPrint(
        '[LOOP END] index=$i total=${loopEnd.difference(spawnStart).inMilliseconds}ms',
      );
    }

    history.nextRow = enemies.length;
    debugPrint("[AFTER LOOP] enemy processing over");
    return await finishCurrentWave(
      currentWave,
      spawnedThisMission,
      runId: runId,
      waitForVisualEffects: false,
    );
  }

  Future<StageResult> finishCurrentWave(
    Set<Component> currentWave,
    Set<Component> spawnedThisMission, {
    required int runId,
    bool waitForVisualEffects = true,
  }) async {
    await _waitForTargetsMounted(currentWave);

    // A fail->continue can supersede this run while the awaits above were
    // in flight. The new run's _hardResetMissionState() already removed
    // every shape this (now-stale) run was tracking, which would otherwise
    // falsely report success after a newer run replaced the scene.
    // Bail out as cancelled before drawing any conclusion from the scene.
    if (runId != _runToken) return StageResult.cancelled;

    final clearTargets = _currentClearTargets(currentWave);

    if (clearTargets.isEmpty) {
      for (final comp in List<Component>.from(spawnedThisMission)) {
        comp.removeFromParent();
      }

      currentWave.clear();
      spawnedThisMission.clear();

      return StageResult.success;
    }

    _initOrder();
    await _awaitOrderIntroIfNeeded(_selectedStageIndex, _selectedMissionIndex);

    final result = await waitUntilMissionCleared(
      clearTargets,
      runId: runId,
      waitForVisualEffects: waitForVisualEffects,
    );

    for (final comp in List<Component>.from(spawnedThisMission)) {
      comp.removeFromParent();
    }

    currentWave.clear();
    spawnedThisMission.clear();

    return result;
  }

  Future<void> _waitForTargetsMounted(Iterable<Component> targets) async {
    final pendingMounts = targets
        .where(
          (component) =>
              !component.isMounted &&
              component.parent != null &&
              !component.isRemoving,
        )
        .map((component) => component.mounted)
        .toList();

    if (pendingMounts.isNotEmpty) {
      await Future.wait(pendingMounts);
    }
  }

  Set<Component> _currentClearTargets(Set<Component> currentWave) {
    return <Component>{...currentWave, ..._mountedNonDarkShapes()};
  }

  Iterable<PositionComponent> _mountedNonDarkShapes() {
    return children.whereType<PositionComponent>().where((c) {
      if (c is CircleShape ||
          c is RectangleShape ||
          c is PentagonShape ||
          c is TriangleShape ||
          c is HexagonShape) {
        return !_isDarkShape(c) && c.isMounted;
      }
      return false;
    });
  }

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
  }) {
    // 1. 도형 & 사이즈 파싱
    String shapeType = "";
    Vector2 size = Vector2.zero();
    double rectAngle = 0.0;
    // Size change "Circle S(4, 7, 9) (1)": spawn at size 4, tween to 7 over 9s.
    final sizeChange = _parseSizeChange(enemy.shape);
    Vector2? sizeChangeTarget;
    debugPrint("[PreparedEnemy] enemy name : ${enemy.shape}");
    if (enemy.shape.startsWith('Circle')) {
      final sized = _indexedSize(Vector2.all(80), enemy.shape, sizeChange);
      size = sized.size;
      sizeChangeTarget = sized.target;

      debugPrint("[PreparedEnemy] size = (${size.x}, ${size.y})");

      shapeType = "Circle";
    } else if (enemy.shape.startsWith('Rectangle')) {
      // Rectangles use w:h for size; apply size-index scale only when S(...) is present.
      final base = _parseRectSize(enemy.shape) ?? Vector2(40, 80);
      size = sizeChange == null ? base : base * sizeChange.startScale;
      sizeChangeTarget = sizeChange == null ? null : base * sizeChange.endScale;
      shapeType = "Rectangle";
      rectAngle = _parseRectAngle(enemy.shape);
    } else if (enemy.shape.startsWith('Pentagon')) {
      final sized = _indexedSize(Vector2.all(100), enemy.shape, sizeChange);
      size = sized.size;
      sizeChangeTarget = sized.target;

      shapeType = "Pentagon";
    } else if (enemy.shape.startsWith('Triangle')) {
      final sized = _indexedSize(
        TriangleShape.defaultSize,
        enemy.shape,
        sizeChange,
      );
      size = sized.size;
      sizeChangeTarget = sized.target;

      shapeType = "Triangle";
    } else if (enemy.shape.startsWith('Hexagon')) {
      final sized = _indexedSize(Vector2.all(100), enemy.shape, sizeChange);
      size = sized.size;
      sizeChangeTarget = sized.target;

      shapeType = "Hexagon";
    }

    if (shapeType.isEmpty) {
      debugPrint('[PreparedEnemy] Unsupported shape skipped: ${enemy.shape}');
      return null;
    }

    // 2. 에너지 및 금지도형 파싱
    final energy = enemy.energy;

    bool isDark = false;
    if (enemy.energy == -1) {
      isDark = true;
    }

    // 4. order
    final int? order = enemy.order;

    // 5. 좌표 변환
    // Keep sheet coordinates exact. Out-of-range values (e.g. -190 with
    // editor minX=-170) may let the shape clip outside the play area.
    final posMatch = RegExp(
      r'\((-?\d+),\s*(-?\d+)\)',
    ).firstMatch(enemy.position);
    if (posMatch == null) {
      throw FormatException('Invalid position: ${enemy.position}');
    }
    final x = double.parse(posMatch.group(1)!);
    final y = double.parse(posMatch.group(2)!);

    final halfSizeX = size.x / 2;
    Vector2 actPosition = toPlayArea(
      flipY(Vector2(x, y)),
      halfSizeX,
      clampInside: false,
    );

    final localPos = worldToVirtualPlay(actPosition);
    debugPrint('playLocal = (${localPos.x}, ${localPos.y})');

    // 6. behavior 파싱 (이미 만든 구조 활용)
    final behavior = checkBehavior(
      enemy.movement,
      actPosition,
      offscreenExitPenalty: enemy.offscreenExitPenalty,
    );

    // 7. PreparedEnemy 생성
    return PreparedEnemy(
      shapeType: shapeType,
      customSize: size,
      energy: energy,
      isDark: isDark,
      actPosition: actPosition,
      order: order,
      behavior: behavior,
      isBlinking: enemy.isBlinking,
      attackTime: enemy.attackSeconds,
      attackDamage: enemy.attackDamage,
      angle: rectAngle,
      zOrder: enemy.zOrder,
      sizeChangeTarget: sizeChangeTarget,
      sizeChangeSeconds: sizeChange?.seconds,
    );
  }

  Future<void> spawnPreparedEnemy(
    PreparedEnemy enemy,
    Set<Component> spawnedThisMission,
    Set<Component> currentWave, {
    required int runId,
    int? rewindRow,
  }) async {
    final shape = _createShapeFromPrepared(enemy);
    final behavior = enemy.behavior;
    if (shape is AttackTimerGate && behavior is InitialWaitBehavior) {
      shape.waitingForInitialMovement =
          (behavior as InitialWaitBehavior).hasInitialWait;
    }

    shape.position = enemy.actPosition;

    await add(shape);
    await shape.loaded;

    final history = _missionRewind;
    final actor = history == null || rewindRow == null
        ? null
        : _RewindActor(
            row: rewindRow,
            spawnTick: history.deltas.length,
            seed: history.random.nextInt(1 << 30),
          );
    if (actor != null) setShapeMovementSeed(shape, actor.seed);
    // z-order 적용: 각 도형의 onLoad가 크기 기반 priority를 설정하므로,
    // load 이후에 생성(시트) 순서 + Top_/Bottom_ 대역 기반 priority로 덮어쓴다.
    shape.priority = _computeZPriority(enemy.zOrder);

    _attachSizeChange(shape, enemy);

    // behavior attach
    if (enemy.behavior != null) {
      ShapeBehavior behavior = enemy.behavior!;
      await behavior.apply(shape);
    }
    if (enemy.isBlinking) {
      await add(
        BlinkingBehaviorComponent(
          shape: shape,
          visibleDuration: 1.5,
          invisibleDuration: 1.5,
        ),
      );
    }

    // The awaits above (add/loaded/behavior) can take long enough for a
    // fail->continue to supersede this run (new _runToken) while this shape
    // was still spawning. If that happened, don't register it — the new
    // run already cleared and rebuilt the scene from its own checkpoint, so
    // leaving this shape in would leak a stray (often next-round) shape
    // into it. Just drop what we built.
    if (runId != _runToken) {
      shape.removeFromParent();
      return;
    }

    spawnedThisMission.add(shape);
    if (actor != null && identical(history, _missionRewind)) {
      history!.actors[shape] = actor;
      history.nextRow = rewindRow! + 1;
    }

    if (!enemy.isDark) {
      currentWave.add(shape);
    }
  }

  PositionComponent _createShapeFromPrepared(
    PreparedEnemy enemy, {
    int? health,
  }) {
    PositionComponent? shape;

    final isDark = enemy.isDark;
    void handleForbiddenTouch() {
      if (isDark) {
        final target = shape;
        if (target is BlinkAlphaTarget && target.blinkAlpha <= 0) return;
        _hitForbiddenShape();
        return;
      }
      applyTimePenalty((enemy.attackDamage ?? 10.0).abs());
      _forbiddenHit();
    }

    timeoutPenalty() {
      if (!isDark) {
        applyTimePenalty((enemy.attackDamage ?? 1.0).abs());
      }
    }

    void handleShapePopped() {
      if (!isDark) {
        // Endless: max(1s, HP/2s) — e.g. HP 4 circle gives 2s.
        addTimeReward(math.max(1.0, enemy.energy / 2));
      }
      _onOrderedShapeRemoved();
    }

    bool isAttackable = false;
    if (enemy.attackTime != null) isAttackable = true;

    switch (enemy.shapeType) {
      case "Circle":
        shape = CircleShape(
          enemy.actPosition,
          health ?? enemy.energy,
          isDark: enemy.isDark,
          isAttackable: isAttackable,
          onForbiddenTouch: handleForbiddenTouch,
          attackTime: enemy.attackTime,
          onExplode: timeoutPenalty,
          customSize: enemy.customSize,
          order: enemy.order,
          onInteracted: _onOrderInteracted,
          onRemoved: handleShapePopped,
        );
      case "Rectangle":
        shape = RectangleShape(
          enemy.actPosition,
          health ?? enemy.energy,
          isDark: enemy.isDark,
          onForbiddenTouch: handleForbiddenTouch,
          isAttackable: isAttackable,
          attackTime: enemy.attackTime,
          onExplode: timeoutPenalty,
          customSize: enemy.customSize,
          order: enemy.order,
          onInteracted: _onOrderInteracted,
          onRemoved: handleShapePopped,
          angle: enemy.angle,
        );

      case "Triangle":
        shape = TriangleShape(
          enemy.actPosition,
          health ?? enemy.energy,
          isDark: enemy.isDark,
          onForbiddenTouch: handleForbiddenTouch,
          attackTime: enemy.attackTime,
          onExplode: timeoutPenalty,
          customSize: enemy.customSize,
          order: enemy.order,
        );

      case "Pentagon":
        shape = PentagonShape(
          enemy.actPosition,
          health ?? enemy.energy,
          isDark: enemy.isDark,
          onForbiddenTouch: handleForbiddenTouch,
          findForbiddenTouch: _findForbiddenTouchAbove,
          attackTime: enemy.attackTime,
          onExplode: timeoutPenalty,
          customSize: enemy.customSize,
          order: enemy.order,
        );

      case "Hexagon":
        shape = HexagonShape(
          enemy.actPosition,
          enemy.energy,
          isDark: enemy.isDark,
          onForbiddenTouch: handleForbiddenTouch,
          attackTime: enemy.attackTime,
          onExplode: timeoutPenalty,
          customSize: enemy.customSize,
          order: enemy.order,
        );

      default:
        throw Exception("Unknown shapeType");
    }

    return shape;
  }

  // 생성(시트) 순서를 유지하면서 Top_/Bottom_ 대역으로 z-order를 분리한다.
  // bottom < normal < top 순서로 항상 정렬되고, 같은 대역 안에서는 생성 순서대로 쌓인다.
  static const int _zBandNormalBase = 1000000;
  static const int _zBandTopBase = 2000000;

  int _computeZPriority(ShapeZOrder zOrder) {
    final seq = _globalSpawnCounter++;
    switch (zOrder) {
      case ShapeZOrder.bottom:
        return seq;
      case ShapeZOrder.normal:
        return _zBandNormalBase + seq;
      case ShapeZOrder.top:
        return _zBandTopBase + seq;
    }
  }

  // 1) 스케일 파싱 (Circle2 -> 2 -> 0.5배, Default=4 -> 1.0배)
  //    1~8: 0.25배씩 증가 (1=0.25, 4=1.0, 8=2.0)
  //    9~ : 0.5배씩 증가 (9=2.5, 10=3.0 ...)
  double _parseScale(String s) {
    // "Circle2", "Circle4_02", "Pentagon12" 등에서 숫자 추출
    // 도형 이름(알파벳) 뒤에 오는 숫자
    final m = RegExp(r'[a-zA-Z]+(\d+)').firstMatch(s);
    if (m != null) {
      LoggerService.instance.appLog(
        'one_second_game',
        "[Scale parse] m not null : $m ",
      );
      final val = int.parse(m.group(1)!);
      return _scaleForSizeIndex(val.toDouble());
    }
    LoggerService.instance.appLog(
      'one_second_game',
      "[Scale parse] m null : 1.0 ",
    );
    return 1.0; // 기본값 (Circle == Circle4)
  }

  // Size index -> scale (1–8: +0.25 each; from 9 onward: +0.5, since 8 = 2.0).
  double _scaleForSizeIndex(double val) {
    if (val <= 8) return val * 0.25;
    return 2.0 + (val - 8) * 0.5;
  }

  // 1-1) Size-change parse: "Circle S(4, 7, 9) (1)" -> S(start, end, seconds)
  //      Spawn at size-index start; tween to end over seconds.
  //      (Spaces already stripped by normalizeShape: "CircleS(4,7,9)(1)")
  _SizeChange? _parseSizeChange(String s) {
    final m = RegExp(
      r'S\(\s*(\d+(?:\.\d+)?)\s*,\s*(\d+(?:\.\d+)?)\s*,\s*(\d+(?:\.\d+)?)\s*\)',
      caseSensitive: false,
    ).firstMatch(s);
    if (m == null) return null;

    return _SizeChange(
      startScale: _scaleForSizeIndex(double.parse(m.group(1)!)),
      endScale: _scaleForSizeIndex(double.parse(m.group(2)!)),
      seconds: double.parse(m.group(3)!),
    );
  }

  // Spawn size for index-based shapes (circle/pentagon/triangle/hexagon), plus
  // optional S(...) target. base = size at index 4 (100%).
  ({Vector2 size, Vector2? target}) _indexedSize(
    Vector2 base,
    String shape,
    _SizeChange? change,
  ) {
    if (change == null) {
      return (size: base * _parseScale(shape), target: null);
    }
    return (size: base * change.startScale, target: base * change.endScale);
  }

  // If S(...) is present, linearly tween size over seconds from spawn.
  // Uses shape game time, so it pauses while the game is paused (ShapeTimerComponent).
  static const double _sizeChangeMinStep = 0.5;

  void _attachSizeChange(PositionComponent shape, PreparedEnemy enemy) {
    final target = enemy.sizeChangeTarget;
    final seconds = enemy.sizeChangeSeconds;
    if (target == null || seconds == null || shape is! ResizableShape) return;

    final resizable = shape as ResizableShape;
    final from = shape.size.clone();
    var last = from.clone();

    shape.add(
      ShapeTimerComponent(
        duration: seconds,
        onTick: (progress) {
          final next = Vector2(
            from.x + (target.x - from.x) * progress,
            from.y + (target.y - from.y) * progress,
          );
          // Outline path rebuild isn't free; skip sub-0.5px changes.
          if (progress < 1.0 && (next - last).length < _sizeChangeMinStep) {
            return;
          }
          last = next;
          resizable.setShapeSize(next);
        },
      ),
    );
  }

  // 2) Rectangle 직접 크기 파싱 (Rectangle40:200 or Rectangle40:200@45)
  Vector2? _parseRectSize(String s) {
    final m = RegExp(r'Rectangle(\d+):(\d+)').firstMatch(s);
    if (m != null) {
      LoggerService.instance.appLog('one_second_game', "[Scale parse] m : $m ");
      final w = double.parse(m.group(1)!);
      final h = double.parse(m.group(2)!);
      return Vector2(w, h);
    }
    return null;
  }

  // 3) Rectangle 회전 각도 파싱 (Rectangle4/45, Rectangle40:200/-30)
  double _parseRectAngle(String s) {
    final m = RegExp(r'/(-?\d+(?:\.\d+)?)').firstMatch(s);
    if (m != null) {
      final degrees = double.parse(m.group(1)!);
      return degrees * math.pi / 180;
    }
    return 0.0;
  }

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

  // Disappear(n): shape removes itself — leaves the wave with no penalty/reward.
  // Also clear blink components so D/DR shapes do not reappear, and drop the
  // shape from the order list so remaining ordered shapes are not blocked.
  void _disappearShape(PositionComponent shape) {
    final blinking = blinkingMap.remove(shape);
    blinking?.removeFromParent();

    if (shape is OrderableShape) {
      final index = _orderedShapes.indexOf(shape as OrderableShape);
      if (index >= 0) {
        _orderedShapes.removeAt(index);
        if (index < _currentOrderIndex) _currentOrderIndex--;
      }
    }

    shape.removeFromParent();
  }

  Future<void> _markMissionCleared(int stageIndex, int missionNo) async {
    final prefs = await SharedPreferences.getInstance();

    final key = 'stage_${stageIndex}_mission_${missionNo}_cleared';

    debugPrint("SAVE KEY: $key");

    await prefs.setBool(
      'stage_${stageIndex}_mission_${missionNo}_cleared',
      true,
    );
  }

  bool _hasPendingRemovalEffects({bool includeBursts = false}) => children.any(
    (component) =>
        !component.isRemoving &&
        (component is FallingClippedPiece ||
            component is AttackExplosionEffect ||
            component is EncircleSliceEffect ||
            component is CircleDisappearEffect ||
            (includeBursts &&
                (component is HexagonBurstEffect ||
                    component is PentagonBurstEffect))),
  );

  // 그냥 도형 다 죽였는지 여부
  Future<StageResult> waitUntilMissionCleared(
    Set<Component> targets, {
    required int runId,
    bool waitForVisualEffects = true,
  }) async {
    // add 직후 같은 프레임 race 방지
    await Future<void>.delayed(Duration.zero);

    debugPrint('[CLEAR CHECK] start wave size=${targets.length}');

    // to get log
    // 순서도형이 마지막에 오는 경우 아래 로그 찍으면 에러남
    // debugPrint("[CLEAR CHECK] mounted = ${targets.first.isMounted}");
    // debugPrint("[CLEAR CHECK] parent = ${targets.first.parent}");
    // debugPrint("[CLEAR CHECK] dark shape? ${_isDarkShape(targets.first)}");

    while (true) {
      // Check staleness/timeout BEFORE the visual-effects wait below, not
      // after: a lingering unpaused effect (e.g. a top-level slice-line
      // effect not covered by _pauseAllGameplayComponents) can otherwise
      // keep this loop stuck in the "continue" branch, past the point
      // where a fail->continue has already superseded this run, and it
      // would resurface later mid-way through a *newer* run's attempt
      // with a stale success/fail verdict computed against a scene that's
      // no longer this run's.
      if (runId != _runToken) return StageResult.cancelled;
      if (_isTimeOver) return StageResult.fail;

      // Wait 0 drains effects before the next wave. The result flow handles
      // any remaining effects after the final clear.
      if (waitForVisualEffects && _hasPendingRemovalEffects()) {
        await Future.delayed(const Duration(milliseconds: 60));
        continue;
      }

      final remaining = targets.where((c) {
        // 1) 다크 도형 제외
        if (_isDarkShape(c)) return false;

        // 2) 아직 트리에 붙어 있으면(=애니메이션 중 포함) 무조건 남아있는 것으로 간주
        if (c.isMounted) return true;

        // 3) mount 해제면 기본 cleared
        //    단, blinking(D/DR)은 "다시 돌아올 예정"이면 남아있음 처리
        if (c is PositionComponent) {
          final blinking = blinkingMap[c];
          if (blinking != null) {
            if (!blinking.isRemoving && blinking.willReappear) return true;
          }
        }

        return false;
      }).toList();

      if (remaining.isEmpty) {
        debugPrint('Mission cleared');
        break;
      }
      // else {
      //   debugPrint('Still left : ${remaining.length}');
      // }

      await Future.delayed(const Duration(milliseconds: 120));
    }

    return StageResult.success;
  }

  bool _isDarkShape(Component c) {
    if (c is CircleShape) return c.isDark;
    if (c is RectangleShape) return c.isDark;
    if (c is PentagonShape) return c.isDark;
    if (c is TriangleShape) return c.isDark;
    if (c is HexagonShape) return c.isDark;
    return false;
  }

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

  // 슬라이스 경로에 닿는 사각형들이 순서 규칙을 만족하는지 검증
  // 순서 있는 사각형이 경로에 포함될 경우, 가장 낮은 order가 현재 기대 순서와 같아야 함
  // 경로가 사각형에 처음 닿는 path index를 반환
  int _firstContactIndex(RectangleShape rect, List<Vector2> path) {
    final bounds = rect.toRect();
    for (int i = 0; i < path.length - 1; i++) {
      final p1 = path[i];
      final p2 = path[i + 1];
      if (bounds.contains(Offset(p1.x, p1.y)) ||
          bounds.contains(Offset(p2.x, p2.y))) {
        return i;
      }
      // 선분-사각형 교차 확인
      final intersections = rect.getLineRectangleIntersections(p1, p2, bounds);
      if (intersections.isNotEmpty) return i;
    }
    return path.length; // 미취시 가장 뒤로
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

  int _calculateStarRating(StageResult stgResult) {
    return 3;
  }

  double? _parseTimeLimitToSeconds(String raw) {
    if (raw.trim().isEmpty) return null;
    final s = raw.trim();

    // 1) MM:SS
    final mmss = RegExp(r'^(\d{1,2}):([0-5]?\d)$').firstMatch(s);
    if (mmss != null) {
      final m = int.parse(mmss.group(1)!);
      final sec = int.parse(mmss.group(2)!);
      return (m * 60 + sec).toDouble();
    }

    // 2) X분Y초 / X분
    final kr = RegExp(r'^(\d+)\s*분(?:\s*(\d+)\s*초)?$').firstMatch(s);
    if (kr != null) {
      final m = int.parse(kr.group(1)!);
      final sec = kr.group(2) != null ? int.parse(kr.group(2)!) : 0;
      return (m * 60 + sec).toDouble();
    }

    // 3) XmYs / Xm / Xs
    final en = RegExp(r'^(?:(\d+)\s*m)?\s*(?:(\d+)\s*s)?$').firstMatch(s);
    if (en != null && (en.group(1) != null || en.group(2) != null)) {
      final m = en.group(1) != null ? int.parse(en.group(1)!) : 0;
      final sec = en.group(2) != null ? int.parse(en.group(2)!) : 0;
      return (m * 60 + sec).toDouble();
    }

    // 4) 숫자만 → 초로 간주 (정수/실수)
    final numOnly = RegExp(
      r'^\d+(?:\.\d+)?$',
    ).firstMatch(s.replaceAll(' ', '').replaceAll('초', ''));
    if (numOnly != null) {
      return double.parse(numOnly.group(0)!);
    }

    // 못 읽음
    return null;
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

  Future<void> onRefresh() async {
    if (_refreshCompleter != null) {
      await _refreshCompleter!.future;
      return;
    }

    _refreshCompleter = Completer<void>();
    try {
      if (_isPausedGlobally) {
        _refreshCompleter?.complete();
        _refreshCompleter = null;
        return;
      }

      _isContinuing = false;
      _missionRewind?.finishWait();
      _missionRewind = null;

      debugPrint("Refreshing Game...");

      // refresh 이후 기존에 돌고있던 runSingleMission 취소 위함
      _isMissionRunning = false; // 이전 미션 강제 종료 허용
      _runToken++;

      _resetPathState();
      blinkingMap.clear();

      // 결과 / 튜토리얼 화면도 제거
      _removeAftermathOverlay();
      _removeHowToPlayOverlay();
      _removeDarkIntroOverlay();
      _removeOrderIntroOverlay();

      children.whereType<BlinkingBehaviorComponent>().forEach(
        (b) => b.removeFromParent(),
      );

      children.whereType<CircleShape>().forEach((s) => s.removeFromParent());
      children.whereType<RectangleShape>().forEach((s) => s.removeFromParent());
      children.whereType<PentagonShape>().forEach((s) => s.removeFromParent());
      children.whereType<TriangleShape>().forEach((s) => s.removeFromParent());
      children.whereType<HexagonShape>().forEach((s) => s.removeFromParent());

      // 화면에 남은 도형이 완전히 제거될 때까지 대기 (최대 1.5초 안전망)
      final deadline = DateTime.now().add(const Duration(milliseconds: 1500));
      bool hasShapes() => children.any(
        (c) =>
            c is CircleShape ||
            c is RectangleShape ||
            c is PentagonShape ||
            c is TriangleShape ||
            c is HexagonShape,
      );

      while (hasShapes() && DateTime.now().isBefore(deadline)) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      debugPrint('[REFRESH] All shapes cleared. Proceeding with fetch.');

      final newStages = await sheetService.fetchData();
      if (newStages.isEmpty) {
        debugPrint("새로 불러온 데이터가 비어있음");
        return;
      }

      _allStages = newStages;

      // 기존 오브젝트, 타이머, 이펙트 다 정리
      _stopEnemyBehaviors();
      _clearAllShapes();

      debugPrint("stage hash: ${_allStages[_selectedStageIndex].hashCode}");

      _refreshCompleter?.complete();
      _refreshCompleter = null;

      // 동일 스테이지 / 미션으로 재시작
      runStageWithAftermath(_selectedStageIndex, _selectedMissionIndex);
    } catch (e, st) {
      _refreshCompleter?.completeError(e, st);
      _refreshCompleter = null;
      rethrow;
    }
  }

  void startMissionTimer(double seconds) {
    currentMissionTime = seconds;

    _timerPaused = false;
    _timerEndedNotified = false;
    _accumulator = 0;
    _lastShownTime = -1;
    _isTimeOver = false;

    // NOTE: timerBar.totalTime is already set in runSingleMissions
    updateTimerUI();
    debugPrint(
      '[TIMER] startMissionTimer -> $seconds sec (Basis: ${timerBar.totalTime})',
    );
  }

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

    if (_isPausedGlobally) {
      return;
    }

    if (_timerPaused && !_isTimeOver) {
      return;
    }

    if (currentMissionTime > 0) {
      _accumulator += dt;
      if (_accumulator >= 1.0) {
        _accumulator -= 1.0;
        currentMissionTime -= 1;

        if (currentMissionTime != _lastShownTime) {
          _lastShownTime = currentMissionTime;
          // 필요할 때만 로그
          debugPrint('currentMissionTime: $currentMissionTime');
          updateTimerUI();
        }

        if (currentMissionTime <= 0 && !_timerPaused) {
          _timerEndedNotified = true;
          // 마지막으로 0초 반영 후 더 이상 건드리지 않음
          currentMissionTime = 0;
          updateTimerUI();
          // TODO: 타임오버 처리(스테이지 실패 등) 넣을 곳
          // debugPrint("Time's up!");
          if (!_isTimeOver) {
            debugPrint('[UPDATE] Time is up → triggering _onTimeOver()');
            _onTimeOver();
          }
        }
      }
    }
  }

  Future<void> showAftermathScreen(
    StageResult result,
    int starCount,
    int stgIndex,
    int msnIndex,
  ) async {
    debugPrint("RESULT = $result");

    for (final shape in children.whereType<PositionComponent>()) {
      for (final b in shape.children.whereType<BounceMoveComponent>()) {
        b.removeFromParent();
      }
    }
    if (_isPausedGlobally) {
      _pendingResult = result;
      return;
    }
    if (_missionResolved) return;
    _missionResolved = true;
    _timerPaused = true;

    if (result == StageResult.success) {
      final runId = _runToken;
      _missionRewind?.finishWait();
      _missionRewind = null;
      _stopEnemyBehaviors();
      _clearAllShapes();
      // A clear detected during pause can leave removal effects paused.
      _resumeRemovalEffects();
      await Future.wait<void>([
        _markMissionCleared(stgIndex, msnIndex),
        _waitForClearPresentation(runId),
      ]);
      if (runId != _runToken) return;
    }

    _pauseAllGameplayComponents();
    _currentAftermathResult = result;
    _currentAftermathStars = starCount;
    _currentAftermathStgIndex = stgIndex;
    _currentAftermathMsnIndex = msnIndex;
    overlays.add('aftermath');
  }

  Future<void> _waitForClearPresentation(int runId) async {
    while (runId == _runToken &&
        _hasPendingRemovalEffects(includeBursts: true)) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    if (runId == _runToken) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  Future<bool> _restoreMissionShapes(
    List<EnemyData> enemies,
    _MissionRewind history,
    _RewindFrame frame,
    Set<Component> spawned,
    Set<Component> wave,
    int runId,
  ) async {
    final restored = <_RewindRestoration>[];
    for (final saved in frame.shapes) {
      if (runId != _runToken) return false;
      final prepared = buildPreparedEnemy(
        enemy: enemies[saved.actor.row],
        flipY: flipY,
        toPlayArea: toPlayArea,
        checkBehavior: checkBehavior,
      )!;
      final shape = _createShapeFromPrepared(prepared, health: saved.health);
      final attack = shape as AttackTimerGate;
      attack.isPaused = true;
      final behavior = prepared.behavior;
      attack.waitingForInitialMovement =
          behavior is InitialWaitBehavior &&
          (behavior as InitialWaitBehavior).hasInitialWait;
      shape.position.setFrom(prepared.actPosition);
      setShapeMovementSeed(shape, saved.actor.seed);
      await add(shape);
      if (runId != _runToken) {
        shape.removeFromParent();
        return false;
      }
      restored.add(_RewindRestoration(saved, prepared, shape));
    }
    processLifecycleEvents();

    // Replay movement alone using the original frame durations and random
    // seeds. Attacks, touches, audio, timer and score are not replayed.
    final simulated =
        restored.where((item) => item.needsMovementReplay).toList()..sort(
          (a, b) => a.saved.actor.spawnTick.compareTo(b.saved.actor.spawnTick),
        );
    final active = <_RewindRestoration>[];
    var next = 0;
    final startTick = simulated.isEmpty
        ? frame.tick
        : simulated.first.saved.actor.spawnTick;
    for (var tick = startTick; tick <= frame.tick; tick++) {
      while (next < simulated.length &&
          simulated[next].saved.actor.spawnTick == tick) {
        final item = simulated[next++];
        final shape = item.shape;
        final prepared = item.enemy;
        _attachSizeChange(shape, prepared);
        await prepared.behavior?.apply(shape);
        if (prepared.isBlinking) {
          await add(
            BlinkingBehaviorComponent(
              shape: shape,
              visibleDuration: 1.5,
              invisibleDuration: 1.5,
            )..isPaused = true,
          );
        }
        active.add(item);
      }
      if (runId != _runToken) return false;
      processLifecycleEvents();
      if (tick == frame.tick) break;

      final dt = history.deltas[tick];
      for (final item in active) {
        // Only the reconstructed shape's movement components are stepped.
        item.advance(dt, tick, _rewindBlinkFor(item.shape));
      }
      // Z, Wait, and Disappear chain futures after a leg completes. Settle
      // those transitions before processing the next recorded game frame.
      await Future<void>.microtask(() {});
      await Future<void>.microtask(() {});
    }

    for (final item in restored) {
      if (!item.shape.isMounted || item.shape.isRemoving) {
        throw StateError(
          'Could not restore mission shape at row ${item.saved.actor.row}',
        );
      }
    }
    await addAll(frame.effects.map((create) => create()));
    if (runId != _runToken) return false;
    processLifecycleEvents();
    history.resumeAt(frame);
    _globalSpawnCounter = 100 + frame.row;
    for (final item in restored) {
      final shape = item.shape;
      final blink = _rewindBlinkFor(shape);
      item.saved.restorePose(shape, blink);
      item.saved.actor.releaseAt(frame.tick);
      ParabolaMotion.of(shape)?.held = false;
      for (final effect in shape.children.whereType<Effect>()) {
        effect.resume();
      }
      blink?.isPaused = false;
      if (shape is AttackTimerGate) shape.isPaused = false;
      history.actors[shape] = item.saved.actor;
      spawned.add(shape);
      if (!item.enemy.isDark) wave.add(shape);
    }
    return true;
  }

  BlinkingBehaviorComponent? _rewindBlinkFor(PositionComponent shape) {
    final mapped = blinkingMap[shape];
    if (mapped != null) return mapped;
    for (final blink in children.whereType<BlinkingBehaviorComponent>()) {
      if (identical(blink.shape, shape)) return blink;
    }
    return null;
  }

  Future<void> _resumeFromFailure() async {
    if (_restoringRewind) return;
    _restoringRewind = true;
    final history = _missionRewind;
    final rewindFrame = history?.target();
    final stageIndex = _selectedStageIndex;
    final missionIndex = _selectedMissionIndex;
    final runId = ++_runToken;
    _isContinuing = true;
    _isMissionRunning = true;
    try {
      await AnalyticsService.instance.logEvent('Next_Clicked');
      if (runId != _runToken) return;
      final result = await _runSingleMissions(
        _allStages[stageIndex],
        missionIndex,
        rewindFrame: rewindFrame,
      );
      if (runId == _runToken && result != StageResult.cancelled) {
        await showAftermathScreen(
          result,
          _calculateStarRating(result),
          stageIndex,
          missionIndex,
        );
      }
    } catch (error, stack) {
      if (runId != _runToken) return;
      if (!_restoringRewind) rethrow;
      _missionRewind = history;
      _isTimeOver = true;
      _timerPaused = true;
      _missionResolved = true;
      _pauseAllGameplayComponents();
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          context: ErrorDescription('while restoring a Figure Out mission'),
        ),
      );
    } finally {
      if (runId == _runToken) {
        _restoringRewind = false;
        _isMissionRunning = false;
      }
    }
  }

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

  // ==== gestures detect ======================================================================================
  static const double _defaultEnclosureArea = 8000;

  double _enclosurePathArea(List<Vector2> path) {
    if (path.length < 5 || gesture_geometry.calculatePathLength(path) < 80) {
      return 0;
    }
    return gesture_geometry.calculatePolygonArea(path);
  }

  void _resetPathState() {
    _userPath.clear();
    _parabolaPositionsByShape.clear();
    _gestureDashes = null;
  }

  void _appendDragPoint(Vector2 point) {
    _userPath.add(point);
    for (final entry in _parabolaPositionsByShape.entries) {
      entry.value.add(entry.key.position.clone());
    }
  }

  List<Vector2> _judgeDragPath(List<Vector2> path) {
    final filtered = gesture_geometry.filterDensePoints(path, minDistance: 3);
    if (filtered.length <= 2) return [path.first, path.last];
    final window = ((filtered.length - 1) ~/ 4).clamp(1, 4);
    return gesture_geometry.smoothPoints(filtered, window: window);
  }

  void _applyOpenPathTouchPenalties(
    List<Vector2> Function(PositionComponent) pathFor,
  ) {
    final touched = children
        .whereType<PositionComponent>()
        .where(
          (comp) =>
              comp is! TriangleShape &&
              _doesPathTouchComponent(comp, pathFor(comp)),
        )
        .toList();
    _applyTouchPenalty(touched);
  }

  void _applyTouchPenalty(List<PositionComponent> comps) {
    if (comps.isEmpty) return;

    double totalPenalty = 0;

    for (final comp in comps) {
      if (comp is BlinkAlphaTarget && comp.blinkAlpha <= 0) {
        continue;
      }

      if (_isDarkShape(comp)) {
        applyTimePenalty(10);
        _forbiddenHit();
        continue;
      }

      int energy = 0;

      if (comp is CircleShape) energy = comp.count;
      if (comp is RectangleShape) energy = comp.count;
      if (comp is PentagonShape) energy = comp.energy;
      if (comp is HexagonShape) energy = comp.energy;

      totalPenalty += energy.abs();
    }

    if (totalPenalty > 0) {
      applyTimePenalty(totalPenalty);
    }
  }

  @override
  void onDragStart(DragStartEvent event) {
    super.onDragStart(event);
    _resetPathState();
    for (final shape in children.whereType<PositionComponent>()) {
      if (ParabolaMotion.of(shape) != null) {
        _parabolaPositionsByShape[shape] = [];
      }
    }
    _appendDragPoint(event.canvasPosition);

    _dragStartPos = event.canvasPosition;
    _dragLastPos = event.canvasPosition;
    _dragStartTimeMs = DateTime.now().millisecondsSinceEpoch;
  }

  @override
  void onDragEnd(DragEndEvent event) {
    super.onDragEnd(event);
    if (_isTimeOver || _missionResolved) {
      _resetPathState();
      return;
    }
    final endPos = _dragLastPos ?? _dragStartPos ?? Vector2.zero();
    final nowMs = DateTime.now().millisecondsSinceEpoch.toDouble();
    final durMs = nowMs - _dragStartTimeMs;
    final startPos = _dragStartPos ?? endPos;
    final moved = startPos.distanceTo(endPos);

    // ─────────────────────────────
    // 탭 처리
    // ─────────────────────────────
    if (durMs <= _tapWindowMs &&
        moved <= _tapMoveMax &&
        gesture_geometry.calculatePathLength(_userPath) <= _tapMoveMax) {
      final corner = size.x * _cornerRatio;

      if (endPos.x <= corner && endPos.y <= corner) {
        pauseGame();
        _resetPathState();
        return;
      }

      if (endPos.x >= size.x - corner && endPos.y <= corner) {
        if (_lastTapTime == 0 || (nowMs - _lastTapTime) <= _debugWindowMs) {
          _debugTapCount += 1;
        } else {
          _debugTapCount = 1;
        }
        _lastTapTime = nowMs;

        if (_debugTapCount >= _debugNeedTaps) {
          toggleDebug();
          _debugTapCount = 0;
        }

        _resetPathState();
        return;
      }

      // 도형의 탭 처리 뒤 같은 입력에 드래그 패널티를 적용하지 않는다.
      _resetPathState();
      return;
    }

    // 2개 포인트(시작+끝)만 있어도 슬라이스 판정 가능
    if (_userPath.length < 2) {
      _resetPathState();
      return;
    }
    final judgePath = _judgeDragPath(_userPath);
    final relativePaths = <PositionComponent, List<Vector2>>{};
    final relativeJudgePaths = <PositionComponent, List<Vector2>>{};

    List<Vector2> relativePathFor(PositionComponent shape) {
      final positions = _parabolaPositionsByShape[shape];
      if (positions == null) return _userPath;
      // Translate each input sample from the shape's position at that instant
      // to its current position, where the geometry and slice effects live.
      return relativePaths.putIfAbsent(
        shape,
        () => [
          for (var i = 0; i < _userPath.length; i++)
            _userPath[i] + (shape.position - positions[i]),
        ],
      );
    }

    List<Vector2> pathFor(PositionComponent shape) {
      if (!_parabolaPositionsByShape.containsKey(shape)) return judgePath;
      return relativeJudgePaths.putIfAbsent(
        shape,
        () => _judgeDragPath(relativePathFor(shape)),
      );
    }

    for (final shape in children.whereType<PositionComponent>()) {
      if (!shape.isRemoving &&
          _isDarkShape(shape) &&
          _doesPathTouchComponent(shape, pathFor(shape))) {
        _hitForbiddenShape();
        _resetPathState();
        return;
      }
    }

    // straightDist는 스무딩 전 실제 제스처 시작·끝 거리로 측정
    final straightDist = _userPath.first.distanceTo(_userPath.last);

    // ─────────────────────────────
    // 슬라이스 제스처 판정
    // ─────────────────────────────

    // final bool isLongEnough = _isLongEnoughForAnyRect(straightDist);

    final isSliceGesture =
        straightDist > 20 && // 너무 짧은 터치를 슬라이스로 오인 방지
        gesture_geometry.isStraightLine(judgePath);

    if (isSliceGesture) {
      // 경로에 닿는 사각형 목록을 먼저 수집 (blocker 면제 판단에도 사용)
      final slicedRects = children
          .whereType<RectangleShape>()
          .where(
            (r) =>
                gesture_geometry.isRealSlice(r.getWorldCorners(), pathFor(r)),
          )
          .toList();

      // 다른 주요 게임 도형들이 슬라이스 경로에 있는지 확인
      final overlappingShapes = <PositionComponent>[];
      for (final comp in children.whereType<PositionComponent>()) {
        bool isDarkRect = comp is RectangleShape && comp.isDark;

        if (comp is CircleShape ||
            comp is TriangleShape ||
            comp is PentagonShape ||
            comp is HexagonShape ||
            isDarkRect) {
          if (_doesPathTouchComponent(comp, pathFor(comp))) {
            overlappingShapes.add(comp);
          }
        }
      }

      if (overlappingShapes.isNotEmpty) {
        // 슬라이스 대상 사각형 Rect 집합
        final slicedRectBounds = slicedRects.map((r) => r.toRect()).toList();

        // blocker(삼각형 등) 면제 판단:
        // 경로가 blocker bounding box 안으로 들어오는 포인트가 없으면 → 면제 (노출된 rect만 통과)
        // 포인트가 하나라도 있으면 → 삼각형 영역을 지나간 것 → 차단
        final realBlockers = overlappingShapes.where((blocker) {
          if (_parabolaPositionsByShape.containsKey(blocker)) return true;
          final blockerRect = blocker.toRect();

          // blocker가 슬라이스 대상 사각형과 아예 안 겹치면 → 항상 차단 (무관한 도형)
          final overlapsAnyRect = slicedRectBounds.any(
            (r) => r.overlaps(blockerRect),
          );
          if (!overlapsAnyRect) return true;

          // 경로 포인트가 blocker bounding box 안에 들어오는지 확인
          final pathEntersBlocker = judgePath.any(
            (p) => blockerRect.contains(Offset(p.x, p.y)),
          );

          // 선분 교차도 확인 (포인트는 밖에 있어도 선분이 bbox를 통과하는 경우)
          final lineEntersBlocker =
              !pathEntersBlocker &&
              (() {
                for (int i = 0; i < judgePath.length - 1; i++) {
                  if (gesture_geometry.lineIntersectsRect(
                    judgePath[i],
                    judgePath[i + 1],
                    blockerRect,
                  )) {
                    return true;
                  }
                }
                return false;
              })();

          final touchesBbox = pathEntersBlocker || lineEntersBlocker;

          // bounding box에 닿았으면 → 삼각형 영역 통과로 간주 → 차단
          // 닿지 않았으면 → 노출된 rect만 통과 → 면제
          return touchesBbox;
        }).toList();

        if (realBlockers.isNotEmpty) {
          debugPrint(
            '[SLICE BLOCKED] Path enters blocker bbox: ${realBlockers.map((c) => c.runtimeType)}',
          );
          _applyTouchPenalty(realBlockers);
          _resetPathState();
          return;
        }

        // 모든 blocker bounding box를 회피 → 슬라이스 허용
        debugPrint(
          '[SLICE ALLOWED] Path avoids all blocker bboxes: ${overlappingShapes.map((c) => c.runtimeType)}',
        );
      }

      if (slicedRects.isNotEmpty) {
        // 경로가 닿은 순서(traversal order)대로 정렬
        slicedRects.sort((a, b) {
          final hasMovingTarget = _parabolaPositionsByShape.isNotEmpty;
          final aPath = hasMovingTarget ? relativePathFor(a) : judgePath;
          final bPath = hasMovingTarget ? relativePathFor(b) : judgePath;
          return _firstContactIndex(
            a,
            aPath,
          ).compareTo(_firstContactIndex(b, bPath));
        });

        bool isIllegalSlice = false;
        bool stopSlicing = false;
        bool hitAnyExpected = false;

        for (final rect in slicedRects) {
          if (stopSlicing) break;

          if (rect.order == null) {
            rect.touchAtPoint(pathFor(rect));
            continue;
          }

          final expected = _getExpectedRect();

          if (expected == null || rect.order == expected.order) {
            // 올바른 순서의 사각형을 타격함
            rect.touchAtPoint(pathFor(rect));
            hitAnyExpected = true;
          } else {
            // 기대하지 않은 순서의 사각형을 타격함
            if (hitAnyExpected) {
              // 한 제스처 내에서 올바른 앞 번호 사각형을 쳤지만, 완전히 제거(카운트=0)되지 않아서
              // 뒤에 있는 번호로 차례가 넘어가지 않은 경우입니다.
              // 이 경우 뒤에 닿은 다른 번호의 사각형들은 슬라이스를 무시합니다. (페널티 없음)
              debugPrint(
                '[RECT ORDER] Ignored correctly-sequenced rect because expected rect is not yet destroyed. rect=${rect.order}, expected=${expected.order}',
              );
              stopSlicing = true;
            } else {
              // 처음부터 틀린 사각형을 타격 (예: 역방향) → 전체 차단 및 페널티 부여
              isIllegalSlice = true;
              break;
            }
          }
        }

        if (isIllegalSlice) {
          debugPrint('[RECT ORDER BLOCKED] Wrong order slice attempted');
          _applyTouchPenalty(slicedRects.cast<PositionComponent>());
        }
      }

      _resetPathState();
      return;
    }

    final touchedRects = children
        .whereType<RectangleShape>()
        .where((r) => _doesPathTouchComponent(r, pathFor(r)))
        .toList();

    if (touchedRects.isNotEmpty) {
      for (final rect in touchedRects) {
        rect.touchAtPoint(pathFor(rect));
      }
      _resetPathState();
      return;
    }

    // ─────────────────────────────
    // 원 판정 시작
    // ─────────────────────────────
    final area = _enclosurePathArea(judgePath);
    final meetsDefaultArea = area >= _defaultEnclosureArea;
    final enclosedTriangles = <TriangleShape>[];
    if (area > 0) {
      final defaultSize = TriangleShape.defaultSize;
      final defaultSizeArea = defaultSize.x * defaultSize.y;
      for (final triangle in children.whereType<TriangleShape>()) {
        if (triangle.isDark ||
            triangle.isRemoving ||
            triangle.wasRemovedByUser) {
          continue;
        }
        final sizeRatio = triangle.size.x * triangle.size.y / defaultSizeArea;
        final minArea = _defaultEnclosureArea * math.min(1.0, sizeRatio);
        final trianglePath = pathFor(triangle);
        final triangleArea = identical(trianglePath, judgePath)
            ? area
            : _enclosurePathArea(trianglePath);
        if (area >= minArea &&
            triangleArea >= minArea &&
            triangle.isFullyEnclosedByUserPath(trianglePath)) {
          enclosedTriangles.add(triangle);
        }
      }
    }

    if (!meetsDefaultArea && enclosedTriangles.isEmpty) {
      _applyOpenPathTouchPenalties(pathFor);
      _resetPathState();
      return;
    }

    final touchedOtherShapes = <PositionComponent>[];

    for (final comp in children.whereType<PositionComponent>()) {
      // D/DR로 완전히 숨겨진 도형은 감싸기 대상이나 방해물이 아니다.
      if (comp is BlinkAlphaTarget && comp.blinkAlpha <= 0) continue;

      if (comp is CircleShape ||
          comp is RectangleShape ||
          comp is PentagonShape ||
          comp is HexagonShape ||
          (comp is TriangleShape && comp.isDark)) {
        // An enclosed center already blocks the gesture. Only check edge
        // contact when the center is outside the loop.
        final contactPath = pathFor(comp);
        if (gesture_geometry.isPointInPolygon(
              comp.absoluteCenter,
              contactPath,
            ) ||
            _doesPathTouchComponent(comp, contactPath)) {
          touchedOtherShapes.add(comp);
        }
      }
    }

    // ─────────────────────────────
    // 패널티 처리
    // ─────────────────────────────
    if (touchedOtherShapes.isNotEmpty) {
      if (meetsDefaultArea) {
        _applyTouchPenalty(touchedOtherShapes);
      } else {
        // The smaller loop can target a triangle with the original touch penalties.
        _applyOpenPathTouchPenalties(pathFor);
      }
      _resetPathState();
      return;
    }

    if (enclosedTriangles.any((triangle) => triangle.order != null)) {
      int? expectedOrder;
      for (final triangle in children.whereType<TriangleShape>()) {
        final order = triangle.order;
        if (order == null ||
            triangle.isDark ||
            triangle.isRemoving ||
            triangle.wasRemovedByUser) {
          continue;
        }
        if (expectedOrder == null || order < expectedOrder) {
          expectedOrder = order;
        }
      }

      // Validate the whole gesture before damaging any enclosed triangle.
      for (final triangle in enclosedTriangles) {
        if (triangle.order != null && triangle.order != expectedOrder) {
          triangle.onForbiddenTouch?.call();
          _resetPathState();
          return;
        }
      }
    }

    for (final triangle in enclosedTriangles) {
      triangle.triggerDisappear();
    }

    _resetPathState();
  }

  @override
  void onDragUpdate(DragUpdateEvent event) {
    super.onDragUpdate(event);

    final p = event.canvasEndPosition;
    _dragLastPos = p;
    _appendDragPoint(p);
    _gestureDashes = null;
  }

  // ===========================================================================================================

  // ==== temporary functions ======================================================================================

  // [CHANGED] 도형별 정밀 히트판정으로 교체 (bounding box → 실제 형태)
  bool _doesPathTouchComponent(PositionComponent comp, List<Vector2> path) {
    if (comp is BlinkAlphaTarget && comp.blinkAlpha <= 0) return false;

    if (comp is TriangleShape) {
      // 삼각형: 기존 getTriangleVertices() 재사용 (월드 좌표)
      return gesture_geometry.doesPathTouchPolygon(
        comp.getTriangleVertices(),
        path,
      );
    }
    if (comp is CircleShape) {
      // 원: 중심 + 반지름으로 원 판정
      return gesture_geometry.doesPathTouchCircle(
        comp.absoluteCenter,
        comp.size.x * 0.48,
        path,
      );
    }
    if (comp is PentagonShape) {
      // 오각형: 월드 좌표 꼭짓점 5개 계산 후 폴리곤 판정
      return gesture_geometry.doesPathTouchPolygon(
        _getPentagonVertices(comp),
        path,
      );
    }
    if (comp is HexagonShape) {
      // 육각형: 월드 좌표 꼭짓점 6개 계산 후 폴리곤 판정
      return gesture_geometry.doesPathTouchPolygon(
        _getHexagonVertices(comp),
        path,
      );
    }
    if (comp is RectangleShape) {
      return gesture_geometry.doesPathTouchPolygon(
        comp.getWorldCorners(),
        path,
      );
    }
    return gesture_geometry.doesPathTouchRect(comp.toRect(), path);
  }

  // [NEW] 오각형 월드 꼭짓점 반환 (pentagon_shape.dart의 _buildPentagonPath와 동일한 공식)
  List<Vector2> _getPentagonVertices(PentagonShape comp) {
    // _visualPentagonCenter 오프셋 반영
    final localCenter = Vector2(
      comp.size.x / 2 - comp.size.x * 0.04,
      comp.size.y / 2 + comp.size.y * 0.04,
    );
    // 월드 좌표로 변환 (anchor = center이므로 position이 도형 중심)
    final topLeft = comp.position - comp.size / 2;
    final worldCenter = topLeft + localCenter;
    final radius = comp.size.x * 0.392;

    return List.generate(5, (i) {
      final a = (-90 + i * 72) * math.pi / 180;
      return worldCenter + Vector2(math.cos(a) * radius, math.sin(a) * radius);
    });
  }

  // [NEW] 육각형 월드 꼭짓점 반환 (hexagon_shape.dart의 _buildHexagonPath와 동일한 공식)
  List<Vector2> _getHexagonVertices(HexagonShape comp) {
    final worldCenter = comp.absoluteCenter;
    // inset = strokeWidth/2 + 10 = 3 + 10 = 13, radius = size.x/2 - 13
    final radius = comp.size.x / 2 - 13.0;
    const angleOffset = -math.pi / 30;

    return List.generate(6, (i) {
      final a = (math.pi / 3) * i + angleOffset;
      return worldCenter + Vector2(math.cos(a) * radius, math.sin(a) * radius);
    });
  }

  void pauseGame() {
    if (_missionResolved) return;
    debugPrint("blinkingMap:${blinkingMap.values}");
    if (overlays.isActive('howto') ||
        overlays.isActive('darkIntro') ||
        overlays.isActive('timerIntro') ||
        overlays.isActive('orderIntro')) {
      return;
    }
    if (overlays.isActive('pause')) return;

    if (!_missionResolved && remainingTime <= 0) {
      _timerEndedNotified = true;
      _isTimeOver = true; // "이미 끝난 상태"로 마킹
      _pendingResult = StageResult.fail; // resume 시 결과창 띄우기용
      _timerPaused = true;
    }

    // if (_missionResolved) {
    //   _timerEndedNotified = true;
    // }
    _isPausedGlobally = true;
    _timerPaused = true;
    // _timerEndedNotified = true;

    _pauseAllGameplayComponents();

    overlays.add('pause');
    AudioManager.instance.suspendBgm(BgmSuspendReason.pause);
  }

  // Freezes every shape/effect/behavior component in place — used both by
  // the manual pause overlay and by the aftermath overlay (fail/continue),
  // which otherwise leaves shapes moving/blinking behind the blurred dialog
  // since showAftermathScreen doesn't go through pauseGame()'s flow.
  void _pauseAllGameplayComponents() {
    _resetHexagonPinch();
    AudioManager.instance.stopLoopingSfx();

    for (final c in children.whereType<CircleShape>()) {
      c.isPaused = true;
    }
    for (final c in children.whereType<TriangleShape>()) {
      c.isPaused = true;
    }
    for (final c in children.whereType<RectangleShape>()) {
      c.isPaused = true;
    }
    for (final c in children.whereType<PentagonShape>()) {
      c.isPaused = true;
    }
    for (final c in children.whereType<HexagonShape>()) {
      c.isPaused = true;
    }
    for (final c in children.whereType<AttackExplosionEffect>()) {
      c.isPaused = true;
    }
    for (final c in children.whereType<EncircleSliceEffect>()) {
      c.isPaused = true;
    }
    for (final c in children.whereType<CircleDisappearEffect>()) {
      c.isPaused = true;
    }
    for (final c in children.whereType<HexagonBurstEffect>()) {
      c.isPaused = true;
    }
    for (final c in children.whereType<PentagonBurstEffect>()) {
      c.isPaused = true;
    }
    for (final c in children.whereType<FallingClippedPiece>()) {
      c.isPaused = true;
    }

    for (final b in blinkingMap.values) {
      debugPrint('Pausing ${b.shape}');
      b.isPaused = true;
    }

    for (final c in children.whereType<PositionComponent>()) {
      for (final e in c.children.whereType<Effect>()) {
        e.pause();
      }
    }

    for (final c in children.whereType<PositionComponent>()) {
      for (final o in c.children.whereType<OrbitingComponent>()) {
        o.pause();
      }
    }

    for (final c in children.whereType<PositionComponent>()) {
      for (final b in c.children.whereType<BounceMoveComponent>()) {
        b.isPaused = true;
      }
    }
  }

  void resumeGame() {
    debugPrint("resumed");

    // pause 상태 먼저 해제
    _isPausedGlobally = false;
    _timerPaused = true; // 결과창 뜰 동안 타이머는 멈춤 유지

    // pause UI 제거
    if (overlays.isActive('pause')) overlays.remove('pause');
    AudioManager.instance.resumeBgm(BgmSuspendReason.pause);

    if (_pendingResult == null && !_missionResolved && remainingTime <= 0) {
      _pendingResult = StageResult.fail;
    }

    for (final c in children.whereType<PositionComponent>()) {
      for (final e in c.children.whereType<Effect>()) {
        e.resume();
      }
    }

    for (final c in children.whereType<PositionComponent>()) {
      for (final o in c.children.whereType<OrbitingComponent>()) {
        o.resume();
      }
    }

    for (final c in children.whereType<PositionComponent>()) {
      for (final b in c.children.whereType<BounceMoveComponent>()) {
        b.isPaused = false;
      }
    }

    // 3️⃣ pending 결과 있으면 → 결과창 띄우고 return
    if (_pendingResult != null) {
      final result = _pendingResult!;
      _pendingResult = null;

      _missionResolved = false;

      final starRating = _calculateStarRating(result);
      Future.microtask(() {
        showAftermathScreen(
          result,
          starRating,
          _selectedStageIndex,
          _selectedMissionIndex,
        );
      });
      return;
    }

    // 4️⃣ 진짜 resume인 경우만 타이머/도형 재개
    _timerPaused = false;

    for (final c in children.whereType<CircleShape>()) {
      c.isPaused = false;
    }
    for (final c in children.whereType<TriangleShape>()) {
      c.isPaused = false;
    }
    for (final c in children.whereType<RectangleShape>()) {
      c.isPaused = false;
    }
    for (final c in children.whereType<PentagonShape>()) {
      c.isPaused = false;
    }
    for (final c in children.whereType<HexagonShape>()) {
      c.isPaused = false;
    }
    _resumeRemovalEffects();
    for (final b in blinkingMap.values) {
      b.isPaused = false;
    }
  }

  void _resumeRemovalEffects() {
    for (final c in children.whereType<AttackExplosionEffect>()) {
      c.isPaused = false;
    }
    for (final c in children.whereType<EncircleSliceEffect>()) {
      c.isPaused = false;
    }
    for (final c in children.whereType<CircleDisappearEffect>()) {
      c.isPaused = false;
    }
    for (final c in children.whereType<HexagonBurstEffect>()) {
      c.isPaused = false;
    }
    for (final c in children.whereType<PentagonBurstEffect>()) {
      c.isPaused = false;
    }
    for (final c in children.whereType<FallingClippedPiece>()) {
      c.isPaused = false;
    }
  }

  void _removeAftermathOverlay() {
    if (overlays.isActive('aftermath')) overlays.remove('aftermath');
  }

  void _removeHowToPlayOverlay() {
    if (overlays.isActive('howto')) overlays.remove('howto');
    final completer = _howToPlayCompleter;
    _howToPlayCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  /// Stage 1 Mission 1 intro. Returns false if the run was cancelled while waiting.
  Future<bool> _awaitHowToPlayIfNeeded(
    int stageIndex,
    int missionIndex,
    int runId,
  ) async {
    if (stageIndex != 0 || missionIndex != 1 || _isContinuing) {
      return true;
    }

    // 이번 세션에서 "다시 보지 않기"를 켰으면 건너뛴다. (앱 재시작 시엔 초기화되어 다시 표시)
    if (_tutorialHiddenThisSession) {
      return runId == _runToken;
    }

    _howToPlayCompleter = Completer<void>();
    overlays.add('howto');
    await _howToPlayCompleter!.future;
    _howToPlayCompleter = null;

    return runId == _runToken;
  }

  void _removeDarkIntroOverlay() {
    if (overlays.isActive('darkIntro')) overlays.remove('darkIntro');
    if (overlays.isActive('timerIntro')) overlays.remove('timerIntro');
    final completer = _darkIntroCompleter;
    _darkIntroCompleter = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  /// Stage 1 Mission 2 (black shapes) and Mission 6 (timer): intro before the
  /// mission starts, first time only (persisted).
  Future<bool> _awaitDarkIntroIfNeeded(
    int stageIndex,
    int missionIndex,
    int runId,
  ) async {
    if (stageIndex != 0 || _isContinuing) return true;
    final String overlay;
    if (missionIndex == 2) {
      overlay = 'darkIntro';
      _startIntroSeenKey = _darkIntroSeenKey;
    } else if (missionIndex == 6) {
      overlay = 'timerIntro';
      _startIntroSeenKey = _timerIntroSeenKey;
    } else {
      return true;
    }
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_startIntroSeenKey!) ?? false) return runId == _runToken;

    _darkIntroCompleter = Completer<void>();
    overlays.add(overlay);
    await _darkIntroCompleter!.future;
    _darkIntroCompleter = null;
    return runId == _runToken;
  }

  void _removeOrderIntroOverlay() {
    if (overlays.isActive('orderIntro')) overlays.remove('orderIntro');
    final completer = _orderIntroCompleter;
    _orderIntroCompleter = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  /// Stage 1 Mission 2: ordered-shapes intro, first time only (persisted).
  /// The game is frozen (timer included) until the intro is dismissed.
  Future<void> _awaitOrderIntroIfNeeded(
    int stageIndex,
    int missionIndex,
  ) async {
    if (stageIndex != 0 || missionIndex != 2 || !_hasOrder || _isContinuing) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_orderIntroSeenKey) ?? false) return;

    _isPausedGlobally = true;
    _timerPaused = true;
    _pauseAllGameplayComponents();
    _orderIntroCompleter = Completer<void>();
    overlays.add('orderIntro');
    await _orderIntroCompleter!.future;
    _orderIntroCompleter = null;
  }

  void handleOrderIntroContinue() {
    SharedPreferences.getInstance().then(
      (p) => p.setBool(_orderIntroSeenKey, true),
    );
    _removeOrderIntroOverlay();
    resumeGame();
  }

  void handleDarkIntroContinue() {
    final key = _startIntroSeenKey ?? _darkIntroSeenKey;
    SharedPreferences.getInstance().then((p) => p.setBool(key, true));
    _removeDarkIntroOverlay();
  }

  void handleHowToPlayContinue(bool dontShowAgain) {
    if (dontShowAgain) {
      _tutorialHiddenThisSession = true;
    }
    _removeHowToPlayOverlay();
  }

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

  Future<void> handleAftermathPlay() async {
    _removeAftermathOverlay();

    // 마지막 미션 여부는 "미션 개수"가 아니라 "실제 존재하는 최대 미션 번호"로 판단한다.
    // (미션 키가 비연속적이거나 보스 미션 등으로 개수 != 최대 번호일 수 있음)
    final missionKeys = _allStages[_selectedStageIndex].missions.keys.toList()
      ..sort();

    final maxMissionNo = missionKeys.isNotEmpty
        ? missionKeys.last
        : _selectedMissionIndex;

    final isLastMission = _selectedMissionIndex >= maxMissionNo;

    if (!isLastMission) {
      // 같은 스테이지의 다음(실제 존재하는) 미션으로 이동
      final nextMissionNo = missionKeys.firstWhere(
        (k) => k > _selectedMissionIndex,
        orElse: () => _selectedMissionIndex + 1,
      );
      _selectedMissionIndex = nextMissionNo;
      runStageWithAftermath(_selectedStageIndex, _selectedMissionIndex);
      return;
    }

    // 락 기능 -> 마지막 클리어스테이지 + 1
    // Special Stage는 일반 스테이지 진행도에 반영하지 않는다.
    final stageName = _allStages[_selectedStageIndex].name;
    final isSpecialStage = stageName.toLowerCase().contains('special');

    if (!isSpecialStage) {
      await StageLockService.completeStage(_selectedStageIndex + 1);
    }

    // 마지막 미션 — 스테이지 선택 화면으로 이동
    // 마지막 스테이지 여부는 인덱스로만 판단한다. (다음 스테이지에 미션 데이터가
    // 아직 없더라도, 실제 마지막 스테이지가 아니면 다음 스테이지를 띄워준다.)
    final nextStageIndex = _selectedStageIndex + 1;
    final hasNextStage = nextStageIndex < _allStages.length;

    // 다음 스테이지가 있으면 다음 스테이지를, 마지막 스테이지였다면 현재(마지막) 스테이지를 띄워준다.
    final targetStageIndex = hasNextStage
        ? nextStageIndex
        : _selectedStageIndex;

    rootNavigatorKey.currentContext!.go(
      '/stages',
      extra: StageRouteArgs(
        stages: stages,
        initialStageIndex: targetStageIndex,
      ),
    );
  }

  void handleAftermathMenu() {
    _removeAftermathOverlay();
    rootNavigatorKey.currentContext!.pop();
  }

  void handlePauseResume() => resumeGame();

  Future<void> handlePauseRetry() async {
    overlays.remove('pause');
    AudioManager.instance.resumeBgm(BgmSuspendReason.pause);
    await AnalyticsService.instance.logEvent('Pause_Restart_Clicked');

    _isPausedGlobally = false;
    _timerPaused = false;
    _pendingResult = null;
    _missionResolved = false;

    _isMissionRunning = false;
    _runToken++;

    runStageWithAftermath(_selectedStageIndex, _selectedMissionIndex);
  }

  void handlePauseMenu() {
    _removeAftermathOverlay();
    rootNavigatorKey.currentContext!.pop();
  }

  Path _buildGestureDashes() {
    final filteredPoints = gesture_geometry.filterDensePoints(
      _userPath,
      minDistance: 6,
    );
    final smoothedPoints = gesture_geometry.smoothPoints(
      filteredPoints,
      window: 2,
    );
    final source = _buildSmoothedPath(smoothedPoints);
    const double dashLength = 10;
    const double gapLength = 6;
    final dashes = Path();
    for (final metric in source.computeMetrics()) {
      double distance = 0.0;
      while (distance < metric.length) {
        final len = math.min(dashLength, metric.length - distance);
        dashes.addPath(
          metric.extractPath(distance, distance + len),
          Offset.zero,
        );
        distance += dashLength + gapLength;
      }
    }
    return dashes;
  }

  // ===== path smoothing helper =====
  Path _buildSmoothedPath(List<Vector2> points) {
    if (points.length < 3) {
      final p = Path();
      if (points.isNotEmpty) {
        p.moveTo(points.first.x, points.first.y);
        for (final pt in points.skip(1)) {
          p.lineTo(pt.x, pt.y);
        }
      }
      return p;
    }

    final path = Path();
    path.moveTo(points.first.x, points.first.y);

    for (int i = 1; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];

      final mid = Offset((p0.x + p1.x) / 2, (p0.y + p1.y) / 2);

      path.quadraticBezierTo(p0.x, p0.y, mid.dx, mid.dy);
    }

    path.lineTo(points.last.x, points.last.y);
    return path;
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

// Parsed S(start, end, seconds) size-change command (scales from size indices).
class _SizeChange {
  const _SizeChange({
    required this.startScale,
    required this.endScale,
    required this.seconds,
  });

  final double startScale;
  final double endScale;
  final double seconds;
}
