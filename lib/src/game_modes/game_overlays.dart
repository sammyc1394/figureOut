part of 'one_second_game.dart';

extension _GameOverlays on OneSecondGame {
  static const _darkIntroSeenKey = 'dark_intro_seen';
  // timer intro (stage 1 mission 6) shares the start-intro completer
  static const _timerIntroSeenKey = 'timer_intro_seen';

  static const _orderIntroSeenKey = 'order_intro_seen';
  // "다시 보지 않기": 앱 실행(세션) 동안만 유지되는 플래그. 앱 재시작 시 초기화되어 다시 표시된다.
  static bool _tutorialHiddenThisSession = false;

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

  void _handleOrderIntroContinue() {
    SharedPreferences.getInstance().then(
      (p) => p.setBool(_orderIntroSeenKey, true),
    );
    _removeOrderIntroOverlay();
    resumeGame();
  }

  void _handleDarkIntroContinue() {
    final key = _startIntroSeenKey ?? _darkIntroSeenKey;
    SharedPreferences.getInstance().then((p) => p.setBool(key, true));
    _removeDarkIntroOverlay();
  }

  void _handleHowToPlayContinue(bool dontShowAgain) {
    if (dontShowAgain) {
      _tutorialHiddenThisSession = true;
    }
    _removeHowToPlayOverlay();
  }
}
