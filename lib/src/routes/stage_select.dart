import 'dart:math' as math;

import 'package:figureout/src/components/menu_app_bar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/services/analytics_service.dart';
import 'package:figureout/src/services/sheet_service.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';
import 'package:figureout/src/services/stage_lock_service.dart';
import 'route_args.dart';

class StageSelectScreen extends StatefulWidget {
  final List<StageData> stages;
  final int initialStageIndex;

  const StageSelectScreen({
    super.key,
    required this.stages,
    this.initialStageIndex = 0,
  });

  @override
  State<StageSelectScreen> createState() => _StageSelectScreenState();
}

class _StageSelectScreenState extends State<StageSelectScreen> {
  late int _currentIndex;
  late final PageController _pageController;

  int _highestClearedStage = 0;
  bool _stageLockEnabled = false;

  static const _stageArtworkCount = 7;

  Future<void> _loadStageLockState() async {
    final highestClearedStage = await StageLockService.getHighestClearedStage();

    final stageLockEnabled = await StageLockService.isLockEnabled();

    if (!mounted) return;

    setState(() {
      _highestClearedStage = highestClearedStage;
      _stageLockEnabled = stageLockEnabled;
    });
  }

  @override
  void initState() {
    super.initState();

    _currentIndex = widget.initialStageIndex;
    _pageController = PageController(
      initialPage: widget.initialStageIndex,
      // Stage 2 양옆 미리보기 중심 간격 (Figma 375px 기준).
      viewportFraction: 207 / 375,
    );

    _loadStageLockState();
  }

