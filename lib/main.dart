import 'dart:async';

import 'package:flame/flame.dart';
import 'dart:ui';

//localization
import 'package:figureout/src/config/config.dart';
import 'package:figureout/src/config/translation_data.dart';
import 'package:figureout/src/services/localization_service.dart';
import 'package:figureout/src/services/translation_sheet_service.dart';
import 'package:figureout/src/config/theme_mode_scope.dart';

// common libraries
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

// our library
import 'package:firebase_core/firebase_core.dart';
import 'package:figureout/src/services/sheet_service.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:figureout/src/routes/main_game_screen.dart';
import 'package:figureout/src/routes/main_menu.dart';
import 'package:figureout/src/routes/mission_select.dart';
import 'package:figureout/src/routes/stage_select.dart';
import 'package:figureout/src/routes/endless_game_screen.dart';
import 'package:figureout/src/routes/credits_screen.dart';
import 'package:figureout/src/routes/open_source_info_screen.dart';
import 'package:figureout/src/services/achievement_service.dart';
import 'package:figureout/src/routes/achievements_screen.dart';
import 'package:figureout/src/routes/settings_screen.dart';
import 'package:figureout/src/routes/sunny_games_screen.dart';
import 'package:figureout/src/routes/user_data_screen.dart';
import 'package:figureout/src/routes/tutorial_screen.dart';
import 'package:figureout/src/routes/route_args.dart';
import 'package:figureout/src/services/audio_manager.dart';
import 'package:figureout/src/services/ad_manager.dart';
import 'package:figureout/src/services/analytics_service.dart';
import 'package:figureout/src/services/logger_service.dart';
import 'package:figureout/src/services/leaderboard_service.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();
final RouteObserver<ModalRoute<void>> routeObserver =
    RouteObserver<ModalRoute<void>>();

