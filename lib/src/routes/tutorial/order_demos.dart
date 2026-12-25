part of '../tutorial_demos.dart';

const _orderPos = [Offset(50, 96), Offset(120, 96), Offset(190, 96)];
const _orderNum = [7, 13, 3];

/// Taps 7 although 3 is still there: forbidden hit, the bar loses time.
TutorialDemo orderWrongDemo() => TutorialDemo(
  ms: 6000,
  end: 0.8,
  captionKey: (_) => 'tutorial_order_wrong',
  stage: (t) => [
    ..._shaken(t, 0.3, 6000, [
      ..._bar(
        0.8 - 0.15 * _seg(t, 0.3, 0.4),
        note: t >= 0.3 && t < 0.8 ? '-3' : null,
        flash: t >= 0.3 && t < 0.6,
      ),
      for (var i = 0; i < 3; i++)
        _shape(
          _Kind.circle,
          _orderPos[i],
          size: 56,
          hp: 1,
          badge: _orderNum[i],
        ),
    ]),
    _hand(
      _orderPos[0],
      press: _pulse(t, const [0.3]),
      opacity: t > 0.12 && t < 0.5 ? 1 : 0,
    ),
  ],
);

/// Taps 3, 7, 13 (smallest first) and each one pops.
TutorialDemo orderRightDemo() => TutorialDemo(
  ms: 8000,
  end: 0.88,
  captionKey: (_) => 'tutorial_order_right',
  stage: (t) {
    const taps = [0.2, 0.5, 0.78];
    // Circle index tapped 1st, 2nd, 3rd (numbers 3, 7, 13).
    const order = [2, 0, 1];
    double popAt(int i) => taps[order.indexOf(i)];
    final tip = _keys(t, [
      (0.05, _orderPos[2]),
      (0.25, _orderPos[2]),
      (0.4, _orderPos[0]),
      (0.55, _orderPos[0]),
      (0.65, _orderPos[1]),
      (0.82, _orderPos[1]),
    ]);
    return [
      ..._bar(0.8),
      for (var i = 0; i < 3; i++)
        if (t < popAt(i) + 0.1)
          _shape(
            _Kind.circle,
            _orderPos[i],
            size: 56,
            hp: t < popAt(i) ? 1 : 0,
            badge: _orderNum[i],
            scale: 1 + 0.4 * _seg(t, popAt(i), popAt(i) + 0.1),
            opacity: 1 - _seg(t, popAt(i), popAt(i) + 0.1),
          ),
      _hand(tip, press: _pulse(t, taps), opacity: t > 0.05 && t < 0.85 ? 1 : 0),
    ];
  },
);
