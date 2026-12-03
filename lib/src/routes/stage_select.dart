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

  final List<String> stagesSVG = [
    "assets/menu/stage/stage_1.png",
    "assets/menu/stage/stage_2.png",
    "assets/menu/stage/stage_3.png",
    "assets/menu/stage/stage_4.png",
    "assets/menu/stage/stage_5.png",
    "assets/menu/stage/stage_6.png",
    "assets/menu/stage/stage_7.png",
  ];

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
      // The next artwork is centered at approximately x=366 in frame 2214.
      viewportFraction: 0.476,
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
    final stageTitleWidth = 150 * scale;
    final stageTitleHeight = 56 * scale;
    final titleFontSize = 30 * scale;

    final indicatorSize = (shortestSide * 0.028).clamp(10.0, 16.0);
    final indicatorGap = shortestSide * 0.010;

    final arrowSize = (shortestSide * 0.095).clamp(36.0, 52.0);
    final rightSpacerWidth = arrowSize;
    final menuBar = Menuappbar(
      onStageLockChanged: (enabled) {
        setState(() => _stageLockEnabled = enabled);
      },
    );
    final menuTopGap = math.max(
      0.0,
      74 * scale - MediaQuery.paddingOf(context).top,
    );

    return Stack(
      children: [
        Positioned.fill(
          child: Container(color: Color(isDarkMode ? darkBgColor : bgColor)),
        ),

        Positioned.fill(
          child: Opacity(
            opacity: 0.50,
            child: Image.asset(grainTexture, fit: BoxFit.cover),
          ),
        ),

        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: PreferredSize(
            preferredSize: Size.fromHeight(
              menuBar.preferredSize.height + menuTopGap,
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
              final footerTop = atY(734) - arrowSize / 2;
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
                        final svgPath = stagesSVG[index % stagesSVG.length];
                        final isSelected = index == _currentIndex;

                        final stageNumber = index + 1;
                        final stageName = stages[index].name;

                        final isSpecialStage = stageName.toLowerCase().contains(
                          'special',
                        );

                        final isLocked =
                            !isSpecialStage &&
                            _stageLockEnabled &&
                            !StageLockService.isUnlockedWithStageLock(
                              stageNumber,
                              _highestClearedStage,
                            );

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
                                  '/missions',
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
                            opacity: isSelected ? 1.0 : 0.4,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned.fill(
                                  child: _stageArtwork(
                                    index: index,
                                    selected: isSelected,
                                    top:
                                        atY(
                                          isSelected ? _artCenterY(index) : 436,
                                        ) -
                                        carouselTop,
                                    scale: scale,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Image.asset(
                                          isLocked
                                              ? svgPath.replaceFirst(
                                                  '.png',
                                                  '_locked.png',
                                                )
                                              : svgPath,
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
                                  top:
                                      atY(589) -
                                      carouselTop -
                                      stageTitleHeight / 2,
                                  left: 0,
                                  right: 0,
                                  child: Center(
                                    child: AnimatedOpacity(
                                      duration: const Duration(
                                        milliseconds: 200,
                                      ),
                                      opacity: isSelected ? 1.0 : 0.0,
                                      child: SizedBox(
                                        width: stageTitleWidth,
                                        height: stageTitleHeight,
                                        child: Stack(
                                          alignment: Alignment.center,
                                          children: [
                                            isDarkMode
                                                ? ColorFiltered(
                                                    colorFilter:
                                                        const ColorFilter.mode(
                                                          Colors.white,
                                                          BlendMode.srcIn,
                                                        ),
                                                    child: Image.asset(
                                                      "assets/menu/stage/stage_name_outline.png",
                                                      fit: BoxFit.contain,
                                                    ),
                                                  )
                                                : Image.asset(
                                                    "assets/menu/stage/stage_name_outline.png",
                                                    fit: BoxFit.contain,
                                                  ),
                                            Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 14.0,
                                                  ),
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Text(
                                                  (stages[index].name
                                                              .toLowerCase()
                                                              .contains(
                                                                'special',
                                                              ) ||
                                                          (!stages[index].name
                                                                  .startsWith(
                                                                    's',
                                                                  ) &&
                                                              !stages[index]
                                                                  .name
                                                                  .startsWith(
                                                                    'S',
                                                                  ) &&
                                                              stages[index]
                                                                  .name
                                                                  .isNotEmpty))
                                                      ? stages[index].name
                                                      : '${i18n.t('stage')} ${index + 1}',
                                                  maxLines: 1,
                                                  style: TextStyle(
                                                    fontSize: titleFontSize,
                                                    fontWeight: FontWeight.w400,
                                                    fontFamily: appFontFamily,
                                                    color: isDarkMode
                                                        ? Colors.white
                                                        : Colors.black,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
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
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: indicatorGap,
                                      ),
                                      child: SvgPicture.asset(
                                        _currentIndex == index
                                            ? "assets/menu/stage/carousel_selected.svg"
                                            : "assets/menu/stage/carousel_notSelected.svg",
                                        width: indicatorSize,
                                        height: indicatorSize,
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

  // The three selected artwork placements in Figma frames 2214, 2212 and 2211.
  static double _artCenterY(int index) => switch (index) {
    0 => 368.1,
    1 => 399.4,
    2 => 350.3,
    _ => 380,
  };

  Widget _stageArtwork({
    required int index,
    required bool selected,
    required double top,
    required double scale,
    required Widget child,
  }) {
    // These boxes include the transparent pixels around the existing PNGs.
    final size = switch (index) {
      0 => const Size(233.5, 294.9),
      1 => const Size(257.6, 227.0),
      2 => const Size(253.0, 333.1),
      _ => const Size(220, 260),
    };
    final width = size.width * scale;
    final height = size.height * scale;
    final offsetX = selected && index == 1 ? -8.5 * scale : 0.0;
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedPositioned(
            duration: const Duration(milliseconds: 250),
            left: (constraints.maxWidth - width) / 2 + offsetX,
            top: top - height / 2,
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
