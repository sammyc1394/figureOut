import 'dart:math' as math;

import 'package:figureout/src/config/config.dart';
import 'package:flame/components.dart';
import 'package:flutter/material.dart';

/// The anchor follows the upper-left edge as the host shape resizes.
class ShapeOrderBadge extends PositionComponent {
  ShapeOrderBadge(int order, Color color, this._edge)
    : _color = color,
      _label = TextComponent(
        text: '$order',
        anchor: Anchor.center,
        position: Vector2.all(_radius),
        textRenderer: TextPaint(
          style: shapeNumberStyle.copyWith(color: color, fontSize: 22),
        ),
      ),
      super(
        size: Vector2.all(_radius * 2),
        anchor: Anchor.center,
        priority: 999,
      ) {
    _stroke.color = _color;
    if (_label.width > 18) _label.scale.setAll(18 / _label.width);
    add(_label);
  }

  static const _radius = 13.0;
  static const _center = Offset(_radius, _radius);
  final Color _color;
  final Offset _edge;
  final TextComponent _label;
  final _fill = Paint()..color = const Color(bgColor);
  final _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.5;
  double _alpha = 1;

  void layoutFor(Vector2 hostSize) {
    position.setValues(hostSize.x * _edge.dx, hostSize.y * _edge.dy);
    scale.setAll(math.min(1.0, math.min(hostSize.x, hostSize.y) / 40));
  }

  void setAlpha(double alpha) {
    if (_alpha == alpha) return;
    _alpha = alpha;
    _fill.color = const Color(bgColor).withValues(alpha: alpha);
    _stroke.color = _color.withValues(alpha: alpha);
    _label.textRenderer = TextPaint(
      style: shapeNumberStyle.copyWith(color: _stroke.color, fontSize: 22),
    );
  }

  @override
  void render(Canvas canvas) {
    canvas.drawCircle(_center, _radius - 1.25, _fill);
    canvas.drawCircle(_center, _radius - 1.25, _stroke);
  }
}
