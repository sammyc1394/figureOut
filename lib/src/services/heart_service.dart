import 'package:shared_preferences/shared_preferences.dart';

import 'package:figureout/src/config/config.dart';

import 'codex_reward_preview.dart';

/// 하트 개수/재충전 타이머를 다루는 공용 헬퍼.
class HeartService {
  static String get heartsKey =>
      codexRewardPreview ? 'codex_preview_hearts' : 'hearts';
  static String get nextHeartKey =>
      codexRewardPreview ? 'codex_preview_next_heart_time' : 'next_heart_time';

  /// 광고 시청 보상 등으로 하트를 즉시 지급한다. (기본 1개)
  static Future<void> addHeart({int amount = 1}) async {
    final prefs = await SharedPreferences.getInstance();
    int hearts = (prefs.getInt(heartsKey) ?? maxHearts).clamp(0, maxHearts);
    hearts = (hearts + amount).clamp(0, maxHearts);
    await prefs.setInt(heartsKey, hearts);

    if (hearts >= maxHearts) {
      // 가득 찼으면 재충전 타이머를 멈춘다.
      await prefs.remove(nextHeartKey);
    } else if (prefs.getInt(nextHeartKey) == null) {
      // 타이머가 없는 상태였다면(예: 하트가 0개라 타이머 시작 전) 새로 시작한다.
      await prefs.setInt(
        nextHeartKey,
        DateTime.now().millisecondsSinceEpoch + heartRefillIntervalSec * 1000,
      );
    }
  }
}
