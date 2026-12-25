part of '../tutorial_demos.dart';

/// D(a,b) blink: fade in over the first 40% of the visible time, hold 20%,
/// fade out 40%, then stay hidden. [u] is the position in one cycle (0..1).
double _blink(double u, double visibleFrac) {
  if (u >= visibleFrac) return 0;
  final p = u / visibleFrac;
  final f = p < 0.4 ? p / 0.4 : (p > 0.6 ? (1 - p) / 0.4 : 1.0);
  return f * f * (3 - 2 * f);
}

List<TutorialDemo> movementDemos() {
  const a = Offset(40, 110);
  const b = Offset(110, 40);
  const c = Offset(200, 100);
  const route = [a, b, c];
  const loop = [a, b, c, a];
  const left = Offset(40, 75);
  const right = Offset(200, 75);

  Widget dot(Offset p, {double scale = 1, double opacity = 1}) =>
      _shape(_Kind.circle, p, size: 40, scale: scale, opacity: opacity);

  TutorialDemo demo(
    String key,
    int ms,
    List<Widget> Function(double t) stage, {
    double end = 1.0,
  }) => TutorialDemo(ms: ms, end: end, captionKey: (_) => key, stage: stage);

  return [
    // Z: a straight leg to the point, stops there.
    demo(
      'tutorial_move_line',
      5000,
      (t) => [
        _guide(const [a, c]),
        dot(_along(const [a, c], _seg(t, 0.1, 0.9))),
      ],
      end: 0.9,
    ),
    // Z + Repeat: after the last leg it returns to the spawn point and loops.
    demo(
      'tutorial_move_repeat',
      9000,
      (t) => [_guide(loop), dot(_along(loop, (t * 2) % 1))],
    ),
    // Z + Back: retraces the path leg by leg.
    demo(
      'tutorial_move_back',
      9000,
      (t) => [_guide(route), dot(_along(route, _tri(t * 2)))],
    ),
    // L: endless back and forth between two points.
    demo(
      'tutorial_move_shuttle',
      6000,
      (t) => [
        _guide(const [left, right]),
        dot(_along(const [left, right], _tri(t * 2))),
      ],
    ),
    // B: bounces off the play-area walls.
    demo(
      'tutorial_move_bounce',
      6000,
      (t) => [
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: Colors.black26, width: 2),
              ),
            ),
          ),
        ),
        dot(Offset(40 + 160 * _tri(t * 2 + 0.1), 40 + 70 * _tri(t * 3 + 0.3))),
      ],
    ),
    // C: orbits around the spawn point, starting at its right side.
    demo(
      'tutorial_move_orbit',
      8000,
      (t) => [
        _guide(_ellipse(const Offset(120, 75), 45, 45, n: 60, start: 0)),
        Positioned(
          left: 117,
          top: 72,
          child: Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              color: Colors.black38,
              shape: BoxShape.circle,
            ),
          ),
        ),
        dot(
          Offset(
            120 + 45 * math.cos(4 * math.pi * t),
            75 + 45 * math.sin(4 * math.pi * t),
          ),
        ),
      ],
    ),
    // M: pops in at the spawn point, then moves in a straight line.
    demo('tutorial_move_drop', 4000, (t) {
      const top = Offset(120, 28);
      const bottom = Offset(120, 125);
      return [
        _guide(const [top, bottom]),
        dot(
          Offset.lerp(top, bottom, _seg(t, 0.25, 0.85))!,
          scale: _seg(t, 0, 0.2),
        ),
      ];
    }, end: 0.85),
    // P: launched from below the screen, falls back out of the bottom; a
    // normal shape that is missed costs time.
    demo('tutorial_move_launch', 5000, (t) {
      Offset at(double u) => Offset(40 + 160 * u, 190 - 520 * u * (1 - u));
      final u = _seg(t, 0.05, 0.75);
      return [
        _guide([for (var i = 0; i <= 40; i++) at(i / 40)]),
        if (u < 1) dot(at(u)),
        ..._bar(
          0.8 - 0.15 * _seg(t, 0.75, 0.8),
          note: t >= 0.75 && t < 0.95 ? '-3' : null,
          flash: t >= 0.75 && t < 0.85,
        ),
      ];
    }, end: 0.95),
    // D: blinks in place (2s visible, 1s hidden), two cycles.
    demo(
      'tutorial_move_blink',
      6000,
      (t) => [dot(_mid, opacity: _blink((t * 2) % 1, 2 / 3))],
    ),
    // DR: like D, but each new cycle starts at a random spot.
    demo('tutorial_move_blink_random', 9000, (t) {
      const spots = [Offset(60, 50), Offset(180, 60), Offset(110, 110)];
      final k = (t * 3).floor().clamp(0, 2).toInt();
      return [dot(spots[k], opacity: _blink((t * 3) % 1, 2 / 3))];
    }),
    // Wait n: visible at the spawn point, starts moving after n seconds.
    demo(
      'tutorial_move_wait',
      6000,
      (t) => [
        _guide(const [left, right]),
        dot(Offset.lerp(left, right, _seg(t, 0.45, 0.9))!),
        if (t < 0.45)
          Positioned(
            left: 31,
            top: 20,
            width: 18,
            height: 26,
            child: CustomPaint(painter: _HourglassPainter(_seg(t, 0.05, 0.45))),
          ),
      ],
      end: 0.9,
    ),
    // Disappear(n): fades out after n seconds and leaves, no penalty.
    demo(
      'tutorial_move_vanish',
      5000,
      (t) => [dot(_mid, opacity: 1 - _seg(t, 0.55, 0.8))],
      end: 0.8,
    ),
    // S(start,end,sec): linear size change.
    demo(
      'tutorial_move_size',
      4000,
      (t) => [dot(_mid, scale: 0.6 + _seg(t, 0.1, 0.9))],
      end: 0.9,
    ),
  ];
}
