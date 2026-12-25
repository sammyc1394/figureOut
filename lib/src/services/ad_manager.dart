import '../config/admob.dart';
import 'ad_network.dart';
import 'analytics_service.dart';
import 'audio_manager.dart';
import 'codex_reward_preview.dart';
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

part 'settings_banner_placement.dart';

enum RewardedStatus { preparing, ready, loadFailed, unavailable }

/// 하트 충전과 미션 이어하기 광고, 설정 배너의 동의 및 SDK 초기화를 공유한다.
class AdManager extends ChangeNotifier with WidgetsBindingObserver {
  static final AdManager _instance = AdManager._internal();
  static AdManager get instance => _instance;

  AdManager._internal();

  late final settingsBanner = SettingsBannerPlacement._(this);

  String get _rewardedAdUnitId =>
      Platform.isIOS ? AdMobConfig.iosRewarded : AdMobConfig.androidRewarded;

  static const _maxAge = Duration(hours: 1);
  static const _retryDelays = [Duration(seconds: 6), Duration(seconds: 12)];

  RewardedAd? _rewardedAd;
  Stopwatch? _adAge;
  Timer? _validityTimer;
  Timer? _retryTimer;
  final _clock = Stopwatch()..start();
  Duration? _retryAt;
  int _attempts = 0;
  bool _consentStarted = false;
  bool _consentBusy = false;
  bool _privacyRequired = false;
  bool _adsAllowed = false;
  bool _consentGranted = false;
  int _initFailures = 0;
  Duration? _initRetryAt;
  Future<InitializationStatus>? _sdkInitialization;
  bool _isLoading = false;
  bool _discardPendingLoad = false;
  bool _showing = false;
  bool _expired = false;
  bool _preloadRequested = false;
  bool _popupExpiryPending = false;
  Object? _reservation;
  bool _loadFailed = false;

  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool get _canLoad =>
      AdNetwork.instance.allowed && _foreground && _adsAllowed && !_consentBusy;
  bool get privacyOptionsRequired => _privacyRequired;
  bool get privacyOptionsAvailable =>
      _privacyRequired && !_consentBusy && !_showing && _foreground;
  RewardedStatus get status {
    if (isAdReady) return RewardedStatus.ready;
    if (_consentBusy) return RewardedStatus.preparing;
    if (_canLoad && !_showing && _reservation == null) {
      if (_isLoading || _retryAt != null || _preloadRequested) {
        return RewardedStatus.preparing;
      }
      if (_loadFailed) return RewardedStatus.loadFailed;
    }
    return RewardedStatus.unavailable;
  }

  bool get isAdReady => _reservation == null && _readyForPresentation;
  bool get _readyForPresentation => codexRewardPreview
      ? _foreground && !_showing
      : _canLoad &&
            !_showing &&
            _rewardedAd != null &&
            _adAge != null &&
            _adAge!.elapsed < _maxAge;

  void _expireCachedAd() {
    if (_adAge == null || _adAge!.elapsed < _maxAge) return;
    _discardCachedAd();
    _expired = true;
    notifyListeners();
  }

  void _discardCachedAd() {
    _validityTimer?.cancel();
    _rewardedAd?.dispose();
    _rewardedAd = null;
    _adAge = null;
  }

