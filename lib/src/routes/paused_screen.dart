import 'dart:ui';
import 'package:figureout/src/config/config.dart';
import 'package:flutter/material.dart';
import 'package:figureout/src/routes/result_actions.dart';

class PauseOverlayWidget extends StatelessWidget {
  final VoidCallback onResume;
  final VoidCallback onRetry;
  final VoidCallback onMenu;

  const PauseOverlayWidget({
    super.key,
    required this.onResume,
    required this.onRetry,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 1.5, sigmaY: 1.5),
      child: ColoredBox(
        color: appInkColor.withValues(alpha: 0.8),
        child: SafeArea(
          child: Center(
            child: SizedBox(
              width: MediaQuery.sizeOf(context).shortestSide,
              child: FittedBox(
                fit: BoxFit.fitWidth,
                child: ResultActions(
                  onMenu: onMenu,
                  onPrimary: onResume,
                  onRetry: onRetry,
                  iconColor: const Color(bgColor),
                  buttonColor: const Color(bgColor),
                  labelColor: appInkColor,
                  label: i18n.t('resume'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
