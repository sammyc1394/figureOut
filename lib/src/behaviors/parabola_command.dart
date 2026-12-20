import 'package:figureout/src/behaviors/shape_behavior.dart';
import 'package:figureout/src/components/user_removable.dart';
import 'package:flame/components.dart';

/// P accelerates along Y. PX accelerates along X.
class ParabolaCommand implements ShapeBehavior {
  ParabolaCommand({
    required this.velocityX,
    required this.velocityY,
    required this.thirdArgument,
    required this.horizontal,
    required this.flipY,
    required this.toPlayArea,
    required this.onMiss,
  });

  final double velocityX;
  final double velocityY;
  final double thirdArgument;
  final bool horizontal;
  final Vector2 Function(Vector2) flipY;
  final Vector2 Function(Vector2, double, {bool clampInside}) toPlayArea;
  final void Function(PositionComponent shape) onMiss;

  @override
  Future<void> apply(PositionComponent shape) async {
    final padding = shape.size.x / 2;
    Vector2 convert(Vector2 point) =>
        toPlayArea(flipY(point), padding, clampInside: false);
    final zero = convert(Vector2.zero());
    final velocity = convert(Vector2(velocityX, velocityY)) - zero;
    final Vector2 acceleration;
    if (!horizontal) {
      final target = convert(Vector2(0, thirdArgument));
      final deltaY = target.y - shape.position.y;
      if (!deltaY.isFinite ||
          !velocity.y.isFinite ||
          velocity.y == 0 ||
          deltaY.sign != velocity.y.sign) {
        throw const FormatException(
          'P requires a target Y in the launch direction',
        );
      }
      // v² = v₀² + 2aΔy, with v = 0 at the requested Y.
      acceleration = Vector2(0, -velocity.y * velocity.y / (2 * deltaY));
    } else {
      if (velocityX == 0 || velocityX.sign != thirdArgument.sign) {
        throw const FormatException(
          'PX requires nonzero VX and gravity with the same sign',
        );
      }
      acceleration = convert(Vector2(-thirdArgument, 0)) - zero;
    }
    await shape.add(
      ParabolaMotion(
        shape: shape,
        velocity: velocity,
        acceleration: acceleration,
        horizontal: horizontal,
        onMiss: onMiss,
      ),
    );
  }
}

class ParabolaMotion extends Component with HasGameReference {
  ParabolaMotion({
    required this.shape,
    required this.velocity,
    required this.acceleration,
    required this.horizontal,
    required this.onMiss,
  });

  final PositionComponent shape;
  final Vector2 velocity;
  final Vector2 acceleration;
  final bool horizontal;
  final void Function(PositionComponent shape) onMiss;
  late final Vector2 _origin = shape.position.clone();
  double _elapsed = 0;
  bool _finished = false;
  bool _hasEnteredScreen = false;
  final Vector2 _previousPosition = Vector2.zero();
  bool _canUsePreviousPosition = false;
  bool _held = false;

  static ParabolaMotion? of(PositionComponent shape) {
    for (final motion in shape.children.whereType<ParabolaMotion>()) {
      if (!motion.horizontal) return motion;
    }
    return null;
  }

  ({double elapsed, bool entered}) get rewindProgress =>
      (elapsed: _elapsed, entered: _hasEnteredScreen);

  void restoreProgress(({double elapsed, bool entered}) progress) {
    _elapsed = progress.elapsed;
    _hasEnteredScreen = progress.entered;
    _canUsePreviousPosition = false;
  }

  set held(bool value) {
    _held = value;
    _canUsePreviousPosition = false;
  }

  /// Samples the last frame's hit area with a narrow bound on extra reach.
  Vector2? recentLocalPoint(Vector2 point) {
    if (!_canUsePreviousPosition ||
        _finished ||
        _held ||
        isShapePaused(shape)) {
      return null;
    }
    final offset = shape.position - _previousPosition;
    final distance = offset.length;
    final maxDistance = shape.size.x * 0.15;
    if (distance == 0 || maxDistance <= 0) return null;
    if (distance > maxDistance) offset.scale(maxDistance / distance);
    return shape.parentToLocal(shape.positionOf(point) + offset);
  }

  @override
  void update(double dt) {
    super.update(dt);
    if (_finished || _held || isShapePaused(shape)) return;
    if (shape.isRemoving ||
        (shape is UserRemovable && (shape as UserRemovable).wasRemovedByUser)) {
      _finished = true;
      return;
    }
    _previousPosition.setFrom(shape.position);
    _canUsePreviousPosition = dt > 0 && dt <= 0.04;
    _elapsed += dt;
    shape.position =
        _origin +
        velocity * _elapsed +
        acceleration * (0.5 * _elapsed * _elapsed);
    if (!_hasEnteredScreen) {
      final bounds = shape.toRect();
      _hasEnteredScreen =
          bounds.right > 0 &&
          bounds.left < game.size.x &&
          bounds.bottom > 0 &&
          bounds.top < game.size.y;
    }

    // Allow an off-screen launch to enter before checking the exit edge.
    final axisAcceleration = horizontal ? acceleration.x : acceleration.y;
    final axisVelocity = horizontal ? velocity.x : velocity.y;
    final axisSpeed = axisVelocity + axisAcceleration * _elapsed;
    final returning = axisSpeed * axisAcceleration > 0;
    final radius = shape.size.length / 2;
    final axisPosition = horizontal ? shape.position.x : shape.position.y;
    final axisExtent = horizontal ? game.size.x : game.size.y;
    final pastExitEdge = axisAcceleration > 0
        ? axisPosition - radius > axisExtent
        : axisPosition + radius < 0;
    if (returning && pastExitEdge) {
      _finished = true;
      if (_hasEnteredScreen) onMiss(shape);
      shape.removeFromParent();
    }
  }
}