  @override
  void didUpdateWidget(covariant StageSelectScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadStageLockState();
    // go('/stages') 재진입 시 State가 재사용되면 initState가 다시 호출되지 않으므로,
    // initialStageIndex가 바뀌면 해당 스테이지로 강제 이동시킨다.
    if (widget.initialStageIndex != oldWidget.initialStageIndex &&
        widget.initialStageIndex != _currentIndex) {
      _currentIndex = widget.initialStageIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pageController.hasClients) {
          _pageController.jumpToPage(widget.initialStageIndex);
        }
      });
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ThemeModeScope.of(context);
    final stages = widget.stages;

    final size = MediaQuery.sizeOf(context);
    final screenHeight = size.height;
    final shortestSide = size.shortestSide;

    final scale = math.min(size.width / 375, screenHeight / 812);
    final lockInnerSize = 122 * scale;
    final titleFontSize = 32 * scale;
    final indicatorSize = 9 * scale;
    final indicatorGap = 2.9 * scale;
    final ink = isDarkMode ? Colors.white : appInkColor;

    final arrowSize = (shortestSide * 0.095).clamp(36.0, 52.0);
    final rightSpacerWidth = arrowSize;
    final menuBar = Menuappbar(mainScale: scale);
    final safeTop = MediaQuery.paddingOf(context).top;
    final targetSize = Menuappbar.mainTargetSize(scale);
    // Figma Main 기준 아이콘 중심은 y=92.7, 본문 시작 위치는 유지한다.
    final menuTopGap = math.max(0.0, 92.7 * scale - targetSize / 2 - safeTop);

    return Stack(
      children: [
        Positioned.fill(
          child: Container(
            color: Color(isDarkMode ? darkBgColor : stageSelectBgColor),
          ),
        ),

        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: PreferredSize(
            preferredSize: Size.fromHeight(
              math.max(
                menuBar.preferredSize.height +
                    math.max(0.0, 74 * scale - safeTop),
                menuTopGap + targetSize,
              ),
            ),
            child: Padding(
              padding: EdgeInsets.only(top: menuTopGap),
              child: menuBar,
            ),
          ),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final bodyTop = screenHeight - constraints.maxHeight;
              double atY(double y) => screenHeight * y / 812 - bodyTop;
              final carouselTop = math.max(0.0, atY(145));
              final footerHeight = math.max(48.0, arrowSize);
              final footerTop = math.min(
                atY(754) - footerHeight / 2,
                constraints.maxHeight -
                    MediaQuery.paddingOf(context).bottom -
                    footerHeight,
              );
              return Stack(
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: carouselTop,
                    height: math.max(0.0, footerTop - carouselTop),
                    child: PageView.builder(
                      controller: _pageController,
                      scrollBehavior: ScrollConfiguration.of(context).copyWith(
                        dragDevices: {
                          ...ScrollConfiguration.of(context).dragDevices,
                          PointerDeviceKind.mouse,
                        },
                      ),
                      clipBehavior: Clip.none,
                      itemCount: stages.length,
                      onPageChanged: (index) {
                        setState(() => _currentIndex = index);
                      },
                      itemBuilder: (context, index) {
                        final isSelected = index == _currentIndex;

                        final stageNumber = index + 1;
                        final stageName = stages[index].name;

                        final isSpecialStage = stageName.toLowerCase().contains(
                          'special',
                        );
                        final useStageName =
                            isSpecialStage ||
                            (stageName.isNotEmpty &&
                                !stageName.toLowerCase().startsWith('s'));

                        final isLocked =
                            !isSpecialStage &&
                            _stageLockEnabled &&
                            !StageLockService.isUnlockedWithStageLock(
                              stageNumber,
                              _highestClearedStage,
                            );
                        final artworkNumber = index % _stageArtworkCount + 1;
                        final artworkSuffix = isLocked ? '_locked' : '';
                        final artworkPath =
                            'assets/menu/stage/stage_$artworkNumber$artworkSuffix.webp';

                        return GestureDetector(
                          onTap: () async {
                            if (!isSpecialStage) {
                              final isUnlocked =
                                  await StageLockService.isStageUnlocked(
                                    stageNumber,
                                  );

                              if (!isUnlocked) {
                                return;
                              }
                            }

                            if (!context.mounted) return;

                            context
                                .push(
                                  '/missions?stage=$index',
                                  extra: MissionRouteArgs(
                                    stages: stages,
                                    stageIndex: index,
                                  ),
                                )
                                .then((_) => _loadStageLockState());

                            await AnalyticsService.instance.logEvent(
                              'Stage_Clicked',
                              properties: {'stage_number': index},
                            );
                          },
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 250),
                            opacity: isSelected ? 1.0 : 0.3,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned.fill(
                                  child: _stageArtwork(
                                    index: index,
                                    selected: isSelected,
                                    top: atY(_artCenterY(index)) - carouselTop,
                                    scale: scale,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Image.asset(
                                          artworkPath,
                                          width: double.infinity,
                                          height: double.infinity,
                                          fit: BoxFit.contain,
                                          filterQuality: FilterQuality.high,
                                        ),

                                        if (isLocked)
                                          Image.asset(
                                            'assets/menu/common/Locked_graphic.png',
                                            width: lockInnerSize,
                                            height: lockInnerSize,
                                            fit: BoxFit.contain,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: atY(590) - carouselTop - 22 * scale,
                                  left: 0,
                                  right: 0,
                                  height: 44 * scale,
                                  child: AnimatedOpacity(
                                    duration: const Duration(milliseconds: 200),
                                    opacity: isSelected ? 1 : 0,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        useStageName
                                            ? stageName
                                            : '${i18n.t('stage')} $stageNumber',
                                        maxLines: 1,
                                        style: TextStyle(
                                          fontSize: titleFontSize,
                                          fontWeight: FontWeight.w400,
                                          fontFamily: appFontFamily,
                                          color: ink,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                  Positioned(
                    top: footerTop,
                    left: 0,
                    right: 0,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: GestureDetector(
                            onTap: () => context.canPop()
                                ? context.pop()
                                : context.go('/'),
                            child: SvgPicture.asset(
                              "assets/menu/common/Arrow_prev.svg",
                              width: arrowSize,
                              height: arrowSize,
                            ),
                          ),
                        ),

                        Expanded(
                          child: Center(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: List.generate(stages.length, (index) {
                                  return GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      _pageController.animateToPage(
                                        index,
                                        duration: const Duration(
                                          milliseconds: 300,
                                        ),
                                        curve: Curves.easeOutCubic,
                                      );
                                    },
                                    child: SizedBox(
                                      width: indicatorSize + 2 * indicatorGap,
                                      height: footerHeight,
                                      child: Center(
                                        child: Container(
                                          width: indicatorSize,
                                          height: indicatorSize,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: _currentIndex == index
                                                ? ink
                                                : null,
                                            border: Border.all(
                                              color: ink,
                                              width: 2.2 * scale,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ),
                          ),
                        ),

                        SizedBox(width: rightSpacerWidth),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  // Figma 2214, 2212, 2211의 중앙 도형과 양옆 미리보기 중심.
  double _artCenterY(int index) {
    if (index != _currentIndex) {
      return switch (index) {
        0 => 428.3,
        1 => 444.9,
        2 => 423.4,
        3 => 460.7,
        _ => 436,
      };
    }
    return switch (index) {
      0 => 377.8,
      1 => 408,
      2 => 368.7,
      _ => 393,
    };
  }

  Widget _stageArtwork({
    required int index,
    required bool selected,
    required double top,
    required double scale,
    required Widget child,
  }) {
    final size = switch (index) {
      0 => const Size(231.5, 289.8),
      1 => const Size(253.94, 224.76),
      2 => const Size(237, 310.2),
      3 when !selected => const Size(264, 195),
      _ => const Size(220, 260),
    };
    final width = size.width * scale;
    final height = size.height * scale;
    final artworkTop = top - height / 2;
    final offsetX =
        (switch ((_currentIndex, index)) {
          (0, 1) => -10.9,
          (1, 1) => -8.0,
          (2, 1) => 27.0,
          (2, 3) => -30.5,
          _ => 0.0,
        }) *
        scale;
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedPositioned(
            duration: const Duration(milliseconds: 250),
            left: (constraints.maxWidth - width) / 2 + offsetX,
            top: artworkTop,
            width: width,
            height: height,
            child: AnimatedScale(
              duration: const Duration(milliseconds: 250),
              scale: selected ? 1 : 0.5,
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}
