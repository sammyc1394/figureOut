part of 'one_second_game.dart';

/// Uses game time, so popups, backgrounding, and ads do not count toward rewind.
class _MissionRewind {
  static const seconds = 5.0;
  static const _sampleInterval = 0.05;

  double elapsed = 0;
  int nextRow = 0;
  double? waitUntil;
  Completer<void>? _wait;
  final deltas = <double>[];
  final frames = <_RewindFrame>[];
  final actors = <PositionComponent, _RewindActor>{};
  final random = math.Random();

  Future<void> wait(double duration) {
    if (duration <= 0) return Future<void>.value();
    waitUntil = elapsed + duration;
    return (_wait = Completer<void>()).future;
  }

  void finishWait() {
    final wait = _wait;
    _wait = null;
    waitUntil = null;
    wait?.complete();
  }

  void record(
    Iterable<Component> components,
    BlinkingBehaviorComponent? Function(PositionComponent) blinkFor,
  ) {
    actors.removeWhere(
      (shape, _) =>
          shape.parent == null ||
          shape.isRemoving ||
          (shape is UserRemovable && (shape as UserRemovable).wasRemovedByUser),
    );
    if (frames.isNotEmpty && elapsed - frames.last.time < _sampleInterval) {
      return;
    }
    frames.add(
      _RewindFrame(
        time: elapsed,
        tick: deltas.length,
        row: nextRow,
        waitRemaining: math.max(0.0, (waitUntil ?? elapsed) - elapsed),
        shapes: [
          for (final entry in actors.entries)
            if (entry.key.isMounted)
              _RewindShape.capture(entry.key, entry.value, blinkFor(entry.key)),
        ],
        effects: [
          for (final component in components)
            if (component.isMounted && !component.isRemoving)
              ...switch (component) {
                AttackExplosionEffect e => [e.rewindSnapshot()],
                EncircleSliceEffect e => [e.rewindSnapshot()],
                CircleDisappearEffect e => [e.rewindSnapshot()],
                FallingClippedPiece e => [e.rewindSnapshot()],
                _ => <PositionComponent Function()>[],
              },
        ],
      ),
    );
  }

  _RewindFrame? target() {
    if (elapsed < seconds) return null;
    final targetTime = elapsed - seconds;
    return frames.lastWhere((frame) => frame.time <= targetTime);
  }

  void resumeAt(_RewindFrame frame) {
    frames.removeWhere((entry) => entry.tick > frame.tick);
    deltas.removeRange(frame.tick, deltas.length);
    elapsed = frame.time;
    nextRow = frame.row;
    waitUntil = elapsed + frame.waitRemaining;
    actors.clear();
  }
}

class _RewindActor {
  _RewindActor({
    required this.row,
    required this.spawnTick,
    required this.seed,
  });

  final int row;
  final int spawnTick;
  final int seed;
  final holdChanges = <({int tick, bool held})>[];
  bool _held = false;

  void recordHold(int tick, bool held) {
    if (_held == held) return;
    _held = held;
    holdChanges.add((tick: tick, held: held));
  }

  void releaseAt(int tick) {
    holdChanges.removeWhere((change) => change.tick >= tick);
    _held = holdChanges.isNotEmpty && holdChanges.last.held;
    recordHold(tick, false);
  }
}

class _RewindRestoration {
  _RewindRestoration(this.saved, this.enemy, this.shape);

  final _RewindShape saved;
  final PreparedEnemy enemy;
  final PositionComponent shape;
  int _holdIndex = 0;
  bool _held = false;

  bool get needsMovementReplay =>
      enemy.behavior != null ||
      enemy.isBlinking ||
      enemy.sizeChangeTarget != null;

