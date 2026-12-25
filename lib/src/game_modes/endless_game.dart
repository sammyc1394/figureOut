import 'package:flame/components.dart';
import 'package:flutter/foundation.dart';

import '../components/user_removable.dart';
import '../services/audio_manager.dart';
import 'endless_game_controller.dart';
import 'one_second_game.dart';

/// 무한모드 전용 FlameGame 엔진
class EndlessOneSecondGame extends OneSecondGame {
  final void Function(double survivedTime) onGameOver;
  final EndlessGameController controller = EndlessGameController();
  final ValueNotifier<double> survivedTimeNotifier = ValueNotifier(0.0);

  bool _isEndlessActive = false;
  static const int _maxAliveShapes = 30;

  EndlessOneSecondGame({
    required super.navigatorContext,
    required this.onGameOver,
  }) : super(stages: [], stageIndex: 0, missionIndex: 0);

  @override
  Future<void> onLoad() async {
    await super.onLoad();
    if (!navigatorContext.mounted) return;
    startEndlessMode();
  }

  void startEndlessMode() {
    elapsedGameTime = 0.0;
    survivedTimeNotifier.value = 0.0;
    _isEndlessActive = true;

    // 60초 남은체력 타이머 세팅 & 1초 단위 레코드 텍스트 설정
    initialMaxTime = 60.0;
    currentMissionTime = 60.0;
    remainingTime = 60.0;

    timerBar.totalTime = 60.0;
    timerBar.isCountUpMode = true;
    timerBar.updateTime(60.0, record: 0.0);

    _startEndlessSpawnLoop();
  }

  void _startEndlessSpawnLoop() async {
    while (_isEndlessActive && !isPausedGlobally) {
      if (currentMissionTime <= 0) {
        showTimeOverResult();
        break;
      }

      final burstCount = controller.getBurstCount(elapsedGameTime);
      // 성능 보호: 화면 도형이 상한이면 이번 틱은 건너뜀 (타임아웃 페널티는 계속 쌓임)
      final aliveShapes = children.whereType<UserRemovable>().length;
      if (aliveShapes < _maxAliveShapes) {
        final enemies = controller.shouldSpawnParabolaVolley(elapsedGameTime)
            ? controller.generateParabolaVolley(elapsedGameTime, 1)
            : List.generate(
                burstCount,
                (_) => controller.generateRandomEnemy(elapsedGameTime, 1),
              );
        for (final enemy in enemies) {
          // 스토리 모드와 같은 시트 좌표계 사용 (포물선 발사 위치 등)
          final prepared = buildPreparedEnemy(
            enemy: enemy,
            flipY: flipY,
            toPlayArea: toPlayArea,
            checkBehavior: checkBehavior,
          );

          if (prepared != null) {
            await spawnPreparedEnemy(prepared, {}, {}, runId: 0);
          }
        }
      }

      final interval = controller.getSpawnInterval(elapsedGameTime, burstCount);
      await Future.delayed(Duration(milliseconds: (interval * 1000).toInt()));
    }
  }

  @override
  void update(double dt) {
    super.update(dt);
    if (_isEndlessActive) {
      elapsedGameTime += dt;
      // The countdown itself is ticked by OneSecondGame.update; ticking it here too drained 2s per second.
      if (currentMissionTime > 60.0) {
        currentMissionTime = 60.0;
      }
      survivedTimeNotifier.value = elapsedGameTime;
      updateTimerUI();

      // BGM tempo follows remaining time: >30s calm, 15-30s medium, <=15s urgent.
      AudioManager.instance.setEndlessTier(
        currentMissionTime > 30 ? 0 : (currentMissionTime > 15 ? 1 : 2),
      );

      if (currentMissionTime <= 0) {
        showTimeOverResult();
      }
    }
  }

  @override
  void showTimeOverResult() {
    if (!_isEndlessActive) return;
    _isEndlessActive = false;
    currentMissionTime = 0;
    updateTimerUI();
    onGameOver(elapsedGameTime);
  }

  /// 도형 성공 처치 시 시간 보상 (+1.0초)
  @override
  void addTimeReward(double seconds) {
    if (currentMissionTime <= 0) return;
    currentMissionTime += seconds;
    remainingTime = currentMissionTime;
    updateTimerUI();
  }

  void restartEndlessGame() {
    overlays.remove('endless_aftermath');
    overlays.remove('pause');
    AudioManager.instance.resumeBgm(BgmSuspendReason.pause);
    removeAll(
      children.where(
        (c) =>
            c is PositionComponent &&
            c != screenArea &&
            c != playArea &&
            c != timerBar &&
            c != pauseButton &&
            c != refreshButton,
      ),
    );
    _isEndlessActive = false;
    resetGameState();
    startEndlessMode();
  }
}
