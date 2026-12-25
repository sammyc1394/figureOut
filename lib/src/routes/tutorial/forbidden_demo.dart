part of '../tutorial_demos.dart';

TutorialDemo darkDemo() => TutorialDemo(
  ms: 4000,
  end: 0.8,
  captionKey: (_) => 'tutorial_dark',
  stage: (t) {
    final hit = t >= 0.3 && t < 0.6;
    return [
      ..._shaken(t, 0.3, 4000, [
        ..._bar(t < 0.3 ? 0.8 : 0.0, flash: hit),
        _shape(_Kind.circle, _mid + const Offset(0, 14), size: 64, dark: true),
      ]),
      _hand(
        _mid + const Offset(0, 14),
        press: _pulse(t, const [0.3]),
        opacity: t > 0.12 && t < 0.5 ? 1 : 0,
      ),
    ];
  },
);
