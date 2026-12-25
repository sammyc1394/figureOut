part of '../tutorial_demos.dart';

TutorialDemo circleDemo() => TutorialDemo(
  ms: 4000,
  end: 0.75,
  captionKey: (_) => 'tutorial_circle',
  stage: (t) {
    const taps = [0.2, 0.4, 0.6];
    final hp = 3 - taps.where((a) => t >= a).length;
    final pop = _seg(t, 0.6, 0.72);
    return [
      if (t < 0.72)
        _shape(
          _Kind.circle,
          _mid,
          size: 70,
          hp: hp,
          scale: 1 + 0.4 * pop,
          opacity: 1 - pop,
        ),
      _hand(_mid, press: _pulse(t, taps), opacity: t < 0.72 ? 1 : 0),
    ];
  },
);
