import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';

class AnalyticsService {
  AnalyticsService._();

  static final AnalyticsService instance = AnalyticsService._();

  FirebaseAnalytics? _analytics;

  Future<void> init() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS) ||
        _analytics != null) {
      return;
    }

    try {
      // Register once before the first await, independently of the ad flow.
      _analytics = FirebaseAnalytics.instance;
      await logEvent('app_launched');
    } catch (e, stackTrace) {
      debugPrint('[Analytics] initialization failed: $e');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> logEvent(
    String eventName, {
    Map<String, Object>? properties,
  }) async {
    final analytics = _analytics;
    if (analytics == null) return;

    if (kDebugMode) {
      debugPrint('[Analytics] event=$eventName properties=${properties ?? {}}');
    }

    try {
      await analytics.logEvent(
        name: eventName,
        parameters: {
          ...?properties,
          'build_type':
              kReleaseMode && !const bool.fromEnvironment('FIGUREOUT_QA_APK')
              ? 'production'
              : 'qa',
        },
      );
    } catch (e, stackTrace) {
      debugPrint('[Analytics] $eventName failed: $e');
      debugPrintStack(stackTrace: stackTrace);
    }
  }
}
