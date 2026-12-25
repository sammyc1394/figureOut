import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

class LeaderboardEntry {
  final String uuid;
  final String nickname;
  final double score; // 버틴 시간 (초)

  const LeaderboardEntry({
    required this.uuid,
    required this.nickname,
    required this.score,
  });
}

typedef LeaderboardSnapshot = ({
  List<LeaderboardEntry> entries,
  int? rank,
  bool hasStandings,
});

class LeaderboardService {
  static const String _keyUuid = 'user_unique_uuid';
  static const String _keyNickname = 'user_random_nickname';
  static const String _keyHighScore = 'endless_high_score';
  static const String _keyLocalHistory = 'user_scores_history_json';

  static final List<String> _foods = [
    '피자',
    '치킨',
    '초밥',
    '라면',
    '버거',
    '떡볶이',
    '돈까스',
    '마라탕',
    '족발',
    '파스타',
    '스테이크',
    '짜장면',
  ];

  static final List<String> _animals = [
    '고양이',
    '호랑이',
    '사자',
    '강아지',
    '토끼',
    '곰',
    '여우',
    '늑대',
    '다람쥐',
    '펭귄',
    '수달',
    '판다',
  ];

  /// 저장된 닉네임을 읽고 없으면 무작위로 생성한다.
  static Future<String> getOrCreateNickname() async {
    final prefs = await SharedPreferences.getInstance();
    String? nickname = prefs.getString(_keyNickname);

    if (nickname == null || nickname.isEmpty) {
      nickname = generateRandomNickname();
      await prefs.setString(_keyNickname, nickname);
    }
    return nickname;
  }

