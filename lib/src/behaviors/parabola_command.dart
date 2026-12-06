import 'package:figureout/src/behaviors/shape_behavior.dart';
import 'package:figureout/src/components/user_removable.dart';
import 'package:flame/components.dart';

/// P accelerates along Y. PX accelerates along X.
class ParabolaCommand implements ShapeBehavior {
  ParabolaCommand({
    required this.velocityX,
    required this.velocityY,
    required this.gravity,
    this.horizontal = false,
    required this.flipY,
    required this.toPlayArea,
    required this.onMiss,
  });

  final double velocityX;
  final double velocityY;
  final double gravity;
  final bool horizontal;
  final Vector2 Function(Vector2) flipY;
  final Vector2 Function(Vector2, double, {bool clampInside}) toPlayArea;
  final void Function(PositionComponent shape) onMiss;

  @override
  Future<void> apply(PositionComponent shape) async {
    final launchSpeed = horizontal ? velocityX : velocityY;
    if (launchSpeed == 0 || launchSpeed.sign != gravity.sign) {
      final command = horizontal ? 'PX' : 'P';
      final axis = horizontal ? 'VX' : 'VY';
      throw FormatException(
        '$command requires nonzero $axis and gravity with the same sign',
      );
    }
    final padding = shape.size.x / 2;
    Vector2 convert(Vector2 point) =>
        toPlayArea(flipY(point), padding, clampInside: false);
    final zero = convert(Vector2.zero());
    await shape.add(_ParabolaMotion(
      shape: shape,
      velocity: convert(Vector2(velocityX, velocityY)) - zero,
      acceleration: convert(
        horizontal ? Vector2(-gravity, 0) : Vector2(0, -gravity),
      ) - zero,
      horizontal: horizontal,
      onMiss: onMiss,
    ));
  }
}

class _ParabolaMotion extends Component with HasGameReference {
  _ParabolaMotion({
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

  @override
  void update(double dt) {
    super.update(dt);
    if (_finished || isShapePaused(shape)) return;
    if (shape.isRemoving ||
        (shape is UserRemovable && (shape as UserRemovable).wasRemovedByUser)) {
      _finished = true;
      return;
    }
    _elapsed += dt;
    shape.position = _origin + velocity * _elapsed +
        acceleration * (0.5 * _elapsed * _elapsed);
    if (!_hasEnteredScreen) {
      final bounds = shape.toRect();
      _hasEnteredScreen = bounds.right > 0 &&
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
