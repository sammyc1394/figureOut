import 'dart:async';
import 'dart:math' as math;

import 'package:figureout/src/services/sheet_service.dart';
import 'package:figureout/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:figureout/src/config/config.dart';
import '../services/ad_manager.dart';
import '../services/codex_reward_preview.dart';
import '../services/heart_service.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';
import 'package:figureout/src/components/menu_app_bar.dart';
import 'route_args.dart';
import 'no_hearts_overlay.dart';

class MissionSelectScreen extends StatefulWidget {
  final List<StageData> stages;
  final int stageIndex;

  const MissionSelectScreen({
    super.key,
    required this.stages,
    required this.stageIndex,
  });

  @override
  State<MissionSelectScreen> createState() => _MissionSelectScreenState();
}

class _MissionSelectScreenState extends State<MissionSelectScreen> {
  Set<int> clearedMissions = {};

  bool isLoaded = false;
  bool _isNavigating = false;

  @override
  void initState() {
    super.initState();
    _loadMissionProgress();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadMissionProgress();
  }

  Future<void> _loadMissionProgress() async {
    final prefs = await SharedPreferences.getInstance();
    final stage = widget.stages[widget.stageIndex];
    final loaded = <int>{};

    debugPrint('clearedMissions = $loaded');

    for (final missionNo in stage.missions.keys) {
      final key = 'stage_${widget.stageIndex}_mission_${missionNo}_cleared';
      final isCleared = prefs.getBool(key) ?? false;
      if (isCleared) {
        loaded.add(missionNo);
      }
    }

    if (!mounted) return;
    setState(() {
      clearedMissions = loaded;
      isLoaded = true;
    });
  }

  bool _isBossLocked(StageData stage, int missionNo, List<int> missionNumbers) {
    if (stage.missionIsBoss[missionNo] != true) return false;
    final index = missionNumbers.indexOf(missionNo);
    return index > 0 && !clearedMissions.contains(missionNumbers[index - 1]);
  }

  bool _isEndless(String name) {
    final normalized = name.toLowerCase();
    return normalized.contains('special') ||
        normalized.contains('endless') ||
        normalized.contains('무한');
  }

