import 'package:flutter/material.dart';

import '../../word_text.dart';
import '../config/config.dart';
import '../services/leaderboard_service.dart';
import 'leaderboard_dialog.dart';
import 'nickname_dialog.dart';

/// 기존 게임 에셋(Results_box.png 등)을 사용하는 무한모드 결과 오버레이
class EndlessResultOverlay extends StatefulWidget {
  final double score;
  final int? rank;
  final bool isHighScore;
  final String nickname;
  final VoidCallback onRetry;
  final VoidCallback onMenu;

  const EndlessResultOverlay({
    super.key,
    required this.score,
    required this.rank,
    required this.isHighScore,
    required this.nickname,
    required this.onRetry,
    required this.onMenu,
  });

  @override
  State<EndlessResultOverlay> createState() => _EndlessResultOverlayState();
}

class _EndlessResultOverlayState extends State<EndlessResultOverlay> {
  late String _currentNickname;

  String get _rankLabel {
    final rank = widget.rank;
    if (rank == null) return '🏆 순위: —';
    if (rank > LeaderboardService.rankLimit) {
      return '🏆 순위: ${LeaderboardService.rankLimit}+';
    }
    return '🏆 순위: $rank위';
  }

  @override
  void initState() {
    super.initState();
    _currentNickname = widget.nickname;
  }

  void _showEditNicknameDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => NicknameDialog(
        nickname: _currentNickname,
        onSaved: (nickname) {
          if (mounted) setState(() => _currentNickname = nickname);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black.withValues(alpha: 0.35),
      child: Center(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final base = constraints.biggest.shortestSide;
            final panelWidth = base * 0.95;
            final panelHeight = panelWidth * (550 / 600);

            return SizedBox(
              width: panelWidth,
              height: panelHeight,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: Image.asset(
                      'assets/Results_box.png',
                      fit: BoxFit.fill,
                    ),
                  ),
                  // 상단 타이틀 래벨
                  Positioned(
                    top: panelHeight * 0.04,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Text(
                        'Special Stage',
                        style: TextStyle(
                          fontFamily: appFontFamily,
                          fontSize: panelHeight * 0.08,
                          fontWeight: FontWeight.w400,
                          color: const Color(0xFFE4E0D3),
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ),

                  // 본문 정보 (첫째 줄: 순위, 둘째 줄: 닉네임 터치/더블클릭 수정, 셋째 줄: 생존시간)
                  Positioned(
                    top: panelHeight * 0.28,
                    left: panelWidth * 0.08,
                    right: panelWidth * 0.08,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GestureDetector(
                          onTap: () => showLeaderboardDialog(context),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF7E6),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: const Color(0xFFFFA94D),
                                width: 1.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.08),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                WordText(
                                  _rankLabel,
                                  style: TextStyle(
                                    fontFamily: appFontFamily,
                                    fontSize: panelHeight * 0.065,
                                    fontWeight: FontWeight.w400,
                                    color: (widget.rank ?? 4) <= 3
                                        ? Colors.deepOrange
                                        : const Color(0xFF222222),
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                WordText(
                                  '(전체 랭킹 보기 >)',
                                  style: TextStyle(
                                    fontFamily: appFontFamily,
                                    fontSize: panelHeight * 0.045,
                                    fontWeight: FontWeight.w400,
                                    color: const Color(0xFFD97706),
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(height: panelHeight * 0.02),
                        GestureDetector(
                          onTap: () => _showEditNicknameDialog(context),
                          onDoubleTap: () => _showEditNicknameDialog(context),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF3F4F6),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0xFFCBD5E1),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                WordText(
                                  '플레이어: $_currentNickname',
                                  style: TextStyle(
                                    fontFamily: appFontFamily,
                                    fontSize: panelHeight * 0.055,
                                    color: const Color(0xFF333333),
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.edit,
                                  size: 16,
                                  color: Color(0xFF64748B),
                                ),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(height: panelHeight * 0.02),
                        WordText(
                          '생존 시간: ${widget.score.toStringAsFixed(1)}초',
                          style: TextStyle(
                            fontFamily: appFontFamily,
                            fontSize: panelHeight * 0.075,
                            fontWeight: FontWeight.w400,
                            color: const Color(0xFF222222),
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 하단 버튼 구성 (왼쪽: 메뉴, 중앙: AD Retry, 오른쪽: Replay)
                  Positioned(
                    top: panelHeight * 0.76,
                    left: panelWidth * 0.08,
                    right: panelWidth * 0.08,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        GestureDetector(
                          onTap: widget.onMenu,
                          child: Image.asset(
                            'assets/Home_button_blue.png',
                            width: panelWidth * 0.12,
                            height: panelWidth * 0.12,
                          ),
                        ),
                        GestureDetector(
                          onTap: widget.onRetry,
                          child: Container(
                            width: panelWidth * 0.48,
                            height: panelHeight * 0.16,
                            padding: EdgeInsets.symmetric(
                              horizontal: panelWidth * 0.04,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF7BA6C5),
                              borderRadius: BorderRadius.circular(
                                (panelHeight * 0.16) / 2,
                              ),
                            ),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Positioned(
                                  left: panelWidth * 0.03,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF232323),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      'AD',
                                      style: TextStyle(
                                        fontFamily: appFontFamily,
                                        fontSize: panelHeight * 0.045,
                                        fontWeight: FontWeight.w400,
                                        color: Colors.white,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ),
                                ),
                                Center(
                                  child: Text(
                                    'Retry',
                                    style: TextStyle(
                                      fontFamily: appFontFamily,
                                      fontSize: panelHeight * 0.065,
                                      fontWeight: FontWeight.w400,
                                      color: const Color(0xFFE4E0D3),
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: widget.onRetry,
                          child: Image.asset(
                            'assets/Replay_button_blue.png',
                            width: panelWidth * 0.12,
                            height: panelWidth * 0.12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
