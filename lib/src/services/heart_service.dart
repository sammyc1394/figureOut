import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import 'package:figureout/src/config/config.dart';

import 'codex_reward_preview.dart';

typedef HeartState = ({
  int count,
  int secondsUntilNext,
  Set<String> claimedAchievements,
});

/// 하트 개수/재충전 타이머를 다루는 공용 헬퍼.
class HeartService {
  static String get heartsKey =>
      codexRewardPreview ? 'codex_preview_hearts' : 'hearts';
  static String get nextHeartKey =>
      codexRewardPreview ? 'codex_preview_next_heart_time' : 'next_heart_time';

  // 여러 화면의 타이머와 보상, 소모가 같은 잔액을 덮어쓰지 않도록 직렬화한다.
  static Future<void> _pending = Future<void>.value();

  static Future<HeartState> refresh() => _update();

  /// 광고 보상은 자연 충전 한도까지만 지급하고 기존 초과분은 보존한다.
  static Future<void> addHeart({int amount = 1}) async {
    RangeError.checkNotNegative(amount, 'amount');
    await _update(refill: amount);
  }

  /// 추가 보상은 자연 충전 한도를 넘어 누적된다.
  static Future<void> addBonusHearts(
    int amount, {
    String? achievementId,
  }) async {
    RangeError.checkNotNegative(amount, 'amount');
    await _update(bonus: amount, achievementId: achievementId);
  }

  static Future<void> consumeHeart() async {
    await _update(consume: true);
  }

  static Future<HeartState> _update({
    int refill = 0,
    int bonus = 0,
    String? achievementId,
    bool consume = false,
  }) async {
    final previous = _pending;
    final done = Completer<void>();
    _pending = done.future;
    try {
      await previous;
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().millisecondsSinceEpoch;
      const interval = heartRefillIntervalSec * 1000;
      // 기존 잔액과 충전 시각을 이어받아 수령 기록과 한 번에 저장한다.
      final walletKey = '${heartsKey}_wallet_v1';
      final raw = prefs.getString(walletKey);
      final wallet = raw == null
          ? null
          : jsonDecode(raw) as Map<String, dynamic>;
      final stored = wallet == null
          ? prefs.getInt(heartsKey) ?? maxHearts
          : wallet['count'] as int;
      final deadline = wallet == null
          ? prefs.getInt(nextHeartKey)
          : wallet['next'] as int?;
      final claimed = wallet == null
          ? <String>{}
          : Set<String>.from(wallet['claimed'] as List);
      var count = math.max(0, stored);
      int? next = count < maxHearts ? deadline : null;

      // 먼저 경과한 자연 충전분을 반영한다. 가득 찬 뒤의 시간은 이월하지 않는다.
      if (next != null && now >= next) {
        final earned = 1 + (now - next) ~/ interval;
        count = math.min(maxHearts, count + earned);
        next = count == maxHearts ? null : next + earned * interval;
      }
      if (count < maxHearts) count += math.min(refill, maxHearts - count);
      if (achievementId == null || claimed.add(achievementId)) count += bonus;
      if (consume && count > 0) count--;

      if (count >= maxHearts) {
        next = null;
      } else {
        next ??= now + interval;
      }
      if (count != stored || next != deadline) {
        final encoded = jsonEncode({
          'count': count,
          'next': next,
          'claimed': claimed.toList(),
        });
        try {
          if (!await prefs.setString(walletKey, encoded)) {
            throw StateError('Failed to save heart balance and rewards');
          }
        } catch (_) {
          // SharedPreferences는 디스크 기록 전에 메모리 캐시를 갱신한다.
          await prefs.reload();
          rethrow;
        }
      }
      return (
        count: count,
        claimedAchievements: Set<String>.unmodifiable(claimed),
        secondsUntilNext: next == null
            ? 0
            : math.min((next - now + 999) ~/ 1000, heartRefillIntervalSec),
      );
    } finally {
      done.complete();
    }
  }
}