  void _showNoHearts() {
    var previewRewardAccepted = false;
    showGeneralDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (ctx, _, __) => Material(
        color: Colors.transparent,
        child: NoHeartsOverlay(
          onClose: () => Navigator.of(ctx).pop(),
          onWatchAd: () {
            if (codexRewardPreview) {
              if (previewRewardAccepted) return;
              previewRewardAccepted = true;
              Navigator.of(ctx).pop();
              WidgetsBinding.instance.scheduleFrameCallback((_) {
                if (!mounted) return;
                AdManager.instance.showRewardedAd(
                  onUserEarnedReward: () => unawaited(HeartService.addHeart()),
                );
              });
              return;
            }
            AdManager.instance.showRewardedAd(
              onUserEarnedReward: () {
                unawaited(HeartService.addHeart());
              },
              onAdClosed: () async {
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _openMission({required bool endless, int? missionNo}) async {
    if (_isNavigating || ModalRoute.of(context)?.isCurrent != true) return;
    _isNavigating = true;
    late final Future<Object?> route;
    try {
      final prefs = await SharedPreferences.getInstance();
      final hearts = (prefs.getInt(HeartService.heartsKey) ?? maxHearts).clamp(
        0,
        maxHearts,
      );
      if (!mounted) return;
      if (hearts == 0) {
        _showNoHearts();
        return;
      }
      if (endless) {
        route = context.push('/endless');
      } else {
        List<StageData> freshStages = widget.stages;
        if (widget.stageIndex < cachedStageSheetNames.length) {
          try {
            final sheetName = cachedStageSheetNames[widget.stageIndex];
            final freshStage = await SheetService()
                .fetchSingleStage(sheetName)
                .timeout(const Duration(seconds: 5));
            if (freshStage != null) {
              freshStages = List.of(widget.stages)
                ..[widget.stageIndex] = freshStage;
              cachedStages = freshStages;
            }
          } catch (e) {
            debugPrint('[Sheet] Stage re-fetch failed, using cached: $e');
          }
        }
        await Future.delayed(const Duration(milliseconds: 300));
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        route = context.push(
          '/game',
          extra: GameRouteArgs(
            stages: freshStages,
            stageIndex: widget.stageIndex,
            missionIndex: missionNo! - 1,
          ),
        );
      }
    } finally {
      _isNavigating = false;
    }
    await route;
    if (mounted) _loadMissionProgress();
  }

  @override
  Widget build(BuildContext context) {
    final dark = ThemeModeScope.of(context);
    final background = Color(dark ? darkBgColor : bgColor);
    final ink = dark ? Colors.white : appInkColor;
    if (!isLoaded) {
      return Scaffold(
        backgroundColor: background,
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final stage = widget.stages[widget.stageIndex];
    final endlessStage = _isEndless(stage.name);
    final missionNumbers = stage.missions.keys.toList()..sort();
    if (missionNumbers.isEmpty && endlessStage) missionNumbers.add(1);

    final stageNumber = widget.stageIndex + 1;
    final title =
        endlessStage ||
            (stage.name.isNotEmpty && !stage.name.toLowerCase().startsWith('s'))
        ? stage.name
        : '${i18n.t('stage')} $stageNumber';
    final screen = MediaQuery.sizeOf(context);
    final bodyTop = MediaQuery.paddingOf(context).top + 75;
    final gridTop = math.max(82.0, screen.height * 275 / 812 - bodyTop);
    final bottom = screen.height * 43 / 812;

    return Scaffold(
      backgroundColor: background,
      appBar: Menuappbar(lightSettingsIcon: dark),
      body: SafeArea(
        top: false,
        minimum: EdgeInsets.only(bottom: bottom),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = math.min(constraints.maxWidth * 331 / 375, 496.5);
            return Center(
              child: SizedBox(
                width: width,
                child: Column(
                  children: [
                    SizedBox(
                      height: math.min(gridTop, constraints.maxHeight * 0.39),
                      child: Align(
                        alignment: const Alignment(0, 0.4),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            title,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: appFontFamily,
                              fontSize: 32,
                              fontWeight: FontWeight.w400,
                              color: ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        child: _MissionGrid(
                          itemCount: missionNumbers.length,
                          ink: ink,
                          itemBuilder: (index) {
                            final missionNo = missionNumbers[index];
                            final boss = stage.missionIsBoss[missionNo] == true;
                            final locked = _isBossLocked(
                              stage,
                              missionNo,
                              missionNumbers,
                            );
                            final endless =
                                endlessStage ||
                                _isEndless(stage.missionTitle[missionNo] ?? '');
                            return _MissionCell(
                              label: endless ? '∞' : '$missionNo',
                              boss: boss,
                              locked: locked,
                              cleared: clearedMissions.contains(missionNo),
                              ink: ink,
                              onTap: () => _openMission(
                                endless: endless,
                                missionNo: missionNo,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                          icon: SvgPicture.asset(
                            'assets/menu/common/Arrow_back_beige.svg',
                            width: 34,
                            height: 33,
                            colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
                          ),
                          onPressed: () => context.pop(),
                        ),
                        if (!endlessStage)
                          _MiniGameButton(
                            stageNumber: stageNumber,
                            ink: ink,
                            onTap: () => _openMission(endless: true),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

const _missionAssets = 'assets/menu/mission/';

class _MissionGrid extends StatelessWidget {
  const _MissionGrid({
    required this.itemCount,
    required this.ink,
    required this.itemBuilder,
  });

  final int itemCount;
  final Color ink;
  final Widget Function(int index) itemBuilder;

  @override
  Widget build(BuildContext context) {
    if (itemCount == 0) return const SizedBox.shrink();

    const columns = 3;
    final rows = (itemCount + columns - 1) ~/ columns;
    final visibleColumns = math.min(columns, itemCount);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final cellSize = width / columns;
        final lineWidth = width * 3 / 331;

        return Stack(
          children: [
            Column(
              children: [
                for (var row = 0; row < rows; row++)
                  Row(
                    children: [
                      for (var col = 0; col < columns; col++)
                        SizedBox.square(
                          dimension: cellSize,
                          child: row * columns + col < itemCount
                              ? itemBuilder(row * columns + col)
                              : null,
                        ),
                    ],
                  ),
              ],
            ),
            for (var col = 1; col < visibleColumns; col++)
              Positioned(
                left: col * cellSize - lineWidth / 2,
                width: lineWidth,
                top: 0,
                bottom: 0,
                child: _divider(
                  col == 1 ? 'grid_vertical_left' : 'grid_vertical_right',
                ),
              ),
            for (var row = 1; row < rows; row++)
              Positioned(
                left: 0,
                right: 0,
                top: row * cellSize - lineWidth / 2,
                height: lineWidth,
                child: _divider(
                  row.isOdd ? 'grid_horizontal_top' : 'grid_horizontal_bottom',
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _divider(String name) => IgnorePointer(
    child: SvgPicture.asset(
      '$_missionAssets$name.svg',
      fit: BoxFit.fill,
      colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
      excludeFromSemantics: true,
    ),
  );
}

class _MissionCell extends StatelessWidget {
  const _MissionCell({
    required this.label,
    required this.boss,
    required this.locked,
    required this.cleared,
    required this.ink,
    required this.onTap,
  });

  final String label;
  final bool boss;
  final bool locked;
  final bool cleared;
  final Color ink;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: locked ? 0.45 : 1,
      child: Semantics(
        button: true,
        enabled: !locked,
        child: Material(
          color: boss ? const Color(0xFFED613D) : Colors.transparent,
          child: InkWell(
            onTap: locked ? null : onTap,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          color: boss ? const Color(bgColor) : ink,
                          fontSize: 35,
                          fontFamily: appFontFamily,
                          height: 1,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                      _MissionStars(filled: cleared),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniGameButton extends StatelessWidget {
  const _MiniGameButton({
    required this.stageNumber,
    required this.ink,
    required this.onTap,
  });

  final int stageNumber;
  final Color ink;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Mini game',
      button: true,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 143,
          height: 91,
          child: Stack(
            children: [
              Positioned(
                top: 0,
                left: 0,
                child: SvgPicture.asset(
                  '${_missionAssets}mini_game_label.svg',
                  width: 76,
                  height: 68,
                  colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
                  excludeFromSemantics: true,
                ),
              ),
              Positioned(
                top: 9,
                right: 0,
                child: stageNumber == 1
                    ? SvgPicture.asset(
                        '${_missionAssets}mini_game_stage_1.svg',
                        width: 65,
                        height: 82,
                        excludeFromSemantics: true,
                      )
                    : Image.asset(
                        'assets/menu/stage/stage_${(stageNumber - 1) % 7 + 1}.webp',
                        width: 65,
                        height: 82,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.high,
                        excludeFromSemantics: true,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Three hand-drawn stars laid out as in the Figma design (center star larger,
/// side stars rotated). [filled] picks the gold or the blue set.
class _MissionStars extends StatelessWidget {
  final bool filled;

  const _MissionStars({required this.filled});

  static const _dir = 'assets/menu/mission/';

  @override
  Widget build(BuildContext context) {
    final color = filled ? 'gold' : 'blue';

    return SizedBox(
      width: 80,
      height: 30,
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: 75,
          height: 29,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Center the painted SVG outlines after rotating the side stars.
              Positioned(
                left: 2.13,
                top: 9.125,
                child: Transform.rotate(
                  angle: -8.8 * math.pi / 180,
                  child: SvgPicture.asset('${_dir}Star_${color}_left.svg'),
                ),
              ),
              Positioned(
                left: 24.73,
                top: 0.36,
                child: SvgPicture.asset('${_dir}Star_${color}_center.svg'),
              ),
              Positioned(
                left: 52.91,
                top: 7.345,
                child: Transform.rotate(
                  angle: 29.93 * math.pi / 180,
                  child: SvgPicture.asset('${_dir}Star_${color}_right.svg'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
