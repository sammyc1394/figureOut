part of '../tutorial_demos.dart';

TutorialDemo rectangleDemo() => TutorialDemo(
  ms: 5000,
  end: 0.77,
  captionKey: (_) => 'tutorial_rectangle',
  stage: (t) {
    const a = Offset(76, 48);
    const b = Offset(164, 106);
    final p = _seg(t, 0.1, 0.4);
    final q = _seg(t, 0.4, 0.75);
    Widget rect() => _shape(_Kind.rectangle, _mid, size: 100);
    Widget half(bool positive) {
      final d = (b - a) / (b - a).distance;
      final n = Offset(-d.dy, d.dx) * (positive ? 1 : -1);
      return Positioned.fill(
        child: Transform.translate(
          offset: n * (16 * q) + Offset(0, 36 * q * q),
          child: Opacity(
            opacity: 1 - q,
            child: ClipPath(
              clipper: _HalfClipper(a, b, positive),
              child: Stack(children: [rect()]),
            ),
          ),
        ),
      );
    }

    return [
      if (t < 0.4) rect(),
      if (t >= 0.4 && t < 0.75) ...[half(true), half(false)],
      if (t < 0.75)
        _trace([a, b], color: Colors.black87, progress: p, opacity: 1 - q),
      _hand(Offset.lerp(a, b, p)!, opacity: t > 0.08 && t < 0.45 ? 1 : 0),
    ];
  },
);
