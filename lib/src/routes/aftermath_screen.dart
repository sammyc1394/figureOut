import 'dart:math' as math;
import 'dart:ui';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/services/ad_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../word_text.dart';

class AftermathOverlayWidget extends StatefulWidget {
  final StageResult result;
  final int starCount;
  final int stgIndex;
  final int msnIndex;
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
      filter: isSuccess
          ? ImageFilter.blur(sigmaX: 6, sigmaY: 6)
          : ImageFilter.blur(sigmaX: 1.5, sigmaY: 1.5),
      child: Container(
        color: isSuccess
            ? Colors.black.withValues(alpha: 0.25)
            : const Color(0xFF232323).withValues(alpha: 0.8),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final base = constraints.biggest.shortestSide;
              return Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: SizedBox(
                    width: base * _ResultPanel.widthRatio,
                    child: FittedBox(
                      fit: BoxFit.fitWidth,
                      child: ListenableBuilder(
                        listenable: AdManager.instance,
                        builder: (context, _) => _ResultPanel(
                          success: isSuccess,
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
  final String stageLabel;
  final int starCount;
  final VoidCallback onMenu;
  final VoidCallback? onPrimary;
  final VoidCallback onRetry;

  const _ResultPanel({
    required this.success,
    required this.stageLabel,
    required this.starCount,
    required this.onMenu,
    required this.onPrimary,
    required this.onRetry,
  });

  static const widthRatio = 351 / 375;
  static const _w = 351.0;
  static const _h = 341.36035;
  static const _dir = 'assets/menu/common/';
  static const _ribbon = Color(0xFFE4E0D3);
  static const _emptyStar = Color(0xFFB5B1A8);

  static const _copyWidth = 305.0;
  static TextStyle get _headingStyle => TextStyle(
    fontFamily: appFontFamily,
    fontSize: 35,
    color: Color(0xFF232323),
    decoration: TextDecoration.none,
  );
  static TextStyle get _descriptionStyle => TextStyle(
    fontFamily: appFontFamily,
    fontSize: minimumUiFontSize,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.15,
    color: Color(0xFF232323),
    decoration: TextDecoration.none,
  );

  double _textHeight(BuildContext context, String text, TextStyle style) {
    final defaults = DefaultTextStyle.of(context);
    final painter = TextPainter(
      text: TextSpan(text: text, style: defaults.style.merge(style)),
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

  Widget _tapIcon(
    String name,
    double l,
    double t,
    double w,
    double h,
    double ox,
    double oy,
    VoidCallback onTap,
  ) {
    const pad = 8.0;
    return Positioned(
      left: l - pad,
      top: t - pad,
      width: w + pad * 2,
      height: h + pad * 2,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(left: pad + ox, top: pad + oy, child: _svg(name)),
          ],
        ),
      ),
    );
  }

  Widget _star(int index, Widget Function(Color? tint) build) =>
      build(index < starCount ? null : _emptyStar);

  @override
  Widget build(BuildContext context) {
    final headingStyle = _headingStyle;
    final descriptionStyle = _descriptionStyle;
    final heading = i18n.t(success ? 'level_completed' : 'almost_there');
    final headingTop = success ? 189.18 : 167.18;
    final headingHeight = math.max(
      48.0,
      _textHeight(context, heading, headingStyle),
    );
    final description = success ? null : i18n.t('resume_description');
    final descriptionTop = headingTop + headingHeight;
    final descriptionBottom = description == null
        ? descriptionTop
        : descriptionTop + _textHeight(context, description, descriptionStyle);
    final extraHeight = math.max(0.0, descriptionBottom + 12 - 260.91);

    // Figma 좌표 원점: 리본 왼쪽 위 (12, 235.32)
    return SizedBox(
      width: _w,
      height: _h + extraHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 카드
          Positioned(
            left: 17.64,
            top: 50.69,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: SvgPicture.asset(
                '${_dir}Result_card.svg',
                width: 315.655,
                height: 292.967 + extraHeight,
                fit: BoxFit.fill,
              ),
            ),
          ),

          Positioned(
            left: 23.5,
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
              left: 136.18,
              top: 90.13,
              child: _svg('Result_broken_heart'),
            ),
            Positioned(
              left: 23.5,
              top: descriptionTop,
              width: _copyWidth,
              child: WordText(
                description,
                textAlign: TextAlign.center,
                style: descriptionStyle,
              ),
            ),
          ],

          // Next / Continue
          Positioned(
            left: 99.68,
            top: 260.91 + extraHeight,
            width: 151.1,
            height: 47.1,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onPrimary,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: Transform.rotate(
                      angle: math.pi,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: -1.01,
                            top: -1.19,
                            child: _svg('Result_next_pill'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (success)
                    Text(
                      'Next',
                      style: TextStyle(
                        fontFamily: appFontFamily,
                        fontSize: 30,
                        color: _ribbon,
                        decoration: TextDecoration.none,
                      ),
                    )
                  else ...[
                    Positioned(
                      left: 12.32,
                      top: 0,
                      bottom: 0,
                      width: 27,
                      child: Center(
                        child: Container(
                          width: 27,
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF232323),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            'AD',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: appFontFamily,
                              fontSize: minimumUiFontSize,
                              fontWeight: FontWeight.w400,
                              color: _ribbon,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 42.02,
                      top: 13.3,
                      width: 101.28,
                      height: 20.36,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          i18n.t('continue'),
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: appFontFamily,
                            fontSize: 25,
                            color: _ribbon,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),

          // 나가기 / 다시하기
          _tapIcon(
            'Result_exit',
            44.16,
            266.5 + extraHeight,
            31.947,
            33.794,
            -1.95,
            -3.48,
            onMenu,
          ),
          _tapIcon(
            'Result_replay',
            272.56,
            266.5 + extraHeight,
            31.895,
            33.794,
            -2.87,
            -3.0,
            onRetry,
          ),

          // 별 (왼쪽 → 가운데 → 오른쪽)
          if (success) ...[
            _placed(
              cx: 102.51,
              cy: 147.25,
              innerW: 54.188,
              innerH: 54.928,
              ox: -2.27,
              oy: -1.593,
              deg: -8.8,
              child: _star(0, (t) => _svg('Result_star_left', tint: t)),
            ),
            Positioned(
              left: 131.19,
              top: 92.06,
              child: _star(1, (t) => _svg('Result_star_center', tint: t)),
            ),
            _placed(
              cx: 250.35,
              cy: 144.77,
              innerW: 53.564,
              innerH: 59.89,
              ox: -2.314,
              oy: -1.144,
              deg: 29.93,
              child: _star(2, (t) => _svg('Result_star_right', tint: t)),
            ),
          ],

          // 리본: 꼬리(살짝 기울어짐) → 접힘 → 중앙
          _placed(
            cx: 306.0,
            cy: 47.97,
            innerW: 85.388,
            innerH: 54.994,
            oy: -1.65,
            deg: 5.18,
            flipX: true,
            child: _svg('Result_ribbon_tail_left'),
          ),
          _placed(
            cx: 45.0,
            cy: 47.97,
            innerW: 85.388,
            innerH: 54.994,
            oy: -1.65,
            deg: -5.18,
            child: _svg('Result_ribbon_tail_left'),
          ),
          _placed(
            cx: 273.18,
            cy: 55.0,
            innerW: 27.145,
            innerH: 16.497,
            ox: -1.012,
            oy: -1.5,
            flipX: true,
            child: _svg('Result_ribbon_fold_right'),
          ),
          Positioned(
            left: 63.23,
            top: 53.5,
            child: _svg('Result_ribbon_fold_left'),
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
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Center(
                  child: WordText(
                    stageLabel,
                    style: TextStyle(
                      fontFamily: appFontFamily,
                      fontSize: 35,
                      color: _ribbon,
                      decoration: TextDecoration.none,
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
