import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';
import 'package:figureout/src/services/analytics_service.dart';
import 'package:figureout/src/services/heart_service.dart';

class MenuAppBar extends StatefulWidget implements PreferredSizeWidget {
  MenuAppBar.fromContext(BuildContext context, {super.key})
    : scale = _scaleFor(MediaQuery.sizeOf(context)),
      _safeTop = MediaQuery.paddingOf(context).top;

  final double scale;
  final double _safeTop;

  static double _scaleFor(Size size) =>
      math.min(size.width / 375, size.height / 812);

  double get _targetSize => math.max(48.0, 53.4 * scale);

  // Figma의 아이콘 중심(y=92.7)을 맞추되 상태 표시줄과 겹치지 않게 한다.
  double get _topGap =>
      math.max(0.0, 92.7 * scale - _targetSize / 2 - _safeTop);

  @override
  Size get preferredSize => Size.fromHeight(
    math.max(75 + math.max(0.0, 74 * scale - _safeTop), _topGap + _targetSize),
  );

  @override
  State<MenuAppBar> createState() => _MenuAppBarState();
}

class _MenuAppBarState extends State<MenuAppBar> {
  int _hearts = maxHearts;
  int _secondsUntilNext = heartRefillIntervalSec;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refreshHeart();

    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refreshHeart());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refreshHeart() async {
    final state = await HeartService.refresh();
    if (!mounted ||
        (_hearts == state.count &&
            _secondsUntilNext == state.secondsUntilNext)) {
      return;
    }
    setState(() {
      _hearts = state.count;
      _secondsUntilNext = state.secondsUntilNext;
    });
  }

  String _formatCountdown(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  double get _badgeWidth => _hearts > maxHearts ? 132 : 99;

  Widget _mainHeartBadge() {
    final extra = _hearts - maxHearts;
    final status = extra > 0
        ? 'FULL+$extra'
        : extra == 0
        ? 'FULL'
        : _formatCountdown(_secondsUntilNext);
    const label = TextStyle(
      fontFamily: 'GaeguHeader',
      fontFamilyFallback: ['Gaegu'],
      fontWeight: FontWeight.w700,
      fontSize: 18,
      height: 23.297 / 18,
      letterSpacing: -0.355,
      color: Color(0xFFED613D),
      decoration: TextDecoration.none,
    );
    return SizedBox(
      width: _badgeWidth,
      height: 37,
      child: Stack(
        children: [
          Positioned(
            left: 23.6,
            top: 4.1,
            width: _badgeWidth - 23.676,
            height: 29.257,
            child: RotatedBox(
              quarterTurns: 2,
              child: SvgPicture.asset(
                'assets/menu/common/Main_outline.svg',
                fit: BoxFit.fill,
              ),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            width: 37.631,
            height: 36.776,
            child: SvgPicture.asset('assets/menu/common/Main_heart.svg'),
          ),
          Positioned(
            left: 8,
            width: 23,
            top: 6,
            height: 23.297,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '$_hearts',
                style: label.copyWith(color: const Color(bgColor)),
              ),
            ),
          ),
          Positioned(
            left: 38,
            width: _badgeWidth - 44,
            top: 7.5,
            height: 23.297,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(status, style: label),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openAchievements() async {
    await context.push('/achievements');
    if (mounted) await _refreshHeart();
  }

  Future<void> _openSettings() async {
    await AnalyticsService.instance.logEvent('Settings_Clicked');
    if (mounted) context.push('/settings');
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final dark = ThemeModeScope.of(context);
    final target = widget._targetSize;

    Widget headerIcon(String asset, double width) {
      return SizedBox.square(
        dimension: target,
        child: Center(
          child: SizedBox(
            width: width * scale,
            child: SvgPicture.asset(
              asset,
              colorFilter: dark
                  ? const ColorFilter.mode(Color(bgColor), BlendMode.srcIn)
                  : null,
            ),
          ),
        ),
      );
    }

    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.only(
            top: widget._topGap,
            left: 21.1 * scale,
            right: math.max(0.0, 38.4 * scale - target / 2),
          ),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: SizedBox(
                    width: _badgeWidth * scale,
                    child: FittedBox(child: _mainHeartBadge()),
                  ),
                ),
              ),
              headerIcon('assets/menu/common/Main_podium.svg', 33.891),
              Semantics(
                button: true,
                label: i18n.t('achievement_title'),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _openAchievements,
                  child: headerIcon('assets/menu/common/Main_star.svg', 36),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _openSettings,
                child: headerIcon(
                  'assets/menu/common/Main_settings.svg',
                  33.522,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
