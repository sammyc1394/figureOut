part of 'ad_manager.dart';

/// One placement for the app session. A route only owns the visible view.
class SettingsBannerPlacement extends ChangeNotifier {
  SettingsBannerPlacement._(this._manager) {
    _manager.addListener(_update);
  }

  final AdManager _manager;
  Object? _owner;
  AdSize? _size;
  BannerAd? _ad;
  bool _loaded = false;
  bool _disposing = false;
  bool _blocked = false;
  int _attempt = 0;
  int _cycle = 1;
  bool _extraUsed = false;
  Timer? _timer;
  Duration? _due;
  Duration? _messageUntil;

  Duration get _now => _manager._clock.elapsed;
  bool get _visible =>
      _owner != null && _manager._foreground && !_manager._showing;
  bool get _eligible => _visible && _manager._canLoad;

  BannerAd? adFor(Object owner) =>
      identical(owner, _owner) && _eligible && _loaded ? _ad : null;

  bool unavailableFor(Object owner) =>
      identical(owner, _owner) &&
      _eligible &&
      _messageUntil != null &&
      _messageUntil! > _now;

  void attach(Object owner, AdSize size) {
    _owner = owner;
    _size = size;
    _update();
  }

  void detach(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _timer?.cancel();
    _timer = null;
  }

  void _update() {
    _timer?.cancel();
    _timer = null;
    _advance();
    notifyListeners();
  }

  void _advance() {
    if (!_manager._consentGranted && _ad != null) {
      _discard(
        _loaded ? 'consent changed' : 'consent changed, outcome unknown',
      );
    }
    if (!_visible ||
        _blocked ||
        _disposing ||
        _manager._consentBusy ||
        !_manager._consentGranted ||
        !AdNetwork.instance.allowed) {
      return;
    }

    if (!_manager._adsAllowed) {
      final due = _manager._initRetryAt;
      if (due == null || _manager._sdkInitialization != null) return;
      if (due > _now) {
        _timer = Timer(due - _now, _update);
      } else {
        unawaited(_manager._initializeSdk());
      }
      return;
    }

    final size = _size!;
    final ad = _ad;
    if (ad != null) {
      // Wait for an outstanding native callback even after a width change.
      if (_loaded &&
          (ad.size.width > size.width || ad.size.height > size.height)) {
        _discard('no longer fits');
      }
      return;
    }

    final until = _messageUntil;
    if (until != null && until > _now) {
      _timer = Timer(until - _now, _update);
      return;
    }
    _messageUntil = null;
    final due = _due;
    if (due != null && due > _now) {
      _timer = Timer(due - _now, _update);
      return;
    }
    if (_attempt == 3) {
      if (_extraUsed || due == null) return;
      _extraUsed = true;
      _attempt = 0;
      _cycle++;
    }
    _due = null;
    final banner = BannerAd(
      adUnitId: Platform.isIOS
          ? AdMobConfig.iosBanner
          : AdMobConfig.androidBanner,
      size: size,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          if (!identical(ad, _ad)) return;
          _log(_loaded ? 'SDK refresh' : 'loaded', ad);
          _loaded = true;
          _update();
        },
        onAdImpression: (ad) {
          if (identical(ad, _ad)) _log('impression', ad);
        },
        onAdFailedToLoad: (ad, error) {
          if (!identical(ad, _ad)) return;
          _log(_loaded ? 'SDK refresh failed' : 'load failed', ad, error);
          if (!_loaded) _failed();
        },
      ),
    );
    _ad = banner;
    _attempt++;
    _log('request', banner);
    unawaited(
      banner.load().catchError((Object error) {
        if (!identical(banner, _ad) || _loaded) return;
        debugPrint('[SettingsBanner] Native load error: $error');
        _failed();
      }),
    );
  }

  void _failed() {
    if (_attempt < 3) {
      _due = _now + AdManager._retryDelays[_attempt - 1];
    } else {
      _messageUntil = _now + const Duration(seconds: 10);
      if (!_extraUsed) _due = _messageUntil! + const Duration(seconds: 60);
    }
    _discard('initial load failed');
    notifyListeners();
  }

  void _discard(String reason) {
    final previous = _ad!;
    _log(reason, previous);
    _ad = null;
    if (_loaded) {
      _cycle++;
      _attempt = 0;
      _loaded = false;
    }
    _disposing = true;
    unawaited(_disposeNative(previous));
  }

  Future<void> _disposeNative(BannerAd previous) async {
    try {
      // End SDK ownership before any app-managed retry.
      await previous.dispose();
    } catch (error) {
      _blocked = true;
      debugPrint('[SettingsBanner] Native disposal failed: $error');
    } finally {
      _disposing = false;
      _update();
    }
  }

  void _log(String event, Ad ad, [LoadAdError? error]) {
    if (!kDebugMode) return;
    final response = error?.responseInfo ?? ad.responseInfo;
    final size = (ad as BannerAd).size;
    final message = error?.message.split('\n').first ?? '';
    debugPrint(
      '[SettingsBanner $_cycle/$_attempt ${size.width}x${size.height}] $event '
      'response=${response?.responseId} adapter=${response?.mediationAdapterClassName} '
      '${error?.domain ?? ''} ${error?.code ?? ''} '
      '${message.length > 160 ? message.substring(0, 160) : message}',
    );
  }
}
