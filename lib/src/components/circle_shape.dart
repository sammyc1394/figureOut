import 'dart:math';
import 'package:flame/cache.dart';
import 'package:flame/components.dart';
import 'package:flame/events.dart';
import 'package:flutter/material.dart';
import 'package:figureout/src/components/user_removable.dart';
import 'package:figureout/src/components/blink_alpha_target.dart';
import 'package:figureout/src/components/attack_timer_gate.dart';
import 'package:figureout/src/behaviors/parabola_command.dart';
import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/components/orderable_shape.dart';
import 'package:figureout/src/components/resizable_shape.dart';
import '../effect/attack_explosion_effect.dart';
import '../effect/circle_disappear_effect.dart';
import 'shape_path_utils.dart';
import '../services/audio_manager.dart';

// 원에서 시작한 드래그도 원이 받아, 탭 이후 게임의 슬라이스로 중복 처리되지 않게 한다.
class CircleShape extends PositionComponent
    with
        TapCallbacks,
        DragCallbacks,
        UserRemovable,
        HasGameReference,
        BlinkAlphaTarget,
        AttackTimerGate
    implements OrderableShape, ResizableShape {
  static final _images = Images(prefix: 'assets/');

  int count;
  final bool isDark;
  final bool isAttackable;
  final VoidCallback? onForbiddenTouch;
  final bool Function(OrderableShape shape)? onInteracted;
  final void Function()? onRemoved;

  final BlendMode blendMode;

  final double? attackTime;
  final VoidCallback? onExplode;
  @override
  final int? order;

  late PositionComponent _orderBadge;
  CircleComponent? _orderBadgeBg;
  TextComponent? _orderBadgeText;
  TextComponent? _hpTextComponent;

  late Sprite _sprite;
  late Path _wobblePath;
  final _haloPaint = Paint();
  late final _spritePaint = Paint()..blendMode = blendMode;
  final _dangerPaint = Paint()..blendMode = BlendMode.srcATop;
  final _haloPosition = Vector2.zero();
  final _haloSize = Vector2.zero();
  double? _spritePaintAlpha;

  bool _attackDone = false;
  bool _penaltyFired = false;

  final Paint _attackPaint = Paint()
    ..color = Colors.orangeAccent
    ..style = PaintingStyle.stroke
    ..strokeWidth = 6;

  final Color baseColor = const Color(0xFFA93A1E);
  final Color dangerColor = const Color(0xFFEE0505);

  @override
  double get blinkAlpha => _blinkAlpha;
  double _blinkAlpha = 1.0;

  double darkLifespan = 0.0;

  @override
  void setBlinkAlpha(double alpha) {
    _blinkAlpha = alpha.clamp(0.0, 1.0);

    _hpTextComponent?.textRenderer = TextPaint(
      style: shapeNumberStyle.copyWith(
        color: Colors.black.withValues(alpha: _blinkAlpha),
      ),
    );
  }

  CircleShape(
    Vector2 position,
    this.count, {
    this.isDark = false,
    this.isAttackable = false,
    this.onForbiddenTouch,
    this.attackTime,
    this.onExplode,
    this.order,
    this.onInteracted,
    this.onRemoved,
    this.blendMode = BlendMode.srcOver,
    Vector2? customSize,
  }) : super(
         position: position,
         size: customSize ?? Vector2.all(80),
         anchor: Anchor.center,
       );

  @override
  Future<void> onLoad() async {
    // z-order(priority)는 스폰 시 생성 순서 기반으로 설정된다. (크기 무관)
    await super.onLoad();

    if (order != null) {
      _addOrderBadge(order!);
    }

    if (!isDark && count >= 1) {
      _hpTextComponent = TextComponent(
        text: count.toString(),
        anchor: Anchor.center,
        position: size / 2,
        priority: 999,
        textRenderer: TextPaint(style: shapeNumberStyle),
      );
      add(_hpTextComponent!);
    }

    _sprite = await Sprite.load('shapes/Circle_3x.png', images: _images);
    _rebuildGeometry();
  }

  // For size-change command S(...): update size and rebuild size-derived caches.
  @override
  void setShapeSize(Vector2 newSize) {
    size.setFrom(newSize);
    // Before onLoad, onLoad will build caches from the new size.
    if (!isLoaded) return;
    _rebuildGeometry();
  }

  // Values derived from size; cached instead of recomputed every frame.
  void _rebuildGeometry() {
    _wobblePath = ShapePathUtils.wobble(
      _buildCirclePath(),
      amplitude: size.x * 0.009,
    );
    _hpTextComponent?.position = size / 2;
    if (order != null) _layoutOrderBadge();
  }

  @override
  void update(double dt) {
    super.update(dt);

    if (isPaused) return;

    if (!waitingForInitialMovement && isDark && attackTime != null) {
      darkLifespan += dt;
      if (darkLifespan >= attackTime!) {
        removeFromParent();
        return;
      }
    }

    // // ------------------------------------------------------------
    // // 즉시 공격 및 공격도형 제거 이펙트 적용
    // //
    // // 공격도형 제거 이펙트 현재 없음
    // // 공격시간 0의 경우 순서가 잘못입력되었거나, 금지도형 선택시에만 작동?
    // // ------------------------------------------------------------
    // if(attackTime == 0 && !_penaltyFired) {
    //   _penaltyFired = true;
    //   onExplode?.call(); // 시간 패널티
    //   wasRemovedByUser = false;
    //   removeFromParent();
    //   return;
    // }

    // ------------------------------------------------------------
    // 타이머 종료 시 자폭 처리
    // ------------------------------------------------------------
    if (!waitingForInitialMovement && (attackTime ?? 0) > 0 && isAttackable) {
      attackElapsed += dt;

      if (!_attackDone && attackElapsed >= attackTime!) {
        _attackDone = true;

        if (!_penaltyFired) {
          _penaltyFired = true;
          onExplode?.call(); // 시간 패널티
        }

        // 타이머 자폭
        wasRemovedByUser = false;

        parent?.add(
          AttackExplosionEffect(
            basePath: _buildCirclePath(),
            position: position.clone(),
            size: size.clone(),
            color: const Color(0xFFED613D),
          ),
        );

        removeFromParent();
      }
    }

    // ------------------------------------------------------------
    // 절반 이하 → 빨간 tint
    // ------------------------------------------------------------
  }

  @override
  bool containsLocalPoint(Vector2 point) {
    if (_blinkAlpha <= 0) return false;
    final center = size / 2;
    final radius = size.x * 0.46;
    if (point.distanceTo(center) <= radius) return true;
    if (isDark || wasRemovedByUser) return false;
    final motion = ParabolaMotion.of(this);
    if (motion == null) return false;
    final paintedRadius = size.x / 2;
    if (point.distanceTo(center) <= paintedRadius) return true;
    final recent = motion.recentLocalPoint(point);
    return recent != null && recent.distanceTo(center) <= paintedRadius;
  }

  static const double _borderHalo = 0.05;

  @override
  void render(Canvas canvas) {
    if (_spritePaintAlpha != _blinkAlpha) {
      _spritePaintAlpha = _blinkAlpha;
      final alphaByte = (_blinkAlpha * 255).round();
      _haloPaint.colorFilter = ColorFilter.mode(
        Color.fromARGB(alphaByte, 0xE4, 0xE0, 0xD3),
        BlendMode.srcIn,
      );
      _spritePaint.colorFilter = isDark
          ? ColorFilter.matrix([
              0.33,
              0.33,
              0.33,
              0,
              0,
              0.33,
              0.33,
              0.33,
              0,
              0,
              0.33,
              0.33,
              0.33,
              0,
              0,
              0,
              0,
              0,
              _blinkAlpha,
              0,
            ])
          : ColorFilter.mode(
              Color.fromARGB(alphaByte, 255, 255, 255),
              BlendMode.modulate,
            );
      _dangerPaint.color = dangerColor.withValues(alpha: _blinkAlpha * 0.5);
    }

    _haloPosition.setValues(
      -size.x * _borderHalo / 2,
      -size.y * _borderHalo / 2,
    );
    _haloSize.setFrom(size);
    _haloSize.scale(1 + _borderHalo);
    _sprite.render(
      canvas,
      position: _haloPosition,
      size: _haloSize,
      overridePaint: _haloPaint,
    );

    _sprite.render(canvas, size: size, overridePaint: _spritePaint);

    if (!_attackDone && _attackTimeCritical) {
      canvas.drawPath(_wobblePath, _dangerPaint);
    }

    super.render(canvas);

    if ((attackTime ?? 0) > 0 && !_attackDone) {
      final ratio = ((attackTime! - attackElapsed) / attackTime!).clamp(
        0.0,
        1.0,
      );
      final sweep = 2 * pi * ratio;

      _attackPaint.color = (_attackTimeCritical ? dangerColor : baseColor)
          .withValues(alpha: _blinkAlpha);

      final center = Offset(size.x / 2, size.y / 2);
      final radius = size.x * 0.48;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -pi / 2,
        sweep,
        false,
        _attackPaint,
      );
    }
  }

  Path _buildCirclePath() {
    final radius = size.x * 0.48;

    return Path()..addOval(
      Rect.fromCircle(center: Offset(size.x / 2, size.y / 2), radius: radius),
    );
  }

  bool get _attackTimeCritical {
    if ((attackTime ?? 0) <= 0) return false;
    final ratio = ((attackTime! - attackElapsed) / attackTime!).clamp(0.0, 1.0);
    return ratio <= 0.2;
  }

  @override
  void onTapDown(TapDownEvent event) {
    event.continuePropagation = false;

    if (_blinkAlpha <= 0) return;

    if (isDark) {
      onForbiddenTouch?.call();
      return;
    }

    final isValid = onInteracted?.call(this) ?? false;
    if (isValid) {
      applyValidInteraction();
    } else {
      onForbiddenTouch?.call();
      return;
    }
  }

  void applyValidInteraction() {
    count--;

    if (count >= 1) {
      AudioManager.instance.playCirclePress();
      _hpTextComponent?.text = count.toString();
    } else {
      _hpTextComponent?.removeFromParent();
      _hpTextComponent = null;
    }

    if (count <= 0) {
      wasRemovedByUser = true;

      // 원 사라질 때 이펙트
      parent?.add(
        CircleDisappearEffect(
          position: position.clone(),
          radius: size.x * 0.48,
          color: const Color(0xFFED613D),
        ),
      );

      onRemoved?.call();
      removeFromParent();
    }
  }

  static const double _badgeSizeRatio = 0.32;

  void _addOrderBadge(int order) {
    _orderBadge = PositionComponent(anchor: Anchor.center);

    final bg = CircleComponent(
      paint: Paint()..color = const Color(0xFFFFA94D),
      anchor: Anchor.center,
    );

    final text = TextComponent(
      text: order.toString(),
      anchor: Anchor.center,
      textRenderer: TextPaint(
        style: shapeNumberStyle.copyWith(
          fontSize: 16,
          fontFamily: appFontFamily,
        ),
      ),
    );

    _orderBadgeBg = bg;
    _orderBadgeText = text;
    _layoutOrderBadge();

    _orderBadge.add(bg);
    _orderBadge.add(text);
    add(_orderBadge);
  }

  // Badge size/position tracks shape size (also called on size change).
  void _layoutOrderBadge() {
    final badgeSize = size.x * _badgeSizeRatio;
    _orderBadge.size = Vector2.all(badgeSize);
    _orderBadge.position = Vector2(badgeSize * 0.6, badgeSize * 0.6);

    final center = _orderBadge.size / 2;
    final bg = _orderBadgeBg;
    if (bg != null) {
      bg.radius = badgeSize / 2;
      bg.position = center;
    }
    _orderBadgeText?.position = center;
  }
}
