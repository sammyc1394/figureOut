import '../services/heart_service.dart';
import 'package:figureout/src/services/logger_service.dart';

import 'package:figureout/src/game_modes/one_second_game.dart';
import 'package:figureout/src/routes/aftermath_screen.dart';
import 'package:figureout/src/routes/tutorial_demos.dart';
import 'package:figureout/src/routes/tutorial_intro_overlay.dart';
import 'package:figureout/src/routes/how_to_play_overlay.dart';
import 'package:figureout/src/routes/paused_screen.dart';
import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/services/analytics_service.dart';
import 'package:figureout/src/services/sheet_service.dart';
import '../services/ad_manager.dart';
import '../services/audio_manager.dart';
import '../services/play_time_tracker.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';

class MainGameScreen extends StatefulWidget {
  final List<StageData> stages;
  final int stageIndex;
  final int missionIndex;

  const MainGameScreen({
    super.key,
    required this.stages,
    required this.stageIndex,
    required this.missionIndex,
  });

  @override
  State<MainGameScreen> createState() => _MainGameScreenState();
}

class _MainGameScreenState extends State<MainGameScreen> with WidgetsBindingObserver {
  bool _initialized = false;
  late OneSecondGame oneSec;
  final _playTimeTracker = PlayTimeTracker();
  late final int _bgmToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _playTimeTracker.start();
    _bgmToken = AudioManager.instance.playStageBgm(widget.stageIndex);
    _decreaseHeartOnStart();

    _runAnalytics();

    oneSec = OneSecondGame(
      navigatorContext: context,
      stages: widget.stages,
      stageIndex: widget.stageIndex,
      missionIndex: widget.missionIndex,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _playTimeTracker.resume();
    } else {
      _playTimeTracker.pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playTimeTracker.stopAndPersist();
    AudioManager.instance.releaseStageBgm(_bgmToken);
    super.dispose();
  }

  Future<void> _runAnalytics() async {
    LoggerService.instance.appLog(
      'main_game_screen',
      "[ANALYTICS] running analytics - stage start",
    );

    await AnalyticsService.instance.logEvent(
      'stage_start',
      properties: {
        'stage_id': widget.stageIndex + 1,
        'mission_id': widget.missionIndex + 1,
      },
    );
  }

  /// 이어하기 전에 리워드 광고를 보여준다.
  void _continueAfterAd(OneSecondGame g) {
    if (!g.canContinueAfterFailure) return;
    if (g.hasEarnedContinueReward) {
      g.handleAftermathContinue();
      return;
    }
    bool rewardEarned = false;
    bool closed = false;
    bool continued = false;
    void continueIfEarnedAndClosed() {
      if (!mounted || !rewardEarned || !closed || continued) return;
      continued = true;
      g.handleAftermathContinue();
    }
    AdManager.instance.showRewardedAd(
      onUserEarnedReward: () {
        rewardEarned = true;
        continueIfEarnedAndClosed();
      },
      onAdClosed: () {
        closed = true;
        continueIfEarnedAndClosed();
      },
      // Unavailable/failed ads leave the existing continue overlay in place.
    );
  }

