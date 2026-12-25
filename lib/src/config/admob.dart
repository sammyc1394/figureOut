import 'package:flutter/foundation.dart';

/// Production serving is opt-in per store, after its first review passes.
abstract final class AdMobConfig {
  static const _production =
      kReleaseMode &&
      !bool.fromEnvironment('FIGUREOUT_QA_APK') &&
      bool.fromEnvironment('FIGUREOUT_PRODUCTION_ADS');

  static const androidRewarded = _production
      ? 'ca-app-pub-3506417530430977/3157222621'
      : 'ca-app-pub-3940256099942544/5224354917';
  static const iosRewarded = _production
      ? 'ca-app-pub-3506417530430977/5085061167'
      : 'ca-app-pub-3940256099942544/1712485313';

  static const androidBanner = _production
      ? 'ca-app-pub-3506417530430977/9738622046'
      : 'ca-app-pub-3940256099942544/9214589741';
  static const iosBanner = _production
      ? 'ca-app-pub-3506417530430977/7112458704'
      : 'ca-app-pub-3940256099942544/2435281174';
}
