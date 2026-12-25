part of 'one_second_game.dart';

extension _GamePause on OneSecondGame {
  void _pauseGame() {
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

  void _resumeGame() {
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

  Future<void> _handlePauseRetry() async {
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
}
