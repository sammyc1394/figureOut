import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';
import 'package:figureout/src/services/achievement_service.dart';
import '../../word_text.dart';

class AchievementsScreen extends StatefulWidget {
  const AchievementsScreen({super.key});

  @override
  State<AchievementsScreen> createState() => _AchievementsScreenState();
}

class _AchievementsScreenState extends State<AchievementsScreen> {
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
                      'assets/Back_button_beige.png',
                      width: 37,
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
                  return ListView(
                    padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: LinearProgressIndicator(
                              value: earned.length / rows.length,
                              color: const Color(0xFF398A63),
                              backgroundColor: ink.withValues(alpha: 0.12),
                              minHeight: 10,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          const SizedBox(width: 16),
                          WordText(
                            '${earned.length} / ${rows.length}',
                            style: style,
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
          SvgPicture.asset(
            earned
                ? 'assets/menu/mission/Star_gold_center.svg'
                : 'assets/menu/mission/Star_blue_center.svg',
            width: 30,
            colorFilter: earned
                ? null
                : ColorFilter.mode(
                    style.color!.withValues(alpha: 0.45),
                    BlendMode.srcIn,
                  ),
          ),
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
              child: Icon(Icons.check, color: Color(0xFF398A63)),
            )
          else
            TextButton(
              onPressed: earned && _claiming == null
                  ? () => _claim(item)
                  : null,
              style: TextButton.styleFrom(
                minimumSize: const Size(78, 48),
                backgroundColor: style.color!.withValues(alpha: 0.08),
                foregroundColor: style.color,
                disabledForegroundColor: style.color!.withValues(alpha: 0.55),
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
                        colorFilter: earned
                            ? null
                            : ColorFilter.mode(
                                style.color!.withValues(alpha: 0.35),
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
