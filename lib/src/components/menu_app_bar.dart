import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/services/analytics_service.dart';
import 'package:figureout/src/services/heart_service.dart';
import '../services/audio_manager.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';
import 'package:figureout/src/services/stage_lock_service.dart';

class Menuappbar extends StatefulWidget implements PreferredSizeWidget {
  /// Use the beige settings gear (for blue / dark backgrounds) instead of the
  /// blue one used on the beige background.
  final bool lightSettingsIcon;
  final double? mainScale;

  const Menuappbar({super.key, this.lightSettingsIcon = false, this.mainScale});

  @override
  Size get preferredSize => const Size.fromHeight(75);

  static double mainTargetSize(double scale) => math.max(48.0, 53.4 * scale);

  @override
  State<Menuappbar> createState() => _MenuappbarState();
}

class _MenuappbarState extends State<Menuappbar> {
  int _hearts = maxHearts;
  int _secondsUntilNext = heartRefillIntervalSec;
  Timer? _timer;

  // 스테이지락
  bool _stageLockEnabled = false;

  Future<void> _loadStageLockState() async {
    final enabled = await StageLockService.isLockEnabled();

    if (!mounted) return;

    setState(() {
      _stageLockEnabled = enabled;
    });
  }

  @override
  void initState() {
    super.initState();
    _refreshHeart();
    if (widget.mainScale == null) _loadStageLockState();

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

  Future<void> _toggleStageLock() async {
    final newValue = !_stageLockEnabled;
    await StageLockService.setLockEnabled(newValue);
    if (!mounted) return;
    setState(() => _stageLockEnabled = newValue);
  }

  VoidCallback? get _musicTap {
    final audio = AudioManager.instance;
    return audio.canChangePreferences && audio.isAllSoundEnabled
        ? () => audio.toggleBGM()
        : null;
  }

  Future<void> _openAchievements() async {
    await context.push('/achievements');
    if (mounted) await _refreshHeart();
  }

  Future<void> _openSettings() async {
    await AnalyticsService.instance.logEvent('Settings_Clicked');
    if (mounted) context.push('/settings');
  }

  Widget _mainHeader(double scale) {
    final dark = ThemeModeScope.of(context);
    final target = Menuappbar.mainTargetSize(scale);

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

  @override
  Widget build(BuildContext context) {
    final scale = widget.mainScale;
    if (scale != null) return _mainHeader(scale);
    final isFull = _hearts >= maxHearts;

    return AppBar(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      automaticallyImplyLeading: false,
      leadingWidth: 0,
      titleSpacing: 0,
      title: Padding(
        padding: const EdgeInsets.only(left: 16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: _hearts > maxHearts
              ? [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _mainHeartBadge(),
                    ),
                  ),
                ]
              : _missionHearts(isFull),
        ),
      ),
      centerTitle: false,
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: GestureDetector(
            onTap: _toggleStageLock,
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: _stageLockEnabled ? Colors.red : Colors.green,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ListenableBuilder(
            listenable: AudioManager.instance,
            builder: (context, _) => GestureDetector(
              onTap: _musicTap,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: ThemeModeScope.of(context)
                      ? const Color(0xFF3A362D)
                      : const Color(0xFFE4E0D3),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  AudioManager.instance.isBgmEnabled
                      ? Icons.music_note_rounded
                      : Icons.music_off_rounded,
                  color: AudioManager.instance.isBgmEnabled
                      ? const Color(0xFFED613D)
                      : Colors.grey,
                  size: 22,
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: GestureDetector(
            onTap: _openSettings,
            child: SvgPicture.asset(
              widget.lightSettingsIcon || ThemeModeScope.of(context)
                  ? 'assets/menu/common/Setting_gear_beige.svg'
                  : 'assets/menu/common/Setting_gear_blue.svg',
              width: 36,
              height: 36,
              fit: BoxFit.contain,
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _missionHearts(bool isFull) => [
    // 하트 아이콘 5개
    Flexible(
      child: FittedBox(
        alignment: Alignment.centerLeft,
        fit: BoxFit.scaleDown,
        child: Row(
          children: List.generate(
            maxHearts,
            (i) => Padding(
              padding: const EdgeInsets.only(right: 2.8),
              child: SvgPicture.asset(
                i < _hearts
                    ? 'assets/menu/common/Heart_full.svg'
                    : 'assets/menu/common/Heart_empty.svg',
                width: 28.8,
                height: 28.8,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ),
    ),
    const SizedBox(width: 6),
    // FULL 또는 카운트다운 배지
    Stack(
      alignment: Alignment.center,
      children: [
        Image.asset(
          isFull ? 'assets/HeartBox_outline.png' : 'assets/HeartBox_filled.png',
          height: 20,
          fit: BoxFit.fitHeight,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            isFull ? 'FULL' : _formatCountdown(_secondsUntilNext),
            style: TextStyle(
              fontFamily: appFontFamily,
              fontSize: minimumUiFontSize,
              fontWeight: FontWeight.w400,
              color: isFull ? const Color(0xFFED613D) : Colors.white,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ],
    ),
    const SizedBox(width: 8),
  ];
}