  void init() {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    WidgetsBinding.instance.addObserver(this);
    AdNetwork.instance.addListener(_networkChanged);
    AdNetwork.instance.start();
    if (_foreground) unawaited(_startConsent());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Safety net if a terminal ad callback never arrived.
      if (!_showing) AudioManager.instance.resumeBgm(BgmSuspendReason.ad);
      unawaited(_startConsent());
      _expireCachedAd();
      _resumePreparation();
    } else {
      _reservation = null;
      _retryTimer?.cancel();
      _retryTimer = null;
    }
    notifyListeners();
  }

  Future<void> _startConsent() async {
    if (_consentStarted) return;
    _consentStarted = true;
    await _resolveConsent(() async {
      final updated = Completer<FormError?>();
      ConsentInformation.instance.requestConsentInfoUpdate(
        ConsentRequestParameters(),
        () => updated.complete(null),
        updated.complete,
      );
      final updateError = await updated.future;
      if (updateError != null) {
        debugPrint('[AdManager] UMP update failed: $updateError');
        return;
      }
      final dismissed = Completer<FormError?>();
      await ConsentForm.loadAndShowConsentFormIfRequired(dismissed.complete);
      final formError = await dismissed.future;
      if (formError != null) {
        debugPrint('[AdManager] UMP form failed: $formError');
      }
    });
  }

  Future<void> showPrivacyOptions() async {
    if (!privacyOptionsAvailable) return;
    await _resolveConsent(() async {
      final dismissed = Completer<FormError?>();
      await ConsentForm.showPrivacyOptionsForm(dismissed.complete);
      final error = await dismissed.future;
      if (error != null) {
        debugPrint('[AdManager] UMP privacy options failed: $error');
      }
    });
  }

  Future<void> _resolveConsent(Future<void> Function() update) async {
    _reservation = null;
    _loadFailed = false;
    _consentBusy = true;
    _consentGranted = false;
    _adsAllowed = false;
    _discardCachedAd();
    _expired = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAt = null;
    _preloadRequested = false;
    if (_isLoading) _discardPendingLoad = true;
    notifyListeners();
    try {
      try {
        await update();
      } catch (error) {
        debugPrint('[AdManager] UMP operation failed: $error');
      }
      final consent = ConsentInformation.instance;
      _privacyRequired =
          await consent.getPrivacyOptionsRequirementStatus() ==
          PrivacyOptionsRequirementStatus.required;
      _consentGranted = await consent.canRequestAds();
      if (_consentGranted) await _initializeSdk();
    } catch (error) {
      debugPrint('[AdManager] Consent or ads initialization failed: $error');
    } finally {
      _consentBusy = false;
      _resumePreparation();
      notifyListeners();
    }
  }

  Future<void> _initializeSdk() async {
    final active = _sdkInitialization;
    if (active != null) {
      // The original caller owns initialization failure accounting.
      await active;
      _adsAllowed = _consentGranted;
      _preloadRequested = _adsAllowed;
      return;
    }
    _initRetryAt = null;
    try {
      await (_sdkInitialization = MobileAds.instance.initialize());
      _initFailures = 0;
      if (_consentGranted) {
        _adsAllowed = true;
        _preloadRequested = true;
      }
    } catch (error) {
      _sdkInitialization = null;
      _initFailures++;
      if (_initFailures <= _retryDelays.length) {
        _initRetryAt = _clock.elapsed + _retryDelays[_initFailures - 1];
      }
      debugPrint('[AdManager] SDK initialization failed: $error');
    } finally {
      if (!_consentBusy) {
        _resumePreparation();
        notifyListeners();
      }
    }
  }

  void prepareExpiredOnPopupOpen() {
    _expireCachedAd();
    if (_expired) _popupExpiryPending = true;
    if (!_expired || !_canLoad || _showing || _isLoading || _retryAt != null) {
      return;
    }
    _expired = false;
    _popupExpiryPending = false;
    _attempts = 0;
    unawaited(_requestAd());
  }

  void _networkChanged() {
    if (!AdNetwork.instance.allowed) {
      _reservation = null;
      _retryTimer?.cancel();
      _retryTimer = null;
    } else {
      if (_popupExpiryPending) prepareExpiredOnPopupOpen();
      _resumePreparation();
    }
    notifyListeners();
  }

  void _resumePreparation() {
    if (_popupExpiryPending && _canLoad) prepareExpiredOnPopupOpen();
    if (!_canLoad || _isLoading || _rewardedAd != null) return;
    final retryAt = _retryAt;
    if (retryAt != null) {
      _retryTimer ??= Timer(retryAt - _clock.elapsed, () {
        _retryTimer = null;
        if (!_canLoad) return;
        _retryAt = null;
        unawaited(_requestAd());
      });
    } else if (_preloadRequested) {
      _preloadRequested = false;
      _expired = false;
      _attempts = 0;
      unawaited(_requestAd());
    }
  }

  Future<void> _requestAd() async {
    if (!_canLoad || _isLoading || _rewardedAd != null) return;
    _isLoading = true;
    _loadFailed = false;
    _popupExpiryPending = false;
    _attempts++;
    notifyListeners();

    var settled = false;
    void failed(Object error) {
      if (settled) return;
      settled = true;
      _isLoading = false;
      if (!_discardPendingLoad && _adsAllowed) {
        unawaited(AnalyticsService.instance.logEvent('rewarded_ad_failed'));
      }
      if (_discardPendingLoad) {
        _discardPendingLoad = false;
      } else if (_attempts <= _retryDelays.length) {
        _retryAt = _clock.elapsed + _retryDelays[_attempts - 1];
      } else {
        _loadFailed = true;
      }
      debugPrint('[AdManager] Rewarded ad failed to load: $error');
      _resumePreparation();
      notifyListeners();
    }

    try {
      unawaited(AnalyticsService.instance.logEvent('rewarded_ad_requested'));
      await RewardedAd.load(
        adUnitId: _rewardedAdUnitId,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) async {
            if (settled) {
              ad.dispose();
              return;
            }
            if (!kIsWeb && Platform.isAndroid) {
              try {
                await ad.setImmersiveMode(true);
              } catch (error) {
                ad.dispose();
                if (settled) return;
                settled = true;
                _isLoading = false;
                _discardPendingLoad = false;
                debugPrint('[AdManager] Immersive mode failed: $error');
                _resumePreparation();
                notifyListeners();
                return;
              }
              if (settled) {
                ad.dispose();
                return;
              }
            }
            settled = true;
            _isLoading = false;
            if (_discardPendingLoad || !_adsAllowed) {
              _discardPendingLoad = false;
              ad.dispose();
              _resumePreparation();
            } else {
              _rewardedAd = ad;
              unawaited(
                AnalyticsService.instance.logEvent('rewarded_ad_loaded'),
              );
              _adAge = Stopwatch()..start();
              _validityTimer = Timer(_maxAge, _expireCachedAd);
            }
            notifyListeners();
          },
          onAdFailedToLoad: failed,
        ),
      );
    } catch (error) {
      failed(error);
    }
  }

  /// Reserve only the current ad. A new load must never inherit this tap.
  Future<void>? reserveForDialog({
    required Future<void> dismissed,
    required bool Function() ownerIsCurrent,
    required VoidCallback onEarned,
  }) {
    _expireCachedAd();
    if (!isAdReady) return null;
    final token = Object();
    final ad = _rewardedAd;
    _reservation = token;
    final finished = Completer<void>();
    void finish() {
      if (!finished.isCompleted) finished.complete();
    }

    dismissed.then((_) {
      WidgetsBinding.instance.scheduleFrameCallback((_) {
        final reserved = identical(_reservation, token);
        if (reserved) _reservation = null;
        if (!reserved ||
            !identical(ad, _rewardedAd) ||
            !ownerIsCurrent() ||
            !isAdReady) {
          finish();
          notifyListeners();
          return;
        }
        showRewardedAd(
          onUserEarnedReward: onEarned,
          onAdClosed: finish,
          onAdUnavailable: finish,
        );
      });
    });
    return finished.future;
  }

  /// 리워드 광고를 노출한다.
  /// - [onUserEarnedReward]: 시청 완료(보상 획득) 시 호출.
  /// - [onAdClosed]: 광고가 닫혔을 때(보상 획득 여부와 무관하게) 호출.
  /// - [onAdUnavailable]: 아직 광고가 로드되지 않아 보여줄 수 없을 때 호출.
  void showRewardedAd({
    required VoidCallback onUserEarnedReward,
    VoidCallback? onAdClosed,
    VoidCallback? onAdUnavailable,
  }) {
    if (codexRewardPreview) {
      if (!isAdReady) {
        onAdUnavailable?.call();
        return;
      }
      _showing = true;
      notifyListeners();
      try {
        onUserEarnedReward();
      } finally {
        // Keep repeated clicks out until the current overlay has updated.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _showing = false;
          notifyListeners();
        });
        onAdClosed?.call();
      }
      return;
    }
    _expireCachedAd();
    final ad = _rewardedAd;
    if (!isAdReady || ad == null) {
      onAdUnavailable?.call();
      return;
    }

    _showing = true;
    // Mute before show(): the ad window can take a moment to appear.
    AudioManager.instance.suspendBgm(BgmSuspendReason.ad);
    _rewardedAd = null;
    _adAge = null;
    _validityTimer?.cancel();
    notifyListeners();
    var earned = false;
    var closed = false;
    var failed = false;
    var opened = false;
    void fail(Object error) {
      if (closed || failed || earned || opened) return;
      failed = true;
      _showing = false;
      AudioManager.instance.resumeBgm(BgmSuspendReason.ad);
      ad.dispose();
      debugPrint('[AdManager] Rewarded ad failed to show: $error');
      onAdUnavailable?.call();
      notifyListeners();
    }

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (callbackAd) {
        if (!identical(callbackAd, ad) || closed || failed || opened) return;
        opened = true;
        _preloadRequested = true;
        _resumePreparation();
      },
      onAdDismissedFullScreenContent: (callbackAd) {
        if (!identical(callbackAd, ad) || closed || failed) return;
        closed = true;
        _showing = false;
        AudioManager.instance.resumeBgm(BgmSuspendReason.ad);
        ad.dispose();
        onAdClosed?.call();
        notifyListeners();
      },
      onAdFailedToShowFullScreenContent: (callbackAd, error) {
        if (identical(callbackAd, ad)) fail(error);
      },
    );
    unawaited(
      ad
          .show(
            onUserEarnedReward: (callbackAd, reward) {
              if (!identical(callbackAd, ad) || earned || failed) return;
              earned = true;
              unawaited(
                AnalyticsService.instance.logEvent('rewarded_ad_earned'),
              );
              onUserEarnedReward();
            },
          )
          .catchError((Object error) {
            if (error is PlatformException && error.code == 'AdShowError') {
              fail(error);
            } else {
              // An ambiguous rejection is not proof that the native window ended.
              debugPrint(
                '[AdManager] Awaiting terminal ad callback after: $error',
              );
            }
          }),
    );
  }
}
