part of '../tutorial_demos.dart';

const _timerShape = Offset(_stageW / 2, 96);

/// Bar intro, then the ring runs out: the shape explodes and the bar loses time.
TutorialDemo timerFailDemo() => TutorialDemo(
  ms: 9000,
  end: 0.95,
  captionKey: (t) => t < 0.15
      ? 'tutorial_timer_bar'
      : t < 0.7
      ? 'tutorial_timer_ring'
      : 'tutorial_timer_fail',
  stage: (t) {
    final ratio = 1 - _seg(t, 0.15, 0.7);
    final boom = _seg(t, 0.7, 0.82);
    return [
      ..._bar(
        0.8 - 0.15 * _seg(t, 0.7, 0.78),
        note: t >= 0.7 && t < 0.95 ? '-3' : null,
        flash: t >= 0.7 && t < 0.88,
      ),
      if (t < 0.7) ...[
        _shape(_Kind.circle, _timerShape, size: 60, hp: 1),
        _ring(_timerShape, 60, ratio),
      ],
      if (t >= 0.7 && t < 0.82)
        _ring(_timerShape, 60 + 90 * boom, 1, opacity: 1 - boom, color: _red),
    ];
  },
);

/// The shape is tapped away before its ring runs out.
TutorialDemo timerClearDemo() => TutorialDemo(
  ms: 6000,
  end: 0.9,
  captionKey: (_) => 'tutorial_timer_clear',
  stage: (t) {
    final pop = _seg(t, 0.5, 0.62);
    return [
      ..._bar(
        0.8 + 0.05 * _seg(t, 0.5, 0.6),
        note: t >= 0.5 && t < 0.9 ? '+1' : null,
      ),
      if (t < 0.62)
        _shape(
          _Kind.circle,
          _timerShape,
          size: 60,
          hp: t < 0.5 ? 1 : 0,
          scale: 1 + 0.4 * pop,
          opacity: 1 - pop,
        ),
      if (t < 0.5) _ring(_timerShape, 60, 1 - 0.65 * _seg(t, 0, 0.45)),
      _hand(
        _timerShape,
        press: _pulse(t, const [0.5]),
        opacity: t > 0.35 && t < 0.62 ? 1 : 0,
      ),
    ];
  },
);
