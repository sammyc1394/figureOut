import 'package:flutter/material.dart';

import '../../word_text.dart';
import '../services/leaderboard_service.dart';

class NicknameDialog extends StatefulWidget {
  const NicknameDialog({
    super.key,
    required this.nickname,
    required this.onSaved,
  });

  final String nickname;
  final ValueChanged<String> onSaved;

  @override
  State<NicknameDialog> createState() => _NicknameDialogState();
}

class _NicknameDialogState extends State<NicknameDialog> {
  late final controller = TextEditingController(text: widget.nickname);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const WordText(
        '✏️ 닉네임 수정',
        style: TextStyle(fontWeight: FontWeight.w400, fontSize: 18),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: controller,
            maxLength: 12,
            decoration: const InputDecoration(
              labelText: '사용할 닉네임',
              hintText: '예: 피자먹는 고양이1234',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () {
              controller.text = LeaderboardService.generateRandomNickname();
            },
            icon: const Icon(Icons.casino, size: 18),
            label: const WordText('무작위 닉네임 생성'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        ElevatedButton(
          onPressed: () async {
            final trimmed = controller.text.trim();
            if (trimmed.isNotEmpty && trimmed != widget.nickname) {
              final onSaved = widget.onSaved;
              await LeaderboardService.updateNickname(trimmed);
              onSaved(trimmed);
            }
            if (context.mounted) Navigator.of(context).pop();
          },
          child: const Text('저장'),
        ),
      ],
    );
  }
}
