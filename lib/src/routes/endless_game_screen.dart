import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../config/config.dart';
import '../config/theme_mode_scope.dart';
import '../game_modes/endless_game.dart';
import '../services/audio_manager.dart';
import '../services/leaderboard_service.dart';
import '../services/play_time_tracker.dart';
import 'endless_result_overlay.dart';
import 'main_game_screen.dart';
import 'paused_screen.dart';

class EndlessGameScreen extends StatefulWidget {
  const EndlessGameScreen({super.key});

  @override
  State<EndlessGameScreen> createState() => _EndlessGameScreenState();
}

class _EndlessGameScreenState extends State<EndlessGameScreen>
    with WidgetsBindingObserver {
  late EndlessOneSecondGame endlessGame;
  bool _initialized = false;
  double _finalScore = 0.0;
  bool _isHighScore = false;
  String _userNickname = '익명';
  final _playTimeTracker = PlayTimeTracker();
  late final int _bgmToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _playTimeTracker.start();
    _bgmToken = AudioManager.instance.playEndlessBgm();
    _initGame();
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

  Future<void> _initGame() async {
    _userNickname = await LeaderboardService.getOrCreateNickname();
    if (!mounted) return;
    endlessGame = EndlessOneSecondGame(
      navigatorContext: context,
      onGameOver: _handleGameOver,
    );
    setState(() => _initialized = true);
  }

  int? _playerRank;

  Future<void> _handleGameOver(double survivedTime) async {
    final isNewHigh = await LeaderboardService.saveScore(survivedTime);
    final board = await LeaderboardService.fetchTopScores();
    final nickname = await LeaderboardService.getOrCreateNickname();
    if (mounted) {
      setState(() {
        _finalScore = survivedTime;
        _isHighScore = isNewHigh;
        _playerRank = board.rank;
        _userNickname = nickname;
      });
      endlessGame.overlays.add('endless_aftermath');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ThemeModeScope.of(context);

    if (!_initialized) {
      return Scaffold(
        backgroundColor: Color(isDarkMode ? darkBgColor : bgColor),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/stages');
          }
        }
      },
      child: ColoredBox(
        color: Color(isDarkMode ? darkBgColor : bgColor),
        child: Stack(
          children: [
            Listener(
              onPointerDown: endlessGame.onHexagonPointerDown,
              onPointerMove: endlessGame.onHexagonPointerMove,
              onPointerUp: endlessGame.onHexagonPointerEnd,
              onPointerCancel: endlessGame.onHexagonPointerEnd,
              child: GameWidget(
                game: endlessGame,
                overlayBuilderMap: {
                  'pause': (context, game) {
                    return PauseOverlayWidget(
                      onResume: endlessGame.handlePauseResume,
                      onRetry: endlessGame.restartEndlessGame,
                      onMenu: () {
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.go('/stages');
                        }
                      },
                    );
                  },
                  'endless_aftermath': (context, game) {
                    return EndlessResultOverlay(
                      score: _finalScore,
                      rank: _playerRank,
                      isHighScore: _isHighScore,
                      nickname: _userNickname,
                      onRetry: endlessGame.restartEndlessGame,
                      onMenu: () {
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.go('/stages');
                        }
                      },
                    );
                  },
                },
                backgroundBuilder: (context) => ColoredBox(
                  color: Color(isDarkMode ? darkBgColor : bgColor),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
            Positioned(
              top: 51,
              right: 0,
              child: ShapeCounterOverlay(
                notifier: endlessGame.shapeCountNotifier,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
