part of '../tutorial_demos.dart';

TutorialDemo hexagonDemo() => TutorialDemo(
  ms: 7000,
  end: 0.8,
  captionKey: (_) => 'tutorial_hexagon',
  stage: (t) {
    // Pull to one side a little, let go (shrinks back, HP restores), then
    // pull all the way in one drag. d is how far the finger has pulled (0..1).
    // The hexagon sits left of centre so the pull has room on the right.
    const hc = Offset(90, 75);
    final double d;
    final double s;
    if (t < 0.05) {
      d = 0;
      s = 1;
    } else if (t < 0.2) {
      d = 0.77 * _seg(t, 0.05, 0.2);
      s = 1 + 0.65 * d;
    } else if (t < 0.32) {
      d = 0;
      s = 1.5 - 0.5 * _seg(t, 0.2, 0.32);
    } else if (t < 0.4) {
      d = 0;
      s = 1;
    } else {
      d = _seg(t, 0.4, 0.65);
      s = 1 + 0.65 * d;
    }
    final hp = 3 - ((s - 1) / 0.2).floor().clamp(0, 3).toInt();
    final dragging = (t >= 0.05 && t < 0.2) || (t >= 0.4 && t < 0.65);
    final pop = _seg(t, 0.65, 0.78);
    final grab = Offset(hc.dx + 25, hc.dy);
    final tip = Offset(grab.dx + 80 * d, grab.dy);
    const pull = Color(0xFF398A63);
    return [
      if (t < 0.78)
        _shape(
          _Kind.hexagon,
          hc,
          size: 70,
          hp: hp,
          scale: s * (1 + 0.15 * pop),
          opacity: 1 - pop,
        ),
      // "-----" line from the grab point to the finger, with an arrow head.
      if (dragging && d > 0.02) ...[
        _trace([grab, tip], color: pull, width: 4),
        _trace(
          [tip + const Offset(-9, -7), tip, tip + const Offset(-9, 7)],
          color: pull,
          width: 4,
        ),
      ],
      _hand(tip, press: 1, opacity: dragging ? 1 : 0),
    ];
  },
);