List<StageData> cachedStages = [];
List<String> cachedStageSheetNames = [];

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await dotenv.load(fileName: "assets/.env", isOptional: true);

  await AnalyticsService.instance.init(apiKey: dotenv.env['AMPLITUDE_API']);

  final userId = await LeaderboardService.getOrCreateUuid();
  await AnalyticsService.instance.setUserId(userId);

  AnalyticsService.instance.logEvent('app_open');

  final deviceLocale = PlatformDispatcher.instance.locale;
  final deviceLang = deviceLocale.languageCode;

  const hantRegions = ['TW', 'HK', 'MO'];

  String resolveLocale() {
    if (deviceLang == 'zh') {
      final script = deviceLocale.scriptCode;
      if (script == 'Hant') return 'zh-Hant';
      if (script == 'Hans') return 'zh-Hans';
      return hantRegions.contains(deviceLocale.countryCode)
          ? 'zh-Hant'
          : 'zh-Hans';
    }
    return supportedLanguages.contains(deviceLang)
        ? deviceLang
        : 'en'; // fallback
  }

  final prefs = await SharedPreferences.getInstance();
  final savedLocale = prefs.getString(localeOverridePrefsKey);
  final locale =
      (savedLocale != null && supportedLanguages.contains(savedLocale))
      ? savedLocale
      : resolveLocale();

  final storedThemeMode = prefs.getString(themeModePreferenceKey);
  final initialThemeMode = storedThemeMode != null
      ? AppThemeMode.fromStorage(storedThemeMode)
      // 3단(System) 옵션 도입 이전 bool 저장값 마이그레이션. 새 설치는 기본 Light.
      : (prefs.getBool(themeModePrefsKey) == true
            ? AppThemeMode.dark
            : AppThemeMode.light);
  themeModeNotifier.value = initialThemeMode;
  isDarkModeNotifier.value = resolveIsDarkMode(initialThemeMode);

  // Settings > User Data 화면에 표시할 사용 기록 갱신
  if (prefs.getString(userDataStartDatePrefsKey) == null) {
    await prefs.setString(
      userDataStartDatePrefsKey,
      DateTime.now().toIso8601String(),
    );
  }
  await prefs.setInt(
    userDataUseCountPrefsKey,
    (prefs.getInt(userDataUseCountPrefsKey) ?? 0) + 1,
  );

  // 로컬 데이터를 기본값으로 두고, 시트에 등록된 키만 덮어쓴다.
  // (시트에 아직 키가 없는 항목도 로컬 폴백으로 항상 표시되도록)
  final Map<String, Map<String, String>> translations = Map.of(translationData);

  try {
    // Google Sheet에서 번역 로드
    final sheetTranslations = await TranslationSheetService()
        .fetchTranslations()
        .timeout(const Duration(seconds: 5));
    if (sheetTranslations.isEmpty) {
      throw Exception('Empty translation sheet');
    }
    // 언어별로 병합: 시트 값이 있으면 덮어쓰고, 없으면 로컬 폴백 값을 유지한다.
    for (final entry in sheetTranslations.entries) {
      translations[entry.key] = {...?translations[entry.key], ...entry.value};
    }
    debugPrint('[i18n] Loaded translations from Google Sheet');
  } catch (e) {
    // 실패 시 local Dart fallback만 사용
    debugPrint('[i18n] Failed to load sheet, using local translations only');
    debugPrint(e.toString());
  }

  // 조작 안내의 변경된 영어 문구는 시트의 기존 문구보다 우선한다.
  for (final key in const ['howto_trap', 'howto_hold', 'howto_tap_to_play']) {
    translations[key] = {
      ...translations[key]!,
      'en': translationData[key]!['en']!,
    };
  }
  cachedTranslations = translations;
  i18n = LocalizationService(locale, translations);

  try {
    final service = SheetService();
    final allSheetNames = await service.fetchSheetNames().timeout(
      const Duration(seconds: 8),
    );
    final stageNames = allSheetNames
        .where((n) => n.startsWith('Stage') || n.startsWith('Stages'))
        .toList();
    cachedStageSheetNames = stageNames.isNotEmpty ? stageNames : allSheetNames;
    cachedStages = await service
        .fetchData(preloadedSheetNames: allSheetNames)
        .timeout(const Duration(seconds: 8));
    debugPrint('[Sheet] Loaded ${cachedStages.length} stages at startup');
  } catch (e) {
    debugPrint('[Sheet] Initial fetch failed: $e');
  }

  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp, // Lock to portrait orientation
  ]);

  // 로그 초기화
  final apiKey = dotenv.env['GOOGLESHEETAPIKEY'];
  final sheetId = dotenv.env['GOOGLESHEETID'];

  if (apiKey != null && sheetId != null) {
    await LoggerService.instance.init(apiKey: apiKey, sheetId: sheetId);
  } else {
    debugPrint('[Logger] Missing Google Sheet credentials. Logger disabled.');
  }

  try {
    await Firebase.initializeApp();
  } catch (e) {
    debugPrint('[Firebase Init Error] $e');
  }

  Flame.device.fullScreen();

  await AudioManager.instance.init();
  if (kIsWeb) {
    // 브라우저의 오디오 사용자 입력 대기가 첫 화면 표시를 막지 않도록 한다.
    unawaited(AudioManager.instance.playBGM());
  } else {
    await AudioManager.instance.playBGM();
  }

  runApp(FigureoutMain());
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => AdManager.instance.init(),
  );
}

class FigureoutMain extends StatelessWidget {
  const FigureoutMain({super.key});

  @override
  Widget build(BuildContext context) {
    return const _FigureoutApp();
  }
}

class _FigureoutApp extends StatefulWidget {
  const _FigureoutApp();

  @override
  State<_FigureoutApp> createState() => _FigureoutAppState();
}