  /// 사용자 닉네임 직접 수정 및 저장
  static Future<void> updateNickname(String newNickname) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyNickname, newNickname.trim());
  }

  /// 편집창에서 미리 보기만 하고 저장할 때만 닉네임을 변경한다.
  static String generateRandomNickname() {
    final rand = math.Random();
    final food = _foods[rand.nextInt(_foods.length)];
    final animal = _animals[rand.nextInt(_animals.length)];
    final num = rand.nextInt(9000) + 1000;
    return '$food먹는 $animal$num';
  }

  /// 고유 UUID 생성/가져오기
  static Future<String> _getOrCreateUuid() async {
    final prefs = await SharedPreferences.getInstance();
    String? uuid = prefs.getString(_keyUuid);

    if (uuid == null || uuid.isEmpty) {
      final rand = math.Random();
      uuid =
          'usr_${DateTime.now().millisecondsSinceEpoch}_${rand.nextInt(99999)}';
      await prefs.setString(_keyUuid, uuid);
    }
    return uuid;
  }

  static bool _firebaseInitialized = false;

  static Future<bool> _ensureFirebaseInitialized() async {
    if (_firebaseInitialized) return true;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _firebaseInitialized = Firebase.apps.isNotEmpty;
      return _firebaseInitialized;
    } catch (e) {
      debugPrint('[Firebase Init Safeguard Error] $e');
      return false;
    }
  }

  static const _topLimit = 50;
  static const rankLimit = 1000;
  static const _cacheDuration = Duration(minutes: 5);
  static final _cacheAge = Stopwatch();
  static List<LeaderboardEntry>? _cachedScores;
  static Future<List<LeaderboardEntry>?>? _pendingRead;
  static ({String uuid, double score, Future<int?> rank})? _rankLookup;

  // 이전의 게임별 문서가 상위 50개를 중복 점유하지 않도록 분리한다.
  static CollectionReference<Map<String, dynamic>> get _scores =>
      FirebaseFirestore.instance.collection('endless_personal_bests');

  static Query<Map<String, dynamic>> get _orderedScores => _scores
      .orderBy('score', descending: true)
      .orderBy(FieldPath.documentId, descending: true);

  /// 모든 판은 로컬에 보관하고 개인 최고 기록만 서버에 쓴다.
  static Future<bool> saveScore(double score) async {
    final prefs = await SharedPreferences.getInstance();
    final currentHigh = prefs.getDouble(_keyHighScore) ?? 0.0;
    final isNewHigh = score > currentHigh;

    if (isNewHigh) {
      await prefs.setDouble(_keyHighScore, score);
    }
    final uuid = await _getOrCreateUuid();
    final nickname = await getOrCreateNickname();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final entryId = '${uuid}_$timestamp';

    // 로컬 히스토리에 누적 저장
    final historyJsonStr = prefs.getString(_keyLocalHistory);
    List<dynamic> historyList = [];
    if (historyJsonStr != null && historyJsonStr.isNotEmpty) {
      try {
        historyList = jsonDecode(historyJsonStr) as List<dynamic>;
      } catch (_) {}
    }

    final newEntryMap = {
      'uuid': entryId,
      'nickname': nickname,
      'score': score,
      'date': DateTime.now().toIso8601String(),
    };
    historyList.add(newEntryMap);
    await prefs.setString(_keyLocalHistory, jsonEncode(historyList));

    if (isNewHigh) {
      unawaited(_saveBest(uuid, nickname, score));
    }
    return isNewHigh;
  }

  static Future<void> _saveBest(
    String uuid,
    String nickname,
    double score,
  ) async {
    try {
      if (!await _ensureFirebaseInitialized()) return;
      await _scores.doc(uuid).set({
        'nickname': nickname,
        'score': score,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('[Leaderboard Save Error] $e');
    }
  }

  static Future<List<LeaderboardEntry>?> _readTopScores() async {
    try {
      if (!await _ensureFirebaseInitialized()) return null;
      final snapshot = await _orderedScores
          .limit(_topLimit)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 4));
      final entries = snapshot.docs.map((doc) {
        final data = doc.data();
        return LeaderboardEntry(
          uuid: doc.id,
          nickname: data['nickname'] as String,
          score: (data['score'] as num).toDouble(),
        );
      }).toList();
      _cachedScores = entries;
      _rankLookup = null;
      _cacheAge
        ..reset()
        ..start();
      return entries;
    } catch (e) {
      debugPrint('[Leaderboard Fetch Error] $e');
      return null;
    }
  }

  static Future<List<LeaderboardEntry>?> _remoteScores() {
    if (_cacheAge.isRunning && _cacheAge.elapsed < _cacheDuration) {
      return Future.value(_cachedScores);
    }
    return _pendingRead ??= _readTopScores().whenComplete(() {
      _pendingRead = null;
    });
  }

  // 동점은 목록과 동일하게 문서 ID 역순으로 정렬한다.
  static Future<int?> _countRank(String uuid, double score) async {
    try {
      final result = await _orderedScores
          .endBefore([score, uuid])
          .limit(rankLimit)
          .count()
          .get()
          .timeout(const Duration(seconds: 4));
      final ahead = result.count;
      return ahead == null ? null : ahead + 1;
    } catch (e) {
      debugPrint('[Leaderboard Rank Error] $e');
      return null;
    }
  }

  static Future<int?> _rankOutsideTop(String uuid, double score) async {
    final cached = _rankLookup;
    if (cached != null && cached.uuid == uuid && cached.score == score) {
      return cached.rank;
    }
    final request = _countRank(uuid, score);
    _rankLookup = (uuid: uuid, score: score, rank: request);
    final rank = await request;
    if (rank == null && identical(_rankLookup?.rank, request)) {
      _rankLookup = null;
    }
    return rank;
  }

  static Future<LeaderboardSnapshot> fetchTopScores({
    bool includePlayerRank = true,
  }) async {
    final remote = await _remoteScores();
    final prefs = await SharedPreferences.getInstance();
    final uuid = await _getOrCreateUuid();
    final nickname = await getOrCreateNickname();
    final localBest = prefs.getDouble(_keyHighScore) ?? 0.0;
    final entries = <LeaderboardEntry>[];
    var best = localBest;
    for (final entry in remote ?? const <LeaderboardEntry>[]) {
      if (entry.uuid == uuid) {
        best = math.max(best, entry.score);
      } else {
        entries.add(entry);
      }
    }
    if (best > 0) {
      entries.add(
        LeaderboardEntry(uuid: uuid, nickname: nickname, score: best),
      );
    }
    entries.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : b.uuid.compareTo(a.uuid);
    });
    int? rank;
    if (includePlayerRank && remote != null && best > 0) {
      final index = entries.indexWhere((entry) => entry.uuid == uuid);
      rank = index < _topLimit ? index + 1 : await _rankOutsideTop(uuid, best);
    }
    return (
      entries: entries.take(_topLimit).toList(),
      rank: rank,
      hasStandings: remote != null,
    );
  }
}
