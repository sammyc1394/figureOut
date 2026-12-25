import 'package:flutter/material.dart';

import '../../word_text.dart';
import '../config/config.dart';
import '../services/leaderboard_service.dart';

void showLeaderboardDialog(BuildContext context) {
  final scores = LeaderboardService.fetchTopScores(includePlayerRank: false);
  showDialog(
    context: context,
    builder: (context) {
      return Dialog(
        backgroundColor: const Color(0xFFFAF8F5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Container(
          width: 320,
          height: 440,
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              WordText(
                '🏆 무한모드 명예의 전당 🏆',
                style: TextStyle(
                  fontFamily: appFontFamily,
                  fontSize: 20,
                  fontWeight: FontWeight.w400,
                  color: const Color(0xFF222222),
                  decoration: TextDecoration.none,
                ),
              ),
              const Divider(height: 20),
              Expanded(
                child: FutureBuilder<LeaderboardSnapshot>(
                  future: scores,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final list =
                        snapshot.data?.entries ?? const <LeaderboardEntry>[];
                    final ranked = snapshot.data?.hasStandings ?? false;
                    if (list.isEmpty) {
                      return Center(
                        child: WordText(
                          '등록된 랭킹 기록이 없습니다.',
                          style: TextStyle(fontFamily: appFontFamily),
                        ),
                      );
                    }

                    return ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, index) {
                        final item = list[index];
                        final rankNum = index + 1;
                        final isTop3 = ranked && rankNum <= 3;
                        return Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: isTop3
                                ? const Color(0xFFFFF4E5)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isTop3
                                  ? Colors.orangeAccent
                                  : Colors.grey.shade300,
                            ),
                          ),
                          child: Row(
                            children: [
                              Text(
                                ranked ? '$rankNum위' : '—',
                                style: TextStyle(
                                  fontFamily: appFontFamily,
                                  fontWeight: FontWeight.w400,
                                  fontSize: 16,
                                  color: isTop3
                                      ? Colors.deepOrange
                                      : Colors.black87,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  item.nickname,
                                  style: TextStyle(
                                    fontFamily: appFontFamily,
                                    fontSize: minimumUiFontSize,
                                    color: Colors.black87,
                                    decoration: TextDecoration.none,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                '${item.score.toStringAsFixed(1)}초',
                                style: TextStyle(
                                  fontFamily: appFontFamily,
                                  fontWeight: FontWeight.w400,
                                  fontSize: minimumUiFontSize,
                                  color: const Color(0xFF7BA6C5),
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  '닫기',
                  style: TextStyle(
                    fontFamily: appFontFamily,
                    fontSize: 16,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