class _FigureoutAppState extends State<_FigureoutApp>
    with WidgetsBindingObserver {
  static const _webPreviewSize = Size(375, 812);
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _router = _buildRouter();
    unawaited(AchievementService.recordVisit());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(AchievementService.recordVisit());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // System 테마를 선택한 상태에서 OS 다크모드가 바뀌면 앱도 실시간으로 따라간다.
  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    if (themeModeNotifier.value == AppThemeMode.system) {
      isDarkModeNotifier.value = resolveIsDarkMode(AppThemeMode.system);
    }
  }

  GoRouter _buildRouter() {
    List<StageData> stagesForRoute(Object? extra) => switch (extra) {
      StageRouteArgs(:final stages) => stages,
      final List<StageData> stages => stages,
      _ => cachedStages,
    };

    MissionRouteArgs? missionForRoute(GoRouterState state) {
      final extra = state.extra;
      if (extra is MissionRouteArgs) return extra;
      final index = int.tryParse(state.uri.queryParameters['stage'] ?? '');
      if (index == null || index < 0 || index >= cachedStages.length) {
        return null;
      }
      return MissionRouteArgs(stages: cachedStages, stageIndex: index);
    }

    return GoRouter(
      navigatorKey: rootNavigatorKey,
      initialLocation: '/',
      observers: [routeObserver],
      routes: [
        GoRoute(path: '/', builder: (context, state) => const MainMenuScreen()),
        GoRoute(
          path: '/achievements',
          builder: (context, state) => const AchievementsScreen(),
        ),
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsScreen(),
          routes: [
            GoRoute(
              path: 'tutorial',
              builder: (context, state) => const TutorialScreen(),
            ),
            GoRoute(
              path: 'user-data',
              builder: (context, state) => const UserDataScreen(),
            ),
            GoRoute(
              path: 'credits',
              builder: (context, state) => const CreditsScreen(),
            ),
            GoRoute(
              path: 'open-source-info',
              builder: (context, state) => const OpenSourceInfoScreen(),
            ),
            GoRoute(
              path: 'sunny-games',
              builder: (context, state) => const SunnyGamesScreen(),
            ),
          ],
        ),
        GoRoute(
          path: '/stages',
          redirect: (context, state) =>
              stagesForRoute(state.extra).isEmpty ? '/' : null,
          builder: (context, state) {
            final extra = state.extra;
            return StageSelectScreen(
              stages: stagesForRoute(extra),
              initialStageIndex: extra is StageRouteArgs
                  ? extra.initialStageIndex
                  : 0,
            );
          },
        ),
        GoRoute(
          path: '/missions',
          redirect: (context, state) =>
              missionForRoute(state) == null ? '/stages' : null,
          builder: (context, state) {
            final data = missionForRoute(state);
            if (data == null) {
              return cachedStages.isEmpty
                  ? const MainMenuScreen()
                  : StageSelectScreen(stages: cachedStages);
            }
            return MissionSelectScreen(
              stages: data.stages,
              stageIndex: data.stageIndex,
            );
          },
        ),
        GoRoute(
          path: '/game',
          redirect: (context, state) =>
              state.extra is GameRouteArgs ? null : '/stages',
          builder: (context, state) {
            final data = state.extra as GameRouteArgs;
            return MainGameScreen(
              stages: data.stages,
              stageIndex: data.stageIndex,
              missionIndex: data.missionIndex,
            );
          },
        ),
        GoRoute(
          path: '/endless',
          builder: (context, state) => const EndlessGameScreen(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // ThemeModeScope는 isDarkModeNotifier와 localeRevisionNotifier를 합친
    // appUiRevisionListenable을 구독한다. 화면들은 각자 ThemeModeScope.of(context)로
    // 구독해서 다크모드든 언어든 값이 바뀌면 그 자리에서 다시 그려지고(라우터는 그대로라
    // 네비게이션 스택이 유지된다), 여기 이 Builder도 마찬가지로 다시 그려져 테마 색을
    // 새로 적용한다.
    return ThemeModeScope(
      notifier: appUiRevisionListenable,
      child: Builder(
        builder: (context) {
          final dark = ThemeModeScope.of(context);
          final app = MaterialApp.router(
            routerConfig: _router,
            debugShowCheckedModeBanner: false,
            title: "figure out",
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                size: kIsWeb ? _webPreviewSize : null,
                textScaler: TextScaler.noScaling,
              ),
              child: child!,
            ),
            theme: ThemeData(
              brightness: dark ? Brightness.dark : Brightness.light,
              scaffoldBackgroundColor: Color(dark ? darkBgColor : bgColor),
              appBarTheme: AppBarTheme(
                backgroundColor: Color(dark ? darkBgColor : bgColor),
              ),
            ),
          );
          if (!kIsWeb) return app;

          // Figma의 375 × 812 화면을 비율 그대로 미리 보여 준다.
          return ColoredBox(
            color: const Color(0xFF202124),
            child: Center(
              child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox.fromSize(size: _webPreviewSize, child: app),
              ),
            ),
          );
        },
      ),
    );
  }
}
