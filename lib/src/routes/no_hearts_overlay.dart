import 'dart:async';

import 'package:flutter/material.dart';

import '../../word_text.dart';
import '../config/config.dart';
import '../config/theme_mode_scope.dart';
import '../services/ad_manager.dart';
import '../services/heart_service.dart';

class NoHeartsOverlay extends StatefulWidget {
  final VoidCallback onClose;
  final VoidCallback onWatchAd;

  const NoHeartsOverlay({
    super.key,
    required this.onClose,
    required this.onWatchAd,
  });

  @override
  State<NoHeartsOverlay> createState() => _NoHeartsOverlayState();
}

class _NoHeartsOverlayState extends State<NoHeartsOverlay> {
  int? _secondsUntilFull;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    AdManager.instance.addListener(_updateAdAvailability);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AdManager.instance.prepareExpiredOnPopupOpen();
    });
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  void _updateAdAvailability() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    AdManager.instance.removeListener(_updateAdAvailability);
    super.dispose();
  }

  Future<void> _refresh() async {
    final state = await HeartService.refresh();
    if (!mounted) return;
    final missing = maxHearts - state.count;
    if (missing <= 0) {
      widget.onClose();
      return;
    }
    setState(() {
      _secondsUntilFull =
          state.secondsUntilNext + (missing - 1) * heartRefillIntervalSec;
    });
  }

  // 최대 대기 시간이 1시간을 넘길 수 있어(하트 5개 * 재충전 주기) mm:ss만 쓰면
  // "149:28"처럼 분 단위가 두 자리를 넘어가 읽기 어려워진다. 다른 게임들의
  // 타이머 표기를 참고해 1시간 이상이면 h:mm:ss, 미만이면 mm:ss로 표시한다.
  String _formatCountdown(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  static const _pink = Color(0xFFE57373);

  @override
  Widget build(BuildContext context) {
    final dark = ThemeModeScope.of(context);
    final status = AdManager.instance.status;
    final body = TextStyle(
      fontFamily: appFontFamily,
      fontSize: minimumUiFontSize,
      height: 1.375,
      color: dark ? const Color(0xFFC1BDBC) : const Color(0xFF595757),
    );
    final timer = i18n.t('hearts_full_recharge_timer').split('AA:BB');
    final seconds = _secondsUntilFull;

    return SafeArea(
      minimum: const EdgeInsets.symmetric(horizontal: 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Material(
            color: dark ? const Color(0xFF1B1B3B) : const Color(0xFFF9F9F7),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(40)),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const ExcludeSemantics(
                          child: Text(
                            '💔',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 56, height: 64 / 56),
                          ),
                        ),
                        const SizedBox(height: 12),
                        WordText(
                          i18n.t('hearts_depleted_title'),
                          style: body.copyWith(
                            color: _pink,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 10),
                        WordText(
                          i18n.t('hearts_recharge_question'),
                          style: body,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 14),
                        Text.rich(
                          TextSpan(
                            style: body,
                            children: [
                              TextSpan(text: '(${timer.first}'),
                              TextSpan(
                                text: seconds == null
                                    ? ''
                                    : _formatCountdown(seconds),
                                style: const TextStyle(color: _pink),
                              ),
                              TextSpan(text: '${timer.skip(1).join()})'),
                            ],
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 28),
                        _adControls(status, body),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 11,
                    right: 11,
                    child: IconButton(
                      onPressed: widget.onClose,
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                      icon: const Icon(Icons.close, size: 22),
                      color: dark
                          ? const Color(0xFFC1BDBC)
                          : const Color(0xFF0C0B0B),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _adControls(RewardedStatus status, TextStyle body) {
    final ready = status == RewardedStatus.ready;
    const messages = {
      RewardedStatus.preparing: 'ads_preparing_message',
      RewardedStatus.loadFailed: 'ads_load_failed_message',
      RewardedStatus.unavailable: 'hearts_ad_failed_message',
    };
    // Measure all localized states so readiness changes never move the button.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          constraints: const BoxConstraints(minHeight: 74),
          alignment: Alignment.center,
          padding: const EdgeInsets.only(bottom: 12),
          child: Semantics(
            liveRegion: true,
            child: Stack(
              alignment: Alignment.center,
              children: [
                for (final entry in messages.entries)
                  Opacity(
                    opacity: status == entry.key ? 1 : 0,
                    child: WordText(
                      i18n.t(entry.value),
                      style: body,
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
        ),
        Opacity(
          opacity: status == RewardedStatus.unavailable
              ? 0
              : ready
              ? 1
              : 0.45,
          child: TextButton(
            onPressed: ready ? widget.onWatchAd : null,
            style: TextButton.styleFrom(
              backgroundColor: _pink,
              disabledBackgroundColor: _pink,
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white,
              shape: const StadiumBorder(),
              minimumSize: const Size(0, 50),
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                for (final normal in [true, false])
                  Opacity(
                    opacity: ready == normal ? 1 : 0,
                    child: WordText(
                      i18n.t(
                        normal ? 'ad_button_confirm' : 'ads_preparing_button',
                      ),
                      style: body.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
