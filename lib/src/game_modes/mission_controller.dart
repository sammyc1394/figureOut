part of 'one_second_game.dart';

extension _MissionController on OneSecondGame {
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
  Future<void> _runStageWithAftermath(int stageIndex, int missionIndex) async {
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

  Future<StageResult> _finishCurrentWave(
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

  Future<StageResult> _waitUntilMissionCleared(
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

  Future<void> _onRefresh() async {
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

      await SheetStore.instance.refresh();
      final newStages = SheetStore.instance.forMission(
        _allStages,
        _selectedStageIndex,
        _selectedMissionIndex,
      );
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
}
