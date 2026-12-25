part of '../tutorial_demos.dart';

TutorialDemo pentagonDemo() => TutorialDemo(
  ms: 6000,
  end: 0.65,
  captionKey: (_) => 'tutorial_pentagon',
  stage: (t) {
    // First tick is the long-press start, then one per second.
    const ticks = [0.18, 0.347, 0.513];
    final hp = 3 - ticks.where((a) => t >= a).length;
    final holding = t >= 0.18 && t < 0.513;
    final pop = _seg(t, 0.513, 0.63);
    final touching = t >= 0.08 && t < 0.55;
    return [
      if (t < 0.63)
        _shape(
          _Kind.pentagon,
          _mid,
          size: 80,
          hp: hp,
          angle: holding ? math.sin(t * 6 * 45) * 0.07 : 0,
          scale: 1 + 0.4 * pop,
          opacity: 1 - pop,
        ),
      _hand(
        _mid + const Offset(0, 6),
        press: touching ? 1 : 0,
        opacity: touching ? 1 : 0,
      ),
    ];
  },
);
