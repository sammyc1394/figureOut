part of 'one_second_game.dart';

extension _MissionTimer on OneSecondGame {
  void _applyTimePenalty(double seconds) {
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

  void _startMissionTimer(double seconds) {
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

  void _advanceTimer(double dt) {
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
}