  Future<void> _decreaseHeartOnStart() async {
    final prefs = await SharedPreferences.getInstance();
    int currentHearts = (prefs.getInt(HeartService.heartsKey) ?? maxHearts).clamp(0, maxHearts);

    if (currentHearts > 0) {
      currentHearts -= 1;
      await prefs.setInt(HeartService.heartsKey, currentHearts);

      // 하트 타이머가 없으면 시작
      if (currentHearts < maxHearts) {
        final nextHeartTime = prefs.getInt(HeartService.nextHeartKey);
        if (nextHeartTime == null) {
          await prefs.setInt(
            HeartService.nextHeartKey,
            DateTime.now().millisecondsSinceEpoch + heartRefillIntervalSec * 1000,
          );
        }
      }
    }

    setState(() => _initialized = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_initialized) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final isDarkMode = ThemeModeScope.of(context);

    return PopScope(
      canPop: false,
      child: ColoredBox(
        color: Color(isDarkMode ? darkBgColor : bgColor),
        child: Stack(
          children: [
            Listener(
              onPointerDown: oneSec.onHexagonPointerDown,
              onPointerMove: oneSec.onHexagonPointerMove,
              onPointerUp: oneSec.onHexagonPointerEnd,
              onPointerCancel: oneSec.onHexagonPointerEnd,
              child: GameWidget(
                game: oneSec,
                overlayBuilderMap: {
                  'howto': (context, game) {
                    final g = game as OneSecondGame;
                    return HowToPlayOverlay(
                      onContinue: g.handleHowToPlayContinue,
                    );
                  },
                  'darkIntro': (context, game) {
                    final g = game as OneSecondGame;
                    return TutorialIntroOverlay(
                      demos: darkDemos(),
                      onContinue: g.handleDarkIntroContinue,
                    );
                  },
                  'timerIntro': (context, game) {
                    final g = game as OneSecondGame;
                    return TutorialIntroOverlay(
                      demos: timerDemos(),
                      onContinue: g.handleDarkIntroContinue,
                    );
                  },
                  'orderIntro': (context, game) {
                    final g = game as OneSecondGame;
                    return TutorialIntroOverlay(
                      demos: orderDemos(),
                      onContinue: g.handleOrderIntroContinue,
                    );
                  },
                  'pause': (context, game) {
                    final g = game as OneSecondGame;
                    return PauseOverlayWidget(
                      onResume: g.handlePauseResume,
                      onRetry: g.handlePauseRetry,
                      onMenu: g.handlePauseMenu,
                    );
                  },
                  'aftermath': (context, game) {
                    final g = game as OneSecondGame;
                    return AftermathOverlayWidget(
                      result: g.currentAftermathResult!,
                      starCount: g.currentAftermathStars,
                      stgIndex: g.currentAftermathStgIndex,
                      msnIndex: g.currentAftermathMsnIndex,
                      onContinue: () => _continueAfterAd(g),
                      onRetry: g.handleAftermathRetry,
                      onPlay: g.handleAftermathPlay,
                      onMenu: g.handleAftermathMenu,
                    );
                  },
                },
                backgroundBuilder: (context) => Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: Color(isDarkMode ? darkBgColor : bgColor)),
                    Opacity(
                      opacity: 0.15,
                      child: ColorFiltered(
                        colorFilter: const ColorFilter.matrix([
                          -1,  0,  0, 0, 255,
                           0, -1,  0, 0, 255,
                           0,  0, -1, 0, 255,
                           0,  0,  0, 1,   0,
                        ]),
                        child: Image.asset(
                          grainTexture,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 51,
              right: 0,
              child: ShapeCounterOverlay(notifier: oneSec.shapeCountNotifier),
            ),
          ],
        ),
      ),
    );
  }
}

class ShapeCounterOverlay extends StatelessWidget {
  final ValueNotifier<Map<String, int>> notifier;

  const ShapeCounterOverlay({super.key, required this.notifier});

  // 오른쪽에서부터 Circle이 오도록 (Figma: 삼각형 - 원 순서)
  static const _shapeOrder = ['Triangle', 'Rectangle', 'Hexagon', 'Pentagon', 'Circle'];
  static const _shapeSvg = {
    'Circle': 'assets/Circle_basic.svg',
    'Pentagon': 'assets/Pentagon_basic.svg',
    'Hexagon': 'assets/Hexagon_basic.svg',
    'Rectangle': 'assets/Rectangle_basic.svg',
    'Triangle': 'assets/Triangle_basic.svg',
  };

  // 측정값으로 보정한 숫자의 세로 위치 (Alignment.y)
  static const _textDy = {
    'Triangle': 5.5,
    'Rectangle': 2.0,
    'Pentagon': 2.7,
    'Circle': 1.7,
    'Hexagon': 0.7,
  };

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<Map<String, int>>(
        valueListenable: notifier,
        builder: (context, counts, _) {
          final items = _shapeOrder
              .where((s) => (counts[s] ?? 0) > 0)
              .toList();

          if (items.isEmpty) return const SizedBox.shrink();

          return Padding(
            padding: const EdgeInsets.only(right: 22),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  _ShapeCountItem(
                    svgPath: _shapeSvg[items[i]]!,
                    count: counts[items[i]]!,
                    textDy: _textDy[items[i]] ?? 0,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 도형 안에 남은 개수를 보여준다.
class _ShapeCountItem extends StatelessWidget {
  final String svgPath;
  final int count;
  final double textDy;

  const _ShapeCountItem({
    required this.svgPath,
    required this.count,
    this.textDy = 0,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 31,
      height: 31,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SvgPicture.asset(svgPath, width: 31, height: 31),
          Center(
            // 폰트 글리프가 위로 치우쳐 보이는 만큼 도형별로 아래(pt)로 보정
            child: Transform.translate(
              offset: Offset(0, textDy),
              child: Text(
                '$count',
                style: const TextStyle(
                  fontFamily: 'Gaegu',
                  fontSize: 23,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFFE4E0D3),
                  decoration: TextDecoration.none,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
