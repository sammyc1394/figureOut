import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:figureout/src/services/heart_service.dart';

enum Achievement {
  tutorial('tutorial_completed', 1),
  visit2('visit_days_2', 2),
  visit3('visit_days_3', 3),
  visit5('visit_days_5', 5),
  visit7('visit_days_7', 7),
  visit14('visit_days_14', 14),
  visit30('visit_days_30', 30, reward: 2);

  const Achievement(this.id, this.goal, {this.reward = 1});

  final String id;
  final int goal;
  final int reward;
}

typedef AchievementProgress = ({
  Achievement achievement,
  int current,
  String? earnedDate,
  bool claimed,
});

class AchievementService {
  static String get _visitsKey => '${HeartService.heartsKey}_visit_dates';
  static String get _tutorialKey => '${HeartService.heartsKey}_tutorial_date';
  static final revision = ValueNotifier<int>(0);

  static String get _today => DateTime.now().toIso8601String().split('T').first;

  static Future<void> recordVisit() => _record(tutorial: false);
  static Future<void> completeTutorial() => _record(tutorial: true);

  static Future<void> _record({required bool tutorial}) async {
    try {
      await _save(tutorial: tutorial);
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          context: ErrorDescription('recording achievement progress'),
        ),
      );
    }
  }

  static Future<void> _save({required bool tutorial}) async {
    final today = _today;
    final prefs = await SharedPreferences.getInstance();
    try {
      if (tutorial) {
        if (prefs.containsKey(_tutorialKey)) return;
        if (!await prefs.setString(_tutorialKey, today)) {
          throw StateError('Failed to save tutorial completion');
        }
      } else {
        final visits = prefs.getStringList(_visitsKey) ?? <String>[];
        if (visits.contains(today) ||
            visits.length >= Achievement.visit30.goal) {
          return;
        }
        if (!await prefs.setStringList(_visitsKey, [...visits, today])) {
          throw StateError('Failed to save visit date');
        }
      }
    } catch (_) {
      await prefs.reload();
      rethrow;
    }
    revision.value++;
  }

  static Future<List<AchievementProgress>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final wallet = await HeartService.refresh();
    final dates = prefs.getStringList(_visitsKey) ?? const <String>[];
    final tutorial = prefs.getString(_tutorialKey);
    return Achievement.values.map((achievement) {
      final isTutorial = achievement == Achievement.tutorial;
      final goal = achievement.goal;
      final current = isTutorial
          ? (tutorial == null ? 0 : 1)
          : math.min(dates.length, goal);
      return (
        achievement: achievement,
        current: current,
        earnedDate: isTutorial
            ? tutorial
            : (current == goal ? dates[goal - 1] : null),
        claimed: wallet.claimedAchievements.contains(achievement.id),
      );
    }).toList();
  }

  static Future<void> claim(Achievement achievement) async {
    final row = (await load()).firstWhere((a) => a.achievement == achievement);
    if (row.earnedDate == null || row.claimed) return;
    await HeartService.addBonusHearts(
      achievement.reward,
      achievementId: achievement.id,
    );
    revision.value++;
  }
}
