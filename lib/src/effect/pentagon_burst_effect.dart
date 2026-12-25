import 'dart:math';
import 'dart:ui';

import 'package:flame/components.dart';
import 'package:flutter/material.dart' show Curves;
import '../services/audio_manager.dart';

class PentagonBurstEffect extends PositionComponent {
  final double radius;
  final Color color;
  final Sprite? shakeSprite;
  final Vector2 spriteSize;
  static const _shakeDuration = 0.20;

  static const int _segmentCount = 5;
  // Aligns each fragment with a pentagon vertex direction (matches
  // PentagonShape._buildPentagonPath's -90 + i*72 degree layout).
  static const double _angleOffset = -pi / 2;

  static const double _totalDuration = 0.55;
  static const double _growEnd =
      0.5; // peak dash length reached here, then shrink

  // How far the S-bend's control points swing off the straight axis,
  // as a fraction of the dash's own half-length.
  static const double _curveAmpRatio = 0.42;

  double _elapsed;
  bool isPaused = false;

  PentagonBurstEffect({
    required Vector2 position,
    required this.radius,
    required this.color,
    required this.shakeSprite,
    required this.spriteSize,
  }) : _elapsed = shakeSprite == null ? 0.0 : -_shakeDuration,
       super(position: position, anchor: Anchor.center);

  @override
  void onMount() {
    super.onMount();
    if (_elapsed >= 0) AudioManager.instance.playPentagonBurst();
  }

  @override
  void update(double dt) {
    super.update(dt);
    if (isPaused) return;
    final shaking = _elapsed < 0;
    _elapsed += dt;
    if (shaking && _elapsed >= 0) AudioManager.instance.playPentagonBurst();
    if (_elapsed >= _totalDuration) removeFromParent();
  }

  @override
  void render(Canvas canvas) {
    super.render(canvas);

    // A one-hit hold finishes before the live shape gets a shake frame.
    // Animate only its artwork here, without keeping a target in play.
    if (_elapsed < 0) {
      final phase = 1 + _elapsed / _shakeDuration;
      canvas.save();
      canvas.rotate(sin(phase * 6 * pi) * 0.07);
      shakeSprite!.render(
        canvas,
        size: spriteSize,
        anchor: Anchor.center,
        overridePaint: Paint()
          ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn),
      );
      canvas.restore();
      return;
    }

    final t = (_elapsed / _totalDuration).clamp(0.0, 1.0);

    final pillHalfH = radius * 0.05;
    final pillHalfLMax = radius * 0.24;

    // Short, near-round "bean" at spawn and right before the pop — note the
    // round stroke caps already add pillHalfH of visible length past each
    // path endpoint, so this only needs to be a small fraction of pillHalfH
    // to read as short (reference: short frame vs. the elongated max frame).
    final startHalfLen = pillHalfH * 0.3;

    // Half-length: startHalfLen → pillHalfLMax (0~growEnd, ease-out), then
    // pillHalfLMax → startHalfLen (growEnd~100%, ease-in) — grows to a peak,
    // then shrinks back down to a short blob before popping away.
    final double pillHalfL;
    if (t <= _growEnd) {
      final p = Curves.easeOut.transform((t / _growEnd).clamp(0.0, 1.0));
      pillHalfL = lerpDouble(startHalfLen, pillHalfLMax, p)!;
    } else {
      final p = Curves.easeIn.transform(
        ((t - _growEnd) / (1.0 - _growEnd)).clamp(0.0, 1.0),
      );
      pillHalfL = lerpDouble(pillHalfLMax, startHalfLen, p)!;
    }

    // Pentagon 7–9 spread outward, then 10–11 shorten at the outer radius.
    final spreadP = (t / _growEnd).clamp(0.0, 1.0);
    final spread = radius * lerpDouble(0.46, 1.14, spreadP)!;

    // Opacity holds full almost the whole time, then fades hard right at
    // the very end so the dashes visibly pop away (reference frame 4→5).
    final double opacity;
    if (t <= 0.82) {
      opacity = 1.0;
    } else {
      final fadeT = ((t - 0.82) / 0.18).clamp(0.0, 1.0);
      opacity = 1.0 - Curves.easeIn.transform(fadeT);
    }
    if (opacity <= 0.01) return;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = pillHalfH * 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color.withValues(alpha: opacity);

    final dashPath = _buildDashPath(pillHalfL);

    for (int i = 0; i < _segmentCount; i++) {
      final angle = _angleOffset + (i / _segmentCount) * pi * 2;
      canvas.save();
      canvas.translate(cos(angle) * spread, sin(angle) * spread);
      canvas.rotate(angle);
      canvas.drawPath(dashPath, paint);
      canvas.restore();
    }
  }

  // A single cubic-bezier S-bend along the local X axis (the dash's long
  // axis) from -halfLen to +halfLen, so the curve is visible across the
  // whole dash rather than only in one small kink, with strokeCap.round
  // giving blunt (never pointy) ends regardless of length.
  Path _buildDashPath(double halfLen) {
    final amp = halfLen * _curveAmpRatio;
    return Path()
      ..moveTo(-halfLen, 0)
      ..cubicTo(-halfLen * 0.33, amp, halfLen * 0.33, -amp, halfLen, 0);
  }
}
