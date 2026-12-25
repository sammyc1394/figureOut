import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

enum StarPosition { left, center, right }

/// Both states share the gold outline. Only the inner path uses currentColor.
class MissionStar extends StatelessWidget {
  const MissionStar({
    super.key,
    required this.filled,
    this.position = StarPosition.center,
    this.width,
  });

  final bool filled;
  final StarPosition position;
  final double? width;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/menu/mission/Star_gold_${position.name}.svg',
      width: width,
      theme: SvgTheme(
        currentColor: filled ? const Color(0xFFF0C400) : Colors.transparent,
      ),
    );
  }
}
