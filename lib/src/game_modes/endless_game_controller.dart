import 'dart:math' as math;
import 'package:figureout/src/services/sheet_service.dart';

/// 무한모드 난이도 곡선 및 도형 동적 생성 엔진
///
/// 스폰 속도는 지수로 증가하고(체감상 꾸준한 상승), 새 기믹이 열릴 때마다
/// 잠깐 숨을 고른다. 60초 ≈ 1개/초, 180초 ≈ 3.5개/초에서 사실상 벽이 된다.
class EndlessGameController {
  EndlessGameController({math.Random? random})
    : _random = random ?? math.Random();

  final math.Random _random;

  static const double baseRate = 0.5; // 0초 시점 초당 도형 수
  static const double rateGrowth = 0.0108; // rate(180) ≈ 3.5

  // 기믹 해금 시점(초)
  static const double darkUnlock = 10;
  static const double rotateUnlock = 25;
  static const double blinkUnlock = 40;
  static const double parabolaUnlock = 55;
  static const double orderUnlock = 75;
  static const double wallStart = 150;
  static const List<double> unlockTimes = [
    darkUnlock,
    rotateUnlock,
    blinkUnlock,
    parabolaUnlock,
    orderUnlock,
    wallStart,
  ];
  static const double breatherSeconds = 4;
  static const double breatherFactor = 0.6;

  static const List<String> _linearMoves = [
    'Z(0,60,1.5)',
    'Z(60,0,1.5)',
    'Z(50,50,1.8)',
    'B(0,70,1.5)',
    'B(70,0,1.5)',
    'B(60,-60,1.5)',
  ];
  static const List<String> _rotateMoves = ['C(50,1.5)', 'CC(50,1.5)'];

  /// 경과 시간에 따른 초당 스폰 수 (숨 고르기 포함)
  double spawnRate(double t) {
    final rate = baseRate * math.exp(rateGrowth * t);
    final inBreather = unlockTimes.any(
      (u) => t >= u && t < u + breatherSeconds,
    );
    return inBreather ? rate * breatherFactor : rate;
  }

  /// 일반 도형 공격 타이머 범위(초): 0초 4~7초 → 180초 이후 1.5~3.5초로 점점 짧아짐
  (double, double) attackWindow(double t) {
    final f = (t / 180).clamp(0.0, 1.0);
    return (4.0 - 2.5 * f, 7.0 - 3.5 * f);
  }

  /// 한 번에 스폰할 도형 개수
  int getBurstCount(double t) {
    if (t >= orderUnlock) return _random.nextInt(3) + 1; // 1~3
    if (t >= rotateUnlock) return _random.nextDouble() < 0.4 ? 2 : 1;
    return 1;
  }

  /// 다음 스폰까지 대기 시간(초)
  double getSpawnInterval(double t, int burstCount) =>
      burstCount / spawnRate(t);

  /// 포물선 무리를 보낼지 (해금 후 스폰 틱의 15%)
  bool shouldSpawnParabolaVolley(double t) =>
      t >= parabolaUnlock && _random.nextDouble() < 0.15;

  String _pickShape(double t) {
    // 원 40, 사각형 25, 육각형 14, 오각형 13, 삼각형 8 (해금 전 도형은 제외)
    final pool = <String, int>{
      'Circle': 40,
      'Rectangle': 25,
      'Hexagon': 14,
      if (t >= rotateUnlock) 'Pentagon': 13,
      if (t >= blinkUnlock) 'Triangle': 8,
    };
    var roll = _random.nextInt(pool.values.reduce((a, b) => a + b));
    for (final e in pool.entries) {
      if (roll < e.value) return e.key;
      roll -= e.value;
    }
    return 'Circle';
  }

  int _maxEnergy(double t) =>
      t >= orderUnlock ? 4 : (t >= rotateUnlock ? 3 : 2);

  double _darkChance(double t) {
    if (t < darkUnlock) return 0;
    if (t < wallStart) return 0.10;
    return math.min(0.25, 0.10 + (t - wallStart) / 30 * 0.15);
  }

  String _shapeString(String shapeName) {
    if (shapeName == 'Rectangle') {
      const sizes = ['64:64', '50:90', '90:50', '40:80'];
      return 'Rectangle${sizes[_random.nextInt(sizes.length)]}/${_random.nextInt(180)}';
    }
    // 크기 인덱스 3~5 (4 = 기본 크기)
    return '$shapeName${3 + _random.nextInt(3)}';
  }

