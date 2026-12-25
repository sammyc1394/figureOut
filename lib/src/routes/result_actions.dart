import 'package:figureout/src/config/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Shared pause and mission actions on the 375-wide design canvas.
class ResultActions extends StatelessWidget {
  const ResultActions({
    super.key,
    required this.onMenu,
    required this.onPrimary,
    required this.onRetry,
    required this.iconColor,
    required this.buttonColor,
    required this.labelColor,
    required this.label,
    this.showAdBadge = false,
  });

  final VoidCallback onMenu;
  final VoidCallback? onPrimary;
  final VoidCallback onRetry;
  final Color iconColor;
  final Color buttonColor;
  final Color labelColor;
  final String label;
  final bool showAdBadge;

  static const _dir = 'assets/menu/common/';
  static const height = 58.0;

  Widget _icon(String name, VoidCallback onTap) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: SizedBox.square(
      dimension: height,
      child: Center(
        child: SvgPicture.asset(
          '$_dir$name.svg',
          width: 47,
          height: 49,
          colorFilter: ColorFilter.mode(iconColor, BlendMode.srcIn),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontFamily: appFontFamily,
      fontSize: showAdBadge ? 25 : 30,
      fontWeight: FontWeight.w400,
      color: labelColor,
      decoration: TextDecoration.none,
    );
    return SizedBox(
      width: 375,
      height: height,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _icon('Result_exit', onMenu),
          const SizedBox(width: 15),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPrimary,
            child: SizedBox(
              width: 160,
              height: height,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  RotatedBox(
                    quarterTurns: 2,
                    child: SvgPicture.asset(
                      '${_dir}Result_next_pill.svg',
                      width: 160,
                      height: 51,
                      fit: BoxFit.fill,
                      colorFilter: ColorFilter.mode(
                        onPrimary == null
                            ? buttonColor.withValues(alpha: 0.45)
                            : buttonColor,
                        BlendMode.srcIn,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (showAdBadge) ...[
                            Container(
                              alignment: Alignment.center,
                              width: 30,
                              height: 20,
                              decoration: BoxDecoration(
                                color: appInkColor,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                'AD',
                                style: style.copyWith(fontSize: 16),
                              ),
                            ),
                            const SizedBox(width: 5),
                          ],
                          Text(label, maxLines: 1, style: style),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 15),
          _icon('Result_replay', onRetry),
        ],
      ),
    );
  }
}
