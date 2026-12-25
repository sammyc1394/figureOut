import 'dart:math' as math;
import 'dart:ui';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/services/ad_manager.dart';
import 'package:figureout/src/routes/result_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../word_text.dart';

class AftermathOverlayWidget extends StatefulWidget {
  final StageResult result;
  final int starCount;
  final int stgIndex;
  final int msnIndex;
  final bool isBoss;
  final VoidCallback onContinue;
  final VoidCallback onRetry;
  final VoidCallback onPlay;
  final VoidCallback onMenu;

  const AftermathOverlayWidget({
    super.key,
    required this.result,
    required this.starCount,
    required this.stgIndex,
    required this.msnIndex,
    required this.isBoss,
    required this.onContinue,
    required this.onRetry,
    required this.onPlay,
    required this.onMenu,
  });

  @override
  State<AftermathOverlayWidget> createState() => _AftermathOverlayState();
}

class _AftermathOverlayState extends State<AftermathOverlayWidget> {
  @override
  void initState() {
    super.initState();
    if (widget.result == StageResult.success) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AdManager.instance.prepareExpiredOnPopupOpen();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isSuccess = widget.result == StageResult.success;

    return BackdropFilter(
      enabled: !isSuccess,
      filter: ImageFilter.blur(sigmaX: 1.5, sigmaY: 1.5),
      child: Container(
        color: isSuccess
            ? const Color(bgColor)
            : const Color(0xFF232323).withValues(alpha: 0.8),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final base = constraints.biggest.shortestSide;
              return Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: SizedBox(
                    width: base,
                    child: FittedBox(
                      fit: BoxFit.fitWidth,
                      child: ListenableBuilder(
                        listenable: AdManager.instance,
                        builder: (context, _) => _ResultPanel(
                          success: isSuccess,
                          isBoss: widget.isBoss,
                          stageLabel:
                              '${widget.stgIndex + 1}-${widget.msnIndex}',
                          starCount: widget.starCount,
                          onMenu: widget.onMenu,
                          onPrimary: isSuccess
                              ? widget.onPlay
                              : (AdManager.instance.isAdReady
                                    ? widget.onContinue
                                    : null),
                          onRetry: widget.onRetry,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Mission-complete / failed popup laid out in Figma frame coordinates.
class _ResultPanel extends StatelessWidget {
  final bool success;
  final bool isBoss;
  final String stageLabel;
  final int starCount;
  final VoidCallback onMenu;
  final VoidCallback? onPrimary;
  final VoidCallback onRetry;

  const _ResultPanel({
    required this.success,
    required this.isBoss,
    required this.stageLabel,
    required this.starCount,
    required this.onMenu,
    required this.onPrimary,
    required this.onRetry,
  });

  static const _dir = 'assets/menu/common/';
  bool get _bossClear => success && isBoss;
  Color get accent =>
      _bossClear ? const Color(0xFFED613D) : const Color(0xFF7BA6C5);
  static const _emptyStar = Color(0xFFB5B1A8);

  static const _copyWidth = 305.0;
  TextStyle get _headingStyle => TextStyle(
    fontFamily: appFontFamily,
    fontSize: 35,
    color: success ? appInkColor : const Color(bgColor),
    decoration: TextDecoration.none,
  );
  static TextStyle get _descriptionStyle => TextStyle(
    fontFamily: appFontFamily,
    fontSize: minimumUiFontSize,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.15,
    color: const Color(bgColor),
    decoration: TextDecoration.none,
  );

  double _textHeight(BuildContext context, String text, TextStyle style) {
    final defaults = DefaultTextStyle.of(context);
    final painter = TextPainter(
      text: TextSpan(
        text: keepHangulWordsTogether(text),
        style: defaults.style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      textHeightBehavior: defaults.textHeightBehavior,
      locale: Localizations.maybeLocaleOf(context),
    )..layout(maxWidth: _copyWidth);
    final height = painter.height;
    painter.dispose();
    return height;
  }

  Widget _svg(String name, {Color? tint}) => SvgPicture.asset(
    '$_dir$name.svg',
    colorFilter: tint == null ? null : ColorFilter.mode(tint, BlendMode.srcIn),
  );

  /// Box of [innerW]x[innerH] centered at ([cx], [cy]); [child] sits at ([ox], [oy]).
  Widget _placed({
    required double cx,
    required double cy,
    required double innerW,
    required double innerH,
    required Widget child,
    double ox = 0,
    double oy = 0,
    double deg = 0,
    bool flipX = false,
  }) {
    Widget content = Stack(
      clipBehavior: Clip.none,
      children: [Positioned(left: ox, top: oy, child: child)],
    );
    if (flipX) content = Transform.flip(flipX: true, child: content);
    if (deg != 0) {
      content = Transform.rotate(angle: deg * math.pi / 180, child: content);
    }
    return Positioned(
      left: cx - innerW / 2,
      top: cy - innerH / 2,
      width: innerW,
      height: innerH,
      child: content,
    );
  }

  Widget _star(int index, Widget Function(Color? tint) build) =>
      build(index < starCount ? null : _emptyStar);

  @override
  Widget build(BuildContext context) {
    final headingStyle = _headingStyle;
    final descriptionStyle = _descriptionStyle;
    final heading = i18n.t(success ? 'level_completed' : 'almost_there');
    final headingTop = success ? 198.1 : 175.36;
    final headingHeight = math.max(
      48.0,
      _textHeight(context, heading, headingStyle),
    );
    final description = success ? null : i18n.t('resume_description');
    final descriptionTop = headingTop + headingHeight + 2;
    final descriptionBottom = description == null
        ? descriptionTop
        : descriptionTop + _textHeight(context, description, descriptionStyle);
    final extraHeight = math.max(0.0, descriptionBottom + 12 - 274);

    // Figma 375 × 812, 리본 상단 y=230.3, 버튼 중심 y=533.35.
    return SizedBox(
      width: 375,
      height: 351.4 + extraHeight,
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: 81.5,
            width: 212,
            height: 65,
            child: Stack(
              children: [
                Positioned.fill(
                  child: FittedBox(fit: BoxFit.fill, child: _ribbon()),
                ),
                Positioned(
                  left: 32,
                  right: 32,
                  top: 0,
                  height: 44,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: WordText(
                      stageLabel,
                      style: TextStyle(
                        fontFamily: appFontFamily,
                        fontSize: 30,
                        color: const Color(bgColor),
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 35,
            top: headingTop,
            width: _copyWidth,
            height: headingHeight,
            child: Center(
              child: WordText(
                heading,
                textAlign: TextAlign.center,
                style: headingStyle,
              ),
            ),
          ),
          if (description != null) ...[
            Positioned(
              left: 139,
              top: 79,
              width: 102,
              height: 84,
              child: FittedBox(
                fit: BoxFit.fill,
                child: _svg('Result_broken_heart'),
              ),
            ),
            Positioned(
              left: 35,
              top: descriptionTop,
              width: _copyWidth,
              child: WordText(
                description,
                textAlign: TextAlign.center,
                style: descriptionStyle,
              ),
            ),
          ],
          Positioned(
            left: 0,
            top: 303.05 - ResultActions.height / 2 + extraHeight,
            child: ResultActions(
              onMenu: onMenu,
              onPrimary: onPrimary,
              onRetry: onRetry,
              iconColor: success ? appInkColor : const Color(bgColor),
              buttonColor: accent,
              labelColor: const Color(bgColor),
              label: success ? 'Next' : i18n.t('continue'),
              showAdBadge: !success,
            ),
          ),
          // 별 (왼쪽 → 가운데 → 오른쪽)
          if (success) ...[
            _placed(
              cx: 106,
              cy: 153,
              innerW: 54.188,
              innerH: 54.928,
              ox: -2.27,
              oy: -1.593,
              deg: -8.8,
              child: _star(0, (t) => _svg('Result_star_left', tint: t)),
            ),
            Positioned(
              left: 137,
              top: 88,
              child: _star(1, (t) => _svg('Result_star_center', tint: t)),
            ),
            _placed(
              cx: 267,
              cy: 149,
              innerW: 53.564,
              innerH: 59.89,
              ox: -2.314,
              oy: -1.144,
              deg: 29.93,
              child: _star(2, (t) => _svg('Result_star_right', tint: t)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _ribbon() {
    final tail = _bossClear ? const Color(0xFFE15A37) : const Color(0xFF6E95B2);
    final fold = _bossClear ? const Color(0xFFF48A69) : const Color(0xFF9BBBD1);
    return SizedBox(
      width: 351,
      height: 80,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 리본: 꼬리(살짝 기울어짐) → 접힘 → 중앙
          _placed(
            cx: 306.0,
            cy: 47.97,
            innerW: 85.388,
            innerH: 54.994,
            oy: -1.65,
            deg: 5.18,
            flipX: true,
            child: _svg('Result_ribbon_tail_left', tint: tail),
          ),
          _placed(
            cx: 45.0,
            cy: 47.97,
            innerW: 85.388,
            innerH: 54.994,
            oy: -1.65,
            deg: -5.18,
            child: _svg('Result_ribbon_tail_left', tint: tail),
          ),
          _placed(
            cx: 273.18,
            cy: 55.0,
            innerW: 27.145,
            innerH: 16.497,
            ox: -1.012,
            oy: -1.5,
            flipX: true,
            child: _svg('Result_ribbon_fold_right', tint: fold),
          ),
          Positioned(
            left: 63.23,
            top: 53.5,
            child: _svg('Result_ribbon_fold_left', tint: fold),
          ),
          Positioned(
            left: 63.86,
            top: 0,
            width: 225.27,
            height: 55,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // 기존 리본 PNG의 중앙 띠(거친 가장자리)를 그대로 사용
                Positioned.fill(
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: 0,
                      minHeight: 0,
                      maxWidth: double.infinity,
                      maxHeight: double.infinity,
                      child: Transform.translate(
                        offset: Offset(-186 * (225.27 / 992), 0),
                        child: SizedBox(
                          width: 1357 * (225.27 / 992),
                          height: 1315 * (55 / 242),
                          child: Image.asset(
                            'assets/Results_box.png',
                            fit: BoxFit.fill,
                            color: accent,
                            colorBlendMode: BlendMode.srcIn,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
