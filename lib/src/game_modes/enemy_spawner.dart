part of 'one_second_game.dart';

extension _EnemySpawner on OneSecondGame {
  PreparedEnemy? _buildPreparedEnemy({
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

  Future<void> _spawnPreparedEnemy(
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

  bool _isDarkShape(Component c) {
    if (c is CircleShape) return c.isDark;
    if (c is RectangleShape) return c.isDark;
    if (c is PentagonShape) return c.isDark;
    if (c is TriangleShape) return c.isDark;
    if (c is HexagonShape) return c.isDark;
    return false;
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
