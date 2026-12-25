part of 'one_second_game.dart';

extension _MissionResult on OneSecondGame {
  Future<void> _markMissionCleared(int stageIndex, int missionNo) async {
    final prefs = await SharedPreferences.getInstance();

    final key = 'stage_${stageIndex}_mission_${missionNo}_cleared';

    debugPrint("SAVE KEY: $key");

    await prefs.setBool(
      'stage_${stageIndex}_mission_${missionNo}_cleared',
      true,
    );
  }

  int _calculateStarRating(StageResult stgResult) {
    return 3;
  }

  Future<void> _showAftermathScreen(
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

  void _removeAftermathOverlay() {
    if (overlays.isActive('aftermath')) overlays.remove('aftermath');
  }

  Future<void> _handleAftermathPlay() async {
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
}
