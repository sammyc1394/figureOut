import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';
import '../../word_text.dart';

part 'tutorial/demo_artwork.dart';
part 'tutorial/demo_motion.dart';
part 'tutorial/encircle_demo.dart';
part 'tutorial/forbidden_demo.dart';
part 'tutorial/hold_demo.dart';
part 'tutorial/movement_demos.dart';
part 'tutorial/order_demos.dart';
part 'tutorial/slice_demo.dart';
part 'tutorial/stretch_demo.dart';
part 'tutorial/tap_demo.dart';
part 'tutorial/timer_demos.dart';
part 'tutorial/tutorial_painters.dart';

// Flutter-only looping demos for the tutorial screen. They imitate the game
// (sprites, timer bar, attack ring) but do not use the Flame components, which
// are tied to OneSecondGame. Every demo is laid out in a fixed stage size.

const double _stageW = 240;
const double _stageH = 150;
const _mid = Offset(_stageW / 2, _stageH / 2);
const _red = Color(0xFFED613D);
const _green = Color(0xFF78B263);

enum _Kind {
  circle('Circle', 1, 1),
  triangle('Triangle', 1, 0.9),
  rectangle('Rectangle', 0.5, 1),
  pentagon('Pentagon', 1, 1),
  hexagon('Hexagon', 1, 1);

  const _Kind(this.asset, this.wRatio, this.hRatio);
  final String asset;
  final double wRatio;
  final double hRatio;
}

/// One looping demo: [stage] draws the scene at loop position t (0..1) and
/// [captionKey] picks the translation key shown under it.
class TutorialDemo extends StatefulWidget {
  TutorialDemo({
    super.key,
    required this.ms,
    required this.stage,
    required this.captionKey,
    this.end = 1.0,
  });

  final int ms;
  // Turns true after the first cycle ends; the pager then shows its hint.
  final ValueNotifier<bool> ended = ValueNotifier(false);
  // Fraction of [ms] where the content is done; the cycle then pauses briefly
  // with "Tap to Next" and restarts.
  final double end;
  final List<Widget> Function(double t) stage;
  final String Function(double t) captionKey;

  @override
  State<TutorialDemo> createState() => _TutorialDemoState();
}

class _TutorialDemoState extends State<TutorialDemo>
    with SingleTickerProviderStateMixin {
  static const _pauseMs = 900;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Duration(
      milliseconds: (widget.ms * widget.end).round() + _pauseMs,
    ),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ThemeModeScope.of(context);
    // Material gives the text a default style, so it also works inside the
    // game overlay (no yellow underline).
    return Material(
      type: MaterialType.transparency,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final elapsed =
              _controller.value * _controller.duration!.inMilliseconds;
          final t = math.min(elapsed / widget.ms, 1.0);
          if (elapsed >= widget.ms * widget.end && !widget.ended.value) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => widget.ended.value = true,
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Swallow taps on the stage so only blank space advances the pager.
              GestureDetector(
                onTap: () {},
                child: AspectRatio(
                  aspectRatio: _stageW / _stageH,
                  child: FittedBox(
                    child: Container(
                      width: _stageW,
                      height: _stageH,
                      clipBehavior: Clip.hardEdge,
                      decoration: BoxDecoration(
                        color: const Color(bgColor),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.black26),
                      ),
                      child: Stack(children: widget.stage(t)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              WordText(
                i18n.t(widget.captionKey(t)),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: appFontFamily,
                  fontSize: 22,
                  fontWeight: FontWeight.w400,
                  color: isDarkMode ? Colors.white70 : Colors.black87,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// demo lists, one per tutorial tab (shown one at a time)
// ---------------------------------------------------------------------------

List<TutorialDemo> shapeDemos() => [
  circleDemo(),
  triangleDemo(),
  rectangleDemo(),
  pentagonDemo(),
  hexagonDemo(),
];

List<TutorialDemo> darkDemos() => [darkDemo()];

List<TutorialDemo> timerDemos() => [timerFailDemo(), timerClearDemo()];

List<TutorialDemo> orderDemos() => [orderWrongDemo(), orderRightDemo()];
