part of '../tutorial_demos.dart';

TutorialDemo triangleDemo() => TutorialDemo(
  ms: 5000,
  end: 0.72,
  captionKey: (_) => 'tutorial_triangle',
  stage: (t) {
    const size = 80.0;
    const w = size;
    const h = size * 0.9;
    const c = _mid; // centre of the sprite's bounding box
    // Sprite geometry (svg 96x86): top (48, 3.5), base corners at y 78.5.
    final top = Offset(c.dx, c.dy - h / 2 + h * 3.5 / 86);
    final left = Offset(
      c.dx - w / 2 + w * 2.1 / 96,
      c.dy - h / 2 + h * 78.5 / 86,
    );
    final right = Offset(c.dx - w / 2 + w * 93.9 / 96, left.dy);
    // Centroid of the triangle; the loop circles around it.
    final g = Offset(
      (top.dx + left.dx + right.dx) / 3,
      (top.dy + left.dy + right.dy) / 3,
    );
    final r =
        [top, left, right].map((v) => (v - g).distance).reduce(math.max) + 14;
    final loop = _ellipse(g, r, r, turns: 1.05);
    final p = _seg(t, 0.1, 0.55);
    final gone = _seg(t, 0.55, 0.7);
    return [
      if (t < 0.7)
        _shape(
          _Kind.triangle,
          c,
          size: size,
          scale: 1 + 0.3 * gone,
          opacity: 1 - gone,
        ),
      _trace(
        loop,
        color: const Color(0xFFF2AC32),
        progress: p,
        opacity: 1 - gone,
      ),
      _hand(_along(loop, p), opacity: t > 0.08 && t < 0.6 ? 1 : 0),
    ];
  },
);