  void advance(double dt, int tick, BlinkingBehaviorComponent? blink) {
    final changes = saved.actor.holdChanges;
    while (_holdIndex < changes.length && changes[_holdIndex].tick <= tick) {
      _held = changes[_holdIndex++].held;
    }
    final attack = shape as AttackTimerGate;
    attack.isPaused = false;
    ParabolaMotion.of(shape)?.held = _held;
    for (final child in shape.children) {
      if (child is Effect) {
        if (_held) continue;
        child.resume();
        child.update(dt);
      } else if (child is ShapeTimerComponent ||
          child is ParabolaMotion ||
          child is BounceMoveComponent ||
          child is OrbitingComponent) {
        child.update(dt);
      }
    }
    if (blink != null && !_held) {
      blink.isPaused = false;
      blink.update(dt);
      blink.isPaused = true;
    }
    attack.isPaused = true;
  }
}

class _RewindFrame {
  const _RewindFrame({
    required this.time,
    required this.tick,
    required this.row,
    required this.waitRemaining,
    required this.shapes,
    required this.effects,
  });

  final double time;
  final int tick;
  final int row;
  final double waitRemaining;
  final List<_RewindShape> shapes;
  final List<PositionComponent Function()> effects;
}

class _RewindShape {
  _RewindShape.capture(
    PositionComponent shape,
    this.actor,
    BlinkingBehaviorComponent? blink,
  ) : position = shape.position.clone(),
      size = shape.size.clone(),
      scale = shape.scale.clone(),
      angle = shape.angle,
      health = switch (shape) {
        CircleShape s => s.count,
        RectangleShape s => s.count,
        TriangleShape s => s.energy,
        PentagonShape s => s.energy,
        HexagonShape s => s.currentHp,
        _ => throw StateError('Unexpected rewind shape: ${shape.runtimeType}'),
      },
      attackElapsed = (shape as AttackTimerGate).attackElapsed,
      waitingForAttack = shape.waitingForInitialMovement,
      opacity = (shape as BlinkAlphaTarget).blinkAlpha,
      blinkPhase = blink?.rewindPhase,
      darkLifespan = shape is CircleShape ? shape.darkLifespan : null,
      parabola = shape.children
          .whereType<ParabolaMotion>()
          .map((motion) => motion.rewindProgress)
          .firstOrNull,
      bounceVelocity = shape.children
          .whereType<BounceMoveComponent>()
          .firstOrNull
          ?.velocity
          .clone(),
      orbitAngle = shape.children
          .whereType<OrbitingComponent>()
          .firstOrNull
          ?.angle,
      priority = shape.priority;

  final _RewindActor actor;
  final Vector2 position;
  final Vector2 size;
  final Vector2 scale;
  final double angle;
  final int health;
  final double attackElapsed;
  final bool waitingForAttack;
  final double opacity;
  final int priority;
  final double? blinkPhase;
  final double? darkLifespan;
  final ({double elapsed, bool entered})? parabola;
  final Vector2? bounceVelocity;
  final double? orbitAngle;

  void restorePose(PositionComponent shape, BlinkingBehaviorComponent? blink) {
    shape.position.setFrom(position);
    (shape as ResizableShape).setShapeSize(size);
    shape.scale.setFrom(scale);
    shape.angle = angle;
    shape.priority = priority;
    final attack = shape as AttackTimerGate;
    attack.attackElapsed = attackElapsed;
    attack.waitingForInitialMovement = waitingForAttack;
    (shape as BlinkAlphaTarget).setBlinkAlpha(opacity);
    final phase = blinkPhase;
    if (phase != null) blink?.restorePhase(phase, opacity);
    if (shape is CircleShape) shape.darkLifespan = darkLifespan!;
    final progress = parabola;
    if (progress != null) {
      for (final motion in shape.children.whereType<ParabolaMotion>()) {
        motion.restoreProgress(progress);
      }
    }
    final velocity = bounceVelocity;
    if (velocity != null) {
      shape.children
          .whereType<BounceMoveComponent>()
          .firstOrNull
          ?.velocity
          .setFrom(velocity);
    }
    final savedOrbitAngle = orbitAngle;
    if (savedOrbitAngle != null) {
      shape.children.whereType<OrbitingComponent>().firstOrNull?.angle =
          savedOrbitAngle;
    }
    if (shape is HexagonShape) shape.restoreStretch(scale.x, health);
  }
}