  /// 무작위 EnemyData 생성 (경과 시간 t 기반)
  EnemyData generateRandomEnemy(double t, int missionIndex) {
    final isDark = _random.nextDouble() < _darkChance(t);
    final shapeName = _pickShape(t);

    int energy = -1;
    if (!isDark) {
      energy = shapeName == 'Triangle' ? 1 : _random.nextInt(_maxEnergy(t)) + 1;
    }

    final posX = _random.nextInt(281) - 140;
    final posY = _random.nextInt(521) - 260;

    final moves = <String>[];
    if (t >= darkUnlock && _random.nextDouble() < 0.4) {
      final pool = t >= rotateUnlock
          ? [..._linearMoves, ..._rotateMoves]
          : _linearMoves;
      moves.add(pool[_random.nextInt(pool.length)]);
    }

    bool isBlinking = false;
    // orderUnlock(75초) 전에는 움직이는 도형은 깜빡이지 않음
    final canBlink = t >= blinkUnlock && (moves.isEmpty || t >= orderUnlock);
    if (canBlink && _random.nextDouble() < 0.25) {
      switch (_random.nextInt(3)) {
        case 0:
          isBlinking = true;
        case 1:
          moves.add('D(1.5,1)');
        default:
          moves.add('DR(1.5,1)');
      }
    }

    int? order;
    if (!isDark && t >= orderUnlock && _random.nextDouble() < 0.3) {
      order = _random.nextInt(3) + 1;
    }

    // 공격 시간: 검은 도형은 0.5~3초 동안 머묾. 나머지는 attackWindow(t) 범위에서 무작위
    // (길고 짧은 타이머가 섞임), 오각형은 누르는 시간만큼 HP를 더함.
    final double attack;
    if (isDark) {
      attack = 0.5 + _random.nextDouble() * 2.5;
    } else {
      final (minSec, maxSec) = attackWindow(t);
      final window = minSec + _random.nextDouble() * (maxSec - minSec);
      attack = shapeName == 'Pentagon' ? energy + window * 0.5 : window;
    }

    return EnemyData(
      command: 'e',
      shape: _shapeString(shapeName),
      movement: moves.join('\n'),
      position: '($posX,$posY)',
      mission: missionIndex,
      energy: energy,
      darkYN: isDark,
      isBlinking: isBlinking,
      attackSeconds: double.parse(attack.toStringAsFixed(1)),
      attackDamage: 1.0,
      order: order,
    );
  }

  /// 화면 아래/위 또는 좌우에서 발사되는 포물선 무리(3~4개, 0.3초 간격).
  /// 놓친 일반 도형은 화면을 벗어날 때 1초 차감, 공격 타이머는 없음.
  List<EnemyData> generateParabolaVolley(double t, int missionIndex) {
    final count = 3 + _random.nextInt(2);
    final kind = _random.nextInt(4);
    return List.generate(count, (i) {
      final isDark = _random.nextDouble() < _darkChance(t);
      final wait = i == 0 ? '' : 'Wait ${(i * 0.3).toStringAsFixed(1)}\n';
      final String position;
      final String move;
      switch (kind) {
        case 0: // 아래에서 위로
          position = '(${_random.nextInt(201) - 100},-490)';
          move = 'P(${_random.nextInt(81) - 40},840,680)';
        case 1: // 위에서 아래로
          position = '(${_random.nextInt(201) - 100},670)';
          move = 'P(${_random.nextInt(81) - 40},-840,-680)';
        case 2: // 왼쪽에서
          position = '(-300,${_random.nextInt(201) - 50})';
          move = 'PX(640,-100,680)';
        default: // 오른쪽에서
          position = '(300,${_random.nextInt(201) - 50})';
          move = 'PX(-640,-100,-680)';
      }
      final shape = _random.nextBool()
          ? 'Rectangle64:64/${_random.nextInt(180)}'
          : 'Circle4';
      return EnemyData(
        command: 'e',
        shape: shape,
        movement: '$wait$move',
        position: position,
        mission: missionIndex,
        energy: isDark ? -1 : 1,
        darkYN: isDark,
        attackDamage: 1.0,
        offscreenExitPenalty: isDark ? null : 1.0,
      );
    });
  }
}
