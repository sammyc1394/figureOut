import 'dart:math';

import 'package:figureout/src/components/user_removable.dart';
import 'package:figureout/src/behaviors/blinking_behavior.dart';
import 'package:figureout/src/behaviors/parabola_command.dart';
import 'package:figureout/src/components/blink_alpha_target.dart';
import 'package:figureout/src/components/attack_timer_gate.dart';
import 'package:figureout/src/components/shape_order_badge.dart';
import 'package:figureout/src/config/config.dart';
import 'package:flame/cache.dart';
import 'package:flame/components.dart';
import 'package:flame/effects.dart';
import 'package:flame/events.dart';
import 'package:flame/game.dart';
import 'package:flutter/material.dart' hide Matrix4;

import '../effect/attack_explosion_effect.dart';
import '../effect/pentagon_burst_effect.dart';
import 'package:figureout/src/components/resizable_shape.dart';
import '../services/audio_manager.dart';
import 'shape_path_utils.dart';

class PentagonShape extends PositionComponent
    with
        HasPaint,
        TapCallbacks,
        UserRemovable,
        HasGameReference<FlameGame>,
        BlinkAlphaTarget,
        AttackTimerGate
    implements ResizableShape {
  static final _images = Images(prefix: 'assets/');

  int energy;
  ShapeOrderBadge? _orderBadge;
  TextComponent? _hpTextComponent;
  bool _isLongPressing = false;
  bool get isPressedForMovement => !isDark && _pressPointerId != null;

  final bool isDark;
  final VoidCallback? onForbiddenTouch;
  final VoidCallback? Function(PentagonShape, Vector2)? findForbiddenTouch;
  final double? attackTime;
  final VoidCallback? onExplode;
  final int? order;

  bool _attackDone = false;
  bool _penaltyFired = false;

  // ===============================
  // BLINK
  // ===============================
  @override
  double get blinkAlpha => _blinkAlpha;
  double _blinkAlpha = 1.0;

  @override
  void setBlinkAlpha(double alpha) {
    _blinkAlpha = alpha.clamp(0.0, 1.0);
    _orderBadge?.setAlpha(_blinkAlpha);

    _hpTextComponent?.textRenderer = TextPaint(
      style: shapeNumberStyle.copyWith(
        color: const Color(bgColor).withValues(alpha: _blinkAlpha),
      ),
    );
  }

  // ===============================
  // LONG PRESS
  // ===============================

  double _pressElapsed = 0.0;
  static const double _pressTick = 1.0;
  int? _pressPointerId;
  Vector2? _pressPoint;
  Vector2? _frozenPosition;

  double _shakeElapsed = 0.0;
  static const double _shakeFrequency = 45.0;
  static const double _shakeAngleAmplitude = 0.07;

  // ===============================
  // SHAKE ENVELOPE
  // ===============================

  static const double _pulseAppearTime = 0.10;
  static const double _pulseDisappearTime = 0.12;

  double _pulseThicknessT = 0.0;

  // ===============================
  // GEOMETRY
  // ===============================

  late double _baseRadius;

  // ===============================
  // TOP CIRCLE
  // ===============================

  static const double _circleRadius = 18;
  static const int _circleSegments = 44;
  static const int _circleSeed = 999;

  final Paint _circlePaint = Paint()
    ..style = PaintingStyle.fill
    ..color = pentagonColor;

  // ===============================
  // ATTACK
  // ===============================

  final Paint _attackPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = shapeTimerWidth
    ..strokeJoin = StrokeJoin.round
    ..color = pentagonColor;

  late Sprite _sprite;

  late Path _attackBorderPath;
  late double _attackBorderPerimeter;

  final Color baseColor = const Color(0xFFC96C72);
  final Color dangerColor = const Color(0xFFEE0505);

  PentagonShape(
    Vector2 position,
    this.energy, {
    this.isDark = false,
    this.onForbiddenTouch,
    this.findForbiddenTouch,
    this.attackTime,
    this.onExplode,
    Vector2? customSize,
    this.order,
  }) : super(
         position: position,
         size: customSize ?? Vector2.all(100),
         anchor: Anchor.center,
       );

  Offset get _visualPentagonCenter =>
      Offset(size.x / 2 - size.x * 0.04, size.y / 2 + size.y * 0.04);

  // 숫자는 그려지는 스프라이트의 가로 중앙, 세로는 무게중심에 둔다.
  Vector2 get _numberPosition => Vector2(size.x / 2, _visualPentagonCenter.dy);

  @override
  Future<void> onLoad() async {
    // z-order(priority)는 스폰 시 생성 순서 기반으로 설정된다. (크기 무관)
    await super.onLoad();

    _sprite = await Sprite.load('shapes/Pentagon_3x.png', images: _images);
    if (!isDark && order != null) {
      final badge = ShapeOrderBadge(
        order!,
        pentagonColor,
        const Offset(0.21, 0.16),
      )..setAlpha(_blinkAlpha);
      _orderBadge = badge;
      add(badge);
    }
    _rebuildGeometry();

    if (!isDark && order == null && energy >= 1) {
      _hpTextComponent = TextComponent(
        text: energy.toString(),
        anchor: Anchor.center,
        position: _numberPosition,
        priority: 999,
        textRenderer: TextPaint(style: shapeNumberStyle),
      );
      add(_hpTextComponent!);
    }
  }

  @override
  void onRemove() {
    AudioManager.instance.stopPentagonHold(this);
    super.onRemove();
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
    _orderBadge?.layoutFor(size);
    _baseRadius = size.x * 0.42;

    _attackBorderPath = _buildPentagonPath();
    _attackBorderPerimeter = _attackBorderPath.computeMetrics().fold(
      0.0,
      (s, m) => s + m.length,
    );

    _hpTextComponent?.position = _numberPosition;
  }

  // ===============================
  // UPDATE
  // ===============================

  @override
  void update(double dt) {
    super.update(dt);

    final frozenPosition = _frozenPosition;
    if (frozenPosition != null) {
      final motion = isDark ? null : ParabolaMotion.of(this);
      if (_isLongPressing || motion != null) position.setFrom(frozenPosition);
      // The motion can attach after an initial Wait while the finger is down.
      motion?.held = true;
    }

    if (isPaused) {
      // Pause/aftermath freezes update but the looping hold SFX would keep
      // playing otherwise (and tap-up may be lost while the overlay is up).
      if (_isLongPressing) {
        AudioManager.instance.stopPentagonHold(this);
      }
      return;
    }

    _cancelPressOnForbiddenTouch();

    if (_isLongPressing && !isDark) {
      // Resume the loop if pause stopped it while the finger is still down.
      AudioManager.instance.startPentagonHold(this);

      if (_pulseThicknessT < 1.0) {
        _pulseThicknessT += dt / _pulseAppearTime;
      }

      _shakeElapsed += dt;

      angle =
          sin(_shakeElapsed * _shakeFrequency) *
          _shakeAngleAmplitude *
          _pulseThicknessT;

      _pressElapsed += dt;

      if (_pressElapsed >= _pressTick) {
        _pressElapsed -= _pressTick;
        energy--;

        if (energy <= 0) {
          wasRemovedByUser = true;
          AudioManager.instance.stopPentagonHold(this);
          _playRemoveEffect();
          removeFromParent();
          return;
        }

        if (energy >= 1) {
          _hpTextComponent?.text = energy.toString();
        } else {
          _hpTextComponent?.removeFromParent();
          _hpTextComponent = null;
        }
      }
    } else {
      if (_pulseThicknessT > 0.0) {
        _pulseThicknessT -= dt / _pulseDisappearTime;
      }

      _pressElapsed = 0.0;
      _shakeElapsed = 0.0;
      angle = 0.0;
    }

    if (!waitingForInitialMovement && (attackTime ?? 0) > 0) {
      attackElapsed += dt;

      if (!_attackDone && attackElapsed >= attackTime!) {
        _attackDone = true;

        if (!_penaltyFired) {
          _penaltyFired = true;
          onExplode?.call();
        }

        wasRemovedByUser = false;

        parent?.add(
          AttackExplosionEffect(
            basePath: _buildExplosionPentagonPath(),
            position: position.clone(),
            size: size.clone(),
            color: pentagonColor,
            maxScale: 6.0,
            ringSpacing: 0.45,
            maxRings: 9,
            strokeMaxWidth: 0.9,
          ),
        );

        removeFromParent();

        return;
      }
    }
  }

  // ===============================
  // RENDER
  // ===============================

  // Normalized vertices follow the painted outline of Pentagon_3x.png.
  static final Path _touchOutline = Path()
    ..moveTo(0.495, 0)
    ..lineTo(1, 0.4)
    ..lineTo(0.8, 1)
    ..lineTo(0.2, 1)
    ..lineTo(0, 0.4)
    ..close();
  static const double _touchScale = 1.10;

  @override
  bool containsLocalPoint(Vector2 point) {
    if (_blinkAlpha <= 0 || size.x <= 0 || size.y <= 0) return false;
    return _touchOutline.contains(
      Offset(
        0.5 + (point.x / size.x - 0.5) / _touchScale,
        0.5 + (point.y / size.y - 0.5) / _touchScale,
      ),
    );
  }

  @override
  void render(Canvas canvas) {
    _sprite.render(
      canvas,
      position: Vector2.all(-shapeOutlineWidth),
      size: size + Vector2.all(2 * shapeOutlineWidth),
      overridePaint: Paint()
        ..colorFilter = ColorFilter.mode(
          Color.fromARGB((_blinkAlpha * 255).round(), 0xE4, 0xE0, 0xD3),
          BlendMode.srcIn,
        ),
    );

    _sprite.render(
      canvas,
      size: size,
      overridePaint: isDark
          ? (Paint()
              ..colorFilter = ColorFilter.matrix([
                0.20,
                0.20,
                0.20,
                0,
                0,
                0.20,
                0.20,
                0.20,
                0,
                0,
                0.20,
                0.20,
                0.20,
                0,
                0,
                0,
                0,
                0,
                _blinkAlpha,
                0,
              ]))
          : (Paint()
              ..colorFilter = ColorFilter.mode(
                pentagonColor.withValues(alpha: _blinkAlpha),
                BlendMode.srcIn,
              )),
    );

    super.render(canvas);

    if (_isLongPressing && !isDark && energy > 0) {
      final c = _visualPentagonCenter.translate(-size.x * 0.035, -size.y * 0.7);

      canvas.drawPath(
        _buildHandDrawnCircle(c, _circleRadius, _circleSeed),
        _circlePaint,
      );

      _drawText(canvas, energy.toString(), c, 14);
    }

    if ((attackTime ?? 0) > 0 && !_attackDone) {
      final ratio = ((attackTime! - attackElapsed) / attackTime!).clamp(
        0.0,
        1.0,
      );

      _attackPaint.color = (ratio <= 0.2 ? dangerColor : baseColor).withValues(
        alpha: _blinkAlpha,
      );

      canvas.drawPath(
        ShapePathUtils.extractPartial(
          _attackBorderPath,
          _attackBorderPerimeter * ratio,
        ),
        _attackPaint,
      );
    }
  }

  // ===============================
  // GEOMETRY
  // ===============================

  Path _buildPentagonPath() {
    final w = size.x;
    final h = size.y;
    return Path()
      ..moveTo(w / 2, 0)
      ..lineTo(0, h * 0.38)
      ..lineTo(w * 0.19, h)
      ..lineTo(w * 0.81, h)
      ..lineTo(w, h * 0.38)
      ..close();
  }

  Path _buildHandDrawnCircle(Offset c, double r, int seed) {
    final rand = Random(seed);

    final path = Path();

    for (int i = 0; i <= _circleSegments; i++) {
      final a = (i / _circleSegments) * pi * 2;

      final wobble = (rand.nextDouble() - 0.5) * 1.6;

      final rr = r + wobble;

      final p = Offset(c.dx + cos(a) * rr, c.dy + sin(a) * rr);

      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }

    path.close();

    return path;
  }

  void _drawText(Canvas c, String t, Offset o, double s) {
    final tp = TextPainter(
      text: TextSpan(
        text: t,
        style: shapeNumberStyle.copyWith(fontSize: s, color: appInkColor),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    tp.paint(c, Offset(o.dx - tp.width / 2, o.dy - tp.height * 0.52));
  }

  // ===============================
  // INPUT
  // ===============================

  @override
  void onTapDown(TapDownEvent event) {
    event.continuePropagation = false;
    if (isDark) onForbiddenTouch?.call();
    if (_pressPointerId != null) return;

    _pressPointerId = event.pointerId;
    if (!isDark) _pressPoint = event.canvasPosition.clone();
    _frozenPosition = position.clone();
    if (!isDark) ParabolaMotion.of(this)?.held = true;
    children.whereType<Effect>().forEach((effect) => effect.pause());
    _myBlinking()?.isPaused = true;
  }

  @override
  void onLongTapDown(TapDownEvent event) {
    if (event.pointerId != _pressPointerId || _blinkAlpha <= 0) return;

    if (isDark) {
      onForbiddenTouch?.call();

      return;
    }

    if (_cancelPressOnForbiddenTouch()) return;

    _isLongPressing = true;
    AudioManager.instance.startPentagonHold(this);

    _pulseThicknessT = 0.0;
    _pressElapsed = 0.0;

    energy--;
    if (energy <= 0) {
      wasRemovedByUser = true;
      AudioManager.instance.stopPentagonHold(this);
      _playRemoveEffect(shakeFirst: true);
      removeFromParent();
      return;
    }

    _hpTextComponent?.text = energy.toString();
  }

  @override
  void onTapUp(TapUpEvent event) {
    if (event.pointerId == _pressPointerId) _releasePress();
  }

  @override
  void onTapCancel(TapCancelEvent event) {
    if (event.pointerId == _pressPointerId) _releasePress();
  }

  bool _cancelPressOnForbiddenTouch() {
    final point = _pressPoint;
    if (point == null) return false;
    final hit = findForbiddenTouch?.call(this, point);
    if (hit == null) return false;

    _releasePress();
    hit();
    return true;
  }

  void _releasePress() {
    _pressPointerId = null;
    _pressPoint = null;
    _stopHold();
    _frozenPosition = null;
    ParabolaMotion.of(this)?.held = false;
    children.whereType<Effect>().forEach((effect) => effect.resume());
    _myBlinking()?.isPaused = false;
  }

  void _stopHold() {
    if (!_isLongPressing) return;
    _isLongPressing = false;
    AudioManager.instance.stopPentagonHold(this);
  }

  BlinkingBehaviorComponent? _myBlinking() {
    for (final b in game.children.whereType<BlinkingBehaviorComponent>()) {
      if (identical(b.shape, this)) return b;
    }

    return null;
  }

  void _playRemoveEffect({bool shakeFirst = false}) {
    parent?.add(
      PentagonBurstEffect(
        position: position.clone(),
        radius: _baseRadius,
        color: pentagonColor,
        shakeSprite: shakeFirst ? _sprite : null,
        spriteSize: size.clone(),
      ),
    );
  }

  Path _buildExplosionPentagonPath() {
    final w = size.x;
    final h = size.y;

    return Path()
      ..moveTo(w / 2, 0)
      ..lineTo(0, h * 0.4)
      ..lineTo(w * 0.2, h)
      ..lineTo(w * 0.8, h)
      ..lineTo(w, h * 0.4)
      ..close();
  }
}
