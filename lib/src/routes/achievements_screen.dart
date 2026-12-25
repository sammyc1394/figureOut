import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';
import 'package:figureout/src/services/achievement_service.dart';
import '../../word_text.dart';
import 'mission_star.dart';

class AchievementsScreen extends StatefulWidget {
  const AchievementsScreen({super.key});

  @override
  State<AchievementsScreen> createState() => _AchievementsScreenState();
}

class _AchievementsScreenState extends State<AchievementsScreen> {
  static const _orange = Color(0xFFED613D);
  static const _green = Color(0xFF398A63);
  static const _blue = Color(0xFF7BA6C5);

  late Future<List<AchievementProgress>> _progress;
  Achievement? _claiming;
  Achievement? _failed;

  @override
  void initState() {
    super.initState();
    _progress = AchievementService.load();
    AchievementService.revision.addListener(_reload);
  }

  void _reload() => setState(() => _progress = AchievementService.load());

  @override
  void dispose() {
    AchievementService.revision.removeListener(_reload);
    super.dispose();
  }

  Future<void> _claim(Achievement achievement) async {
    if (_claiming != null) return;
    setState(() {
      _claiming = achievement;
      _failed = null;
    });
    try {
      await AchievementService.claim(achievement);
    } catch (error, stack) {
      _failed = achievement;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          context: ErrorDescription('claiming ${achievement.id}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _claiming = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = ThemeModeScope.of(context);
    final ink = dark ? Colors.white : appInkColor;
    final style = TextStyle(
      fontFamily: appFontFamily,
      color: ink,
      fontSize: 20,
    );
    return Scaffold(
      backgroundColor: Color(dark ? darkBgColor : bgColor),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 16, 4),
              child: Row(
                children: [
                  IconButton(
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/');
                      }
                    },
                    icon: Image.asset(
                      'assets/menu/common/icon_arrow_back_DT_xxhdpi.png',
                      width: 28,
                      height: 28,
                      color: dark ? Colors.white : Colors.black,
                      excludeFromSemantics: true,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: WordText(
                      i18n.t('achievement_title'),
                      style: style.copyWith(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<List<AchievementProgress>>(
                future: _progress,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(child: Icon(Icons.error_outline, color: ink));
                  }
                  final rows = snapshot.data;
                  if (rows == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final earned = rows.where((row) => row.earnedDate != null);
                  final pending = rows.where((row) => row.earnedDate == null);
                  int hearts(Iterable<AchievementProgress> items) => items
                      .fold<int>(0, (sum, row) => sum + row.achievement.reward);
                  final progress = '${earned.length} / ${rows.length}';
                  return ListView(
                    padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: LinearProgressIndicator(
                              // Keep a small starting mark even at zero.
                              value: earned.isEmpty
                                  ? 0.04
                                  : earned.length / rows.length,
                              semanticsValue: progress,
                              color: _green,
                              backgroundColor: _blue.withValues(alpha: 0.32),
                              minHeight: 10,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          const SizedBox(width: 16),
                          WordText(progress, style: style),
                          const SizedBox(width: 16),
                          SvgPicture.asset(
                            'assets/menu/common/Main_heart.svg',
                            width: 21,
                          ),
                          const SizedBox(width: 5),
                          WordText(
                            '${hearts(earned)} / ${hearts(rows)}',
                            style: style.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      for (final row in earned.followedBy(pending)) ...[
                        _entry(row, style),
                        Divider(color: ink.withValues(alpha: 0.14)),
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _entry(AchievementProgress row, TextStyle style) {
    final item = row.achievement;
    final earned = row.earnedDate != null;
    final title = item == Achievement.tutorial
        ? i18n.t('achievement_tutorial_completed')
        : i18n
              .t('achievement_visit_days')
              .replaceAll('{count}', '${item.goal}');
    final claimKey = item.reward == 1
        ? 'achievement_claim_reward_one'
        : 'achievement_claim_reward_other';
    final claimLabel = i18n.t(claimKey).replaceAll('{count}', '${item.reward}');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          MissionStar(filled: earned, width: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WordText(
                  title,
                  style: style.copyWith(fontWeight: FontWeight.w700),
                ),
                WordText(
                  row.earnedDate ?? '${row.current} / ${item.goal}',
                  style: style.copyWith(fontSize: 17),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (row.claimed)
            const SizedBox(
              width: 78,
              child: Icon(Icons.check_circle, color: _green, size: 30),
            )
          else
            TextButton(
              onPressed: earned && _claiming == null
                  ? () => _claim(item)
                  : null,
              style: TextButton.styleFrom(
                minimumSize: const Size(78, 48),
                backgroundColor: _orange,
                disabledBackgroundColor: earned
                    ? _orange
                    : pentagonColor.withValues(alpha: 0.22),
                foregroundColor: appInkColor,
                disabledForegroundColor: earned
                    ? appInkColor
                    : style.color!.withValues(alpha: 0.75),
                side: BorderSide(
                  color: _orange.withValues(alpha: earned ? 1.0 : 0.38),
                  width: 1.5,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: Semantics(
                label: earned ? claimLabel : '+${item.reward}',
                excludeSemantics: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_failed == item)
                      const Icon(Icons.error_outline)
                    else
                      SvgPicture.asset(
                        'assets/menu/common/Main_heart.svg',
                        width: 22,
                        colorFilter: ColorFilter.mode(
                          earned ? const Color(bgColor) : _orange,
                          BlendMode.srcIn,
                        ),
                      ),
                    const SizedBox(width: 4),
                    Text(
                      '+${item.reward}',
                      style: TextStyle(fontFamily: appFontFamily, fontSize: 20),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
