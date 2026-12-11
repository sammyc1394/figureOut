import '../services/codex_reward_preview.dart';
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
  State<MissionSelectScreen> createState() =>
      _MissionSelectScreenState();
}

class _MissionSelectScreenState extends State<MissionSelectScreen> {
  int? selectedIndex;
  Set<int> clearedMissions = {};

  bool isLoaded = false;
  bool _isNavigating = false;

  static const _missionBg = Color(0xFF8AB9D9);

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
      final key =
          'stage_${widget.stageIndex}_mission_${missionNo}_cleared';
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

  bool _isBossLocked(StageData stage, int missionNo) {
  final isBossMission = stage.missionIsBoss[missionNo] ?? false;
  if (!isBossMission) return false;

  final missionNumbers = stage.missions.keys.toList()..sort();
  final bossIndex = missionNumbers.indexOf(missionNo);

  if (bossIndex <= 0) return false;

  final previousMissionNo = missionNumbers[bossIndex - 1];
  return !clearedMissions.contains(previousMissionNo);
}

  bool _isMissionCleared(int missionNo) {
    return clearedMissions.contains(missionNo);
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ThemeModeScope.of(context);
    final missionBg = isDarkMode ? const Color(darkBgColor) : _missionBg;

    // 사이즈 컴포넌트
    final size = MediaQuery.sizeOf(context);
    final screenHeight = size.height;
    final shortestSide = size.shortestSide;

    final isTablet = shortestSide >= 600;

    final double imageSize =
    (shortestSide * (isTablet ? 0.75 : 0.65)).clamp(220.0, 330.0);

    final stageTitleWidth = imageSize * 0.55;
    final double titleFontSize = (imageSize * 0.11).clamp(10.0, 30.0);

    final arrowSize = shortestSide * 0.05;
    final bottom = screenHeight * 0.075;

    if (!isLoaded) {
      return Scaffold(
        backgroundColor: missionBg,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final stages = widget.stages;
    final stage = stages[widget.stageIndex];
    final missions = stage.missions;
    final missionNumbers = missions.keys.toList()..sort();
    if (missionNumbers.isEmpty && (stage.name.toLowerCase().contains('special') || stage.name.toLowerCase().contains('endless') || stage.name.contains('무한'))) {
      missionNumbers.add(1);
    }

    return Stack(
      children: [
        Positioned.fill(
          child: Container(color: missionBg),
        ),

        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: const Menuappbar(
            backgroundColor: Colors.transparent,
            lightSettingsIcon: true,
          ),
          body: Column(
            children: [
              // Stage label
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 36),
                child: Transform.scale(
                  scale: 1.1,
                  child: SizedBox(
                  width: stageTitleWidth,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      ColorFiltered(
                        colorFilter: const ColorFilter.mode(
                          Colors.white,
                          BlendMode.srcIn,
                        ),
                        child: Image.asset(
                          "assets/menu/stage/stage_name_outline.png",
                          fit: BoxFit.contain,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14.0),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            (stage.name.toLowerCase().contains('special') || (!stage.name.startsWith('s') && !stage.name.startsWith('S') && stage.name.isNotEmpty))
                                ? stage.name
                                : '${i18n.t('stage')} ${widget.stageIndex + 1}',
                            maxLines: 1,
                            style: TextStyle(
                              fontFamily: appFontFamily,
                              fontSize: titleFontSize,
                              fontWeight: FontWeight.w400,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                ),
              ),

              // Mission grid
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 11,
                    mainAxisSpacing: 11,
                    childAspectRatio: 1,
                  ),
                  itemCount: missionNumbers.length,
                  itemBuilder: (context, index) {
                    final missionNo = missionNumbers[index];
                    final isBossMission = stage.missionIsBoss[missionNo] ?? false;
                    final isLocked = _isBossLocked(stage, missionNo);
                    final isCleared = _isMissionCleared(missionNo);

                    final missionTitle = stage.missionTitle[missionNo] ?? '';
                    final isEndlessCard = stage.name.toLowerCase().contains('special') ||
                        stage.name.toLowerCase().contains('endless') ||
                        missionTitle.toLowerCase().contains('special') ||
                        missionTitle.toLowerCase().contains('endless') ||
                        missionTitle.contains('무한');

                    return GestureDetector(
                      onTap: isLocked
                          ? null
                          : () async {
                              if (_isNavigating) return;
                              setState(() => _isNavigating = true);
                              try {
                              // 하트 0개면 입장 차단
                              final prefs = await SharedPreferences.getInstance();
                              final hearts = (prefs.getInt(HeartService.heartsKey) ?? maxHearts).clamp(0, maxHearts);
                              if (!mounted || !context.mounted) return;
                              if (hearts <= 0) {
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
                                return;
                              }

                              setState(() => selectedIndex = index);

                              // 해당 스테이지 최신 데이터 fetch
                              List<StageData> freshStages = widget.stages;
                              if (widget.stageIndex < cachedStageSheetNames.length) {
                                try {
                                  final sheetName = cachedStageSheetNames[widget.stageIndex];
                                  final freshStage = await SheetService()
                                      .fetchSingleStage(sheetName)
                                      .timeout(const Duration(seconds: 5));
                                  if (freshStage != null) {
                                    freshStages = List.of(widget.stages)..[widget.stageIndex] = freshStage;
                                    cachedStages = freshStages;
                                  }
                                } catch (e) {
                                  debugPrint('[Sheet] Stage re-fetch failed, using cached: $e');
                                }
                              }

                              await Future.delayed(const Duration(milliseconds: 300));
                              if (!mounted || !context.mounted) return;

                              if (isEndlessCard) {
                                await context.push('/endless');
                              } else {
                                await context.push(
                                  '/game',
                                  extra: GameRouteArgs(
                                    stages: freshStages,
                                    stageIndex: widget.stageIndex,
                                    missionIndex: missionNo - 1,
                                  ),
                                );
                              }
                              if (mounted) _loadMissionProgress();
                              } finally {
                                if (mounted) setState(() => _isNavigating = false);
                              }
                            },
                      child: Opacity(
                        opacity: isLocked ? 0.45 : 1.0,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.asset(
                                  'assets/StageScreen_box.png',
                                  fit: BoxFit.fill,
                                ),
                              ),
                            ),
                            Positioned.fill(
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final bottomPadding =
                                      constraints.maxHeight * 0.12;
                                  return Padding(
                                    padding: EdgeInsets.only(
                                      bottom: bottomPadding,
                                    ),
                                    child: Align(
                                      alignment: Alignment.bottomCenter,
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Padding(
                                            padding: EdgeInsets.only(
                                              top: isEndlessCard ? 8.0 : 0.0,
                                            ),
                                            child: Text(
                                              isEndlessCard
                                                  ? '∞'
                                                  : (isBossMission ? 'Boss' : '$missionNo'),
                                              style: TextStyle(
                                                fontFamily: appFontFamily,
                                                fontSize: isEndlessCard ? 46 : 40,
                                                fontWeight: FontWeight.w400,
                                                color: Colors.black,
                                                decoration: TextDecoration.none,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          _MissionStars(filled: isCleared),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

              // Back button
              Padding(
                padding: EdgeInsets.only(bottom: bottom, left: arrowSize),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: GestureDetector(
                    onTap: () => context.pop(),
                    child: SvgPicture.asset(
                      'assets/menu/common/Arrow_back_beige.svg',
                      width: 37,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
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
