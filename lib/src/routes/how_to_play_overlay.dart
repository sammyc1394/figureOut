import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';
import 'package:figureout/src/services/achievement_service.dart';

class HowToPlayOverlay extends StatefulWidget {
  const HowToPlayOverlay({super.key, required this.onContinue});

  final ValueChanged<bool> onContinue;

  @override
  State<HowToPlayOverlay> createState() => _HowToPlayOverlayState();
}

class _HowToPlayOverlayState extends State<HowToPlayOverlay> {
  static const _rows = [
    (action: 'tap', artHeight: 64.0, centerY: 0.20),
    (action: 'trap', artHeight: 75.0, centerY: 0.32),
    (action: 'slice', artHeight: 74.0, centerY: 0.44),
    (action: 'hold', artHeight: 72.0, centerY: 0.57),
    (action: 'stretch', artHeight: 64.0, centerY: 0.69),
  ];

  bool _dontShowAgain = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(AchievementService.completeTutorial());
    });
  }

  void _toggleDontShowAgain() {
    setState(() => _dontShowAgain = !_dontShowAgain);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeModeScope.of(context);
    final foreground = isDark ? Colors.white : appInkColor;
    final backdrop = isDark ? const Color(darkBgColor) : const Color(bgColor);

    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 2, sigmaY: 2),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onContinue(_dontShowAgain),
          child: ColoredBox(
            color: backdrop.withValues(alpha: 0.88),
            child: SafeArea(
              minimum: const EdgeInsets.symmetric(horizontal: 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final height = constraints.maxHeight;
                  final scale = math.min(
                    constraints.maxWidth / 351,
                    height / 730,
                  );
                  final rowHeight = 80 * scale;
                  final checkboxCenter = math.min(height * 0.938, height - 24);
                  final playCenter = math.min(
                    height * 0.864,
                    checkboxCenter - 24 - 20 * scale,
                  );

                  TextStyle labelStyle(double fontSize) => TextStyle(
                    fontFamily: appFontFamily,
                    fontSize: math.max(minimumUiFontSize, fontSize * scale),
                    fontWeight: FontWeight.w400,
                    color: foreground,
                    decoration: TextDecoration.none,
                  );

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      for (final row in _rows)
                        Positioned(
                          top: height * row.centerY - rowHeight / 2,
                          left: 0,
                          right: 0,
                          height: rowHeight,
                          child: Center(
                            child: Transform.translate(
                              // Keep the artwork in place and extend the label to the right.
                              offset: Offset(44 * scale, 0),
                              child: SizedBox(
                                width: 260 * scale,
                                child: Row(
                                  children: [
                                    Image.asset(
                                      'assets/menu/common/how_to_play_${row.action}.webp',
                                      width: 82 * scale,
                                      height: row.artHeight * scale,
                                      fit: BoxFit.contain,
                                      filterQuality: FilterQuality.high,
                                      excludeFromSemantics: true,
                                    ),
                                    SizedBox(width: 31 * scale),
                                    Expanded(
                                      child: Align(
                                        alignment:
                                            AlignmentDirectional.centerStart,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            i18n.t('howto_${row.action}'),
                                            style: labelStyle(25),
                                            maxLines: 1,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        top: playCenter - 20 * scale,
                        left: 12,
                        right: 12,
                        height: 40 * scale,
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              i18n.t('howto_tap_to_play'),
                              style: labelStyle(36),
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: checkboxCenter - 24,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: _DontShowAgainCheckbox(
                            checked: _dontShowAgain,
                            style: labelStyle(16),
                            boxSize: 17 * scale,
                            onToggle: _toggleDontShowAgain,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DontShowAgainCheckbox extends StatelessWidget {
  const _DontShowAgainCheckbox({
    required this.checked,
    required this.style,
    required this.boxSize,
    required this.onToggle,
  });

  final bool checked;
  final TextStyle style;
  final double boxSize;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final label = i18n.t('howto_dont_show_again');
    return Semantics(
      label: label,
      checked: checked,
      onTap: onToggle,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggle,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CustomPaint(
                  size: Size.square(boxSize),
                  painter: _CheckboxPainter(style.color!, checked),
                ),
                const SizedBox(width: 10),
                Flexible(child: Text(label, style: style)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckboxPainter extends CustomPainter {
  const _CheckboxPainter(this.ink, this.checked);

  final Color ink;
  final bool checked;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 18, size.height / 18);
    final paint = Paint()
      ..color = ink
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final outline = Path()
      ..moveTo(4, 1.5)
      ..lineTo(8, 1)
      ..lineTo(12, 1.4)
      ..quadraticBezierTo(17, 1, 17, 6)
      ..lineTo(16.6, 10)
      ..quadraticBezierTo(18, 17, 12, 17)
      ..lineTo(7, 16.5)
      ..quadraticBezierTo(1, 17.5, 1.4, 12)
      ..lineTo(1, 6)
      ..quadraticBezierTo(1, 3, 4, 1.5)
      ..close();
    canvas.drawPath(outline, paint);
    if (checked) {
      final check = Path()
        ..moveTo(4, 9)
        ..lineTo(7.5, 12.5)
        ..lineTo(14, 5.5);
      canvas.drawPath(check, paint);
    }
  }

  @override
  bool shouldRepaint(_CheckboxPainter oldDelegate) =>
      oldDelegate.ink != ink || oldDelegate.checked != checked;
}
