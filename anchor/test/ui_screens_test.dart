import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anchor/core/services/ai_control_service.dart';
import 'package:anchor/core/services/ai_phone_advisor.dart';
import 'package:anchor/core/services/app_update_service.dart';
import 'package:anchor/core/services/cloud_sync_service.dart';
import 'package:anchor/core/services/focus_guard_service.dart';
import 'package:anchor/modules/smarterphone/launcher_service.dart';
import 'package:anchor/core/services/mcp_bridge_service.dart';
import 'package:anchor/core/services/notification_feed_service.dart';
import 'package:anchor/core/services/phone_optimizer_service.dart';
import 'package:anchor/core/services/usage_stats_service.dart';
import 'package:anchor/core/theme/app_theme.dart';
import 'package:anchor/core/widgets/main_shell.dart';
import 'package:anchor/data/local/database.dart';
import 'package:anchor/data/local/local_ai_models.dart';
import 'package:anchor/data/local/local_ai_service.dart';
import 'package:anchor/data/remote/gemini_api.dart';
import 'package:anchor/data/remote/todoist_api.dart';
import 'package:anchor/modules/task_center/task_center_screen.dart';
import 'package:anchor/data/remote/weather_api.dart';
import 'package:anchor/features/streak/models/streak_day.dart';
import 'package:anchor/modules/english/english_test_screen.dart';
import 'package:anchor/modules/english/english_word_model.dart';
import 'package:anchor/modules/independence_clock/independence_clock_screen.dart';
import 'package:anchor/modules/independence_clock/wallpaper_screen.dart';
import 'package:anchor/modules/morning_brief/morning_brief_screen.dart'
    show weatherProvider;
import 'package:anchor/modules/settings/widgets/local_ai_settings_section.dart';
import 'package:anchor/modules/smarterphone/smarter_wallpaper_painter.dart';
import 'package:anchor/modules/smarterphone/smarterphone_launcher_screen.dart';
import 'package:anchor/modules/smarterphone/smarterphone_models.dart';
import 'package:anchor/modules/whatsapp_digest/whatsapp_notification_service.dart';
import 'package:anchor/providers/api_provider.dart';
import 'package:anchor/providers/journey_config_provider.dart';
import 'package:anchor/providers/screen_time_provider.dart';
import 'package:anchor/providers/task_provider.dart';

class _TestLocalAiService extends LocalAiService {
  @override
  Future<void> initialize() async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'mcp_server_enabled': false});
  });

  group('JourneyConfig', () {
    test('calculates elapsedDays safely and clamps negative remaining', () {
      const config = JourneyConfig(
        totalDays: 100,
        daysRemaining: 40,
        progress: 0.6,
        label: 'Launch Goal',
      );
      expect(config.elapsedDays, 60);
      expect(config.hasStartDate, isFalse);

      const over = JourneyConfig(totalDays: 10, daysRemaining: 25);
      expect(over.elapsedDays, 0);
    });
  });

  group('EnglishTestScreen', () {
    testWidgets('handles fewer than 4 words without RangeError',
        (tester) async {
      const singleWord = [
        EnglishWord(
          word: 'Articulate',
          meaning: 'Expressing ideas clearly',
          exampleSentence: 'Be articulate.',
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const EnglishTestScreen(words: singleWord),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Articulate'), findsOneWidget);
      expect(find.text('Expressing ideas clearly'), findsOneWidget);

      await tester.tap(find.text('Expressing ideas clearly'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      expect(find.textContaining('1 / 1'), findsOneWidget);
    });
  });

  group('MainShell responsive navigation', () {
    Widget buildShellApp() {
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          ShellRoute(
            builder: (context, state, child) => MainShell(child: child),
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => const Center(child: Text('Brief Body')),
              ),
              GoRoute(
                path: '/tasks',
                builder: (_, _) => const Center(child: Text('Tasks Body')),
              ),
              GoRoute(
                path: '/clock',
                builder: (_, _) => const Center(child: Text('Clock Body')),
              ),
            ],
          ),
        ],
      );

      return ProviderScope(
        child: MaterialApp.router(
          theme: AppTheme.darkTheme,
          routerConfig: router,
        ),
      );
    }

    testWidgets('shows bottom pill nav and More button on mobile viewport',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildShellApp());
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Brief Body'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);
      expect(find.text('DAILY RHYTHM'), findsNothing);
    });

    testWidgets('shows desktop nav rail sections on wide desktop viewport',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildShellApp());
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Brief Body'), findsOneWidget);
      expect(find.text('DAILY RHYTHM'), findsOneWidget);
      expect(find.text('TOOLS & INTEL'), findsOneWidget);
      expect(find.text('AI Coach'), findsOneWidget);
    });
  });

  group('IndependenceClockScreen', () {
    List<Override> clockOverrides() {
      final start = DateTime(2026, 1, 1);
      final target = DateTime(2026, 12, 31);
      return [
        journeyConfigProvider.overrideWith(
          (ref) async => JourneyConfig(
            startDate: start,
            goalDate: target,
            totalDays: 364,
            daysRemaining: 120,
            progress: 244 / 364,
            label: 'Financial Freedom',
          ),
        ),
        journalStreakProvider.overrideWith((ref) async => 6),
        currentWeekCheckInsProvider.overrideWith(
          (ref) async => [DateTime.now()],
        ),
        monthlyCheckInsProvider.overrideWith(
          (ref, month) async => [DateTime.now()],
        ),
        streakDaysProvider.overrideWith(
          (ref) async => [
            StreakDay(date: start, isCompleted: true, intensity: 0.9),
          ],
        ),
      ];
    }

    testWidgets('renders countdown, dates, and streak tracker on mobile',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: clockOverrides(),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const IndependenceClockScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 1500));

      expect(find.text('Independence Clock'), findsOneWidget);
      expect(find.text('until Financial Freedom'), findsOneWidget);
      expect(find.text('FOCUS STREAK'), findsOneWidget);
      expect(find.text('6'), findsOneWidget);
      expect(find.text('Dec 31, 2026'), findsOneWidget);
    });

    testWidgets('renders two-column desktop clock layout cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: clockOverrides(),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const IndependenceClockScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 1500));

      expect(find.text('Independence Clock'), findsOneWidget);
      expect(find.text('FOCUS STREAK'), findsOneWidget);
      expect(find.text('PACE CHECK'), findsOneWidget);
      expect(find.text('Jan 1, 2026'), findsOneWidget);
    });
  });

  group('Local AI configuration & UI', () {
    test('strips closed and unclosed thinking blocks from model output', () {
      const sample =
          '<think>reasoning step 1\nstep 2</think>\nFocus on your top 2 tasks.';
      expect(
        LocalAiService.stripThinkingBlocks(sample),
        'Focus on your top 2 tasks.',
      );

      const truncated = 'Finish DSA revision.<think>partial thought';
      expect(
        LocalAiService.stripThinkingBlocks(truncated),
        'Finish DSA revision.',
      );
    });

    test('contains Qwen3 0.6B default preset and parses modes cleanly', () {
      expect(kLocalGgufPresets.first.id, 'qwen3-0.6b');
      expect(AiProviderMode.fromKey('on_device'), AiProviderMode.onDevice);
      expect(AiProviderMode.fromKey('ollama'), AiProviderMode.ollama);
      expect(AiProviderMode.fromKey('unknown'), AiProviderMode.auto);
    });

    testWidgets('LocalAiSettingsSection renders backend modes & GGUF presets',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localAiServiceProvider.overrideWith((_) => _TestLocalAiService()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const Scaffold(
              body: SingleChildScrollView(
                child: LocalAiSettingsSection(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('AI Backend Mode'), findsOneWidget);
      expect(find.text('Qwen3 0.6B'), findsOneWidget);
      expect(find.text('Local Ollama Server (Host / LAN)'), findsOneWidget);
    });

    test('ThinkTagStreamFilter suppresses split thinking tags while streaming',
        () {
      final filter = ThinkTagStreamFilter();
      final out = StringBuffer();
      const chunks = [
        '<thi',
        'nk>hidden',
        ' reasoning step</th',
        'ink>\nFocus on ',
        'two deep blocks',
        '<think>unfinished',
      ];
      for (final chunk in chunks) {
        out.write(filter.addChunk(chunk));
      }
      out.write(filter.flush());
      expect(out.toString().trim(), 'Focus on two deep blocks');
    });
  });

  group('SmarterPhone minimalist mode', () {
    test('Follow Sun switches between Classic LCD and Dark palettes cleanly',
        () {
      final dayPalette = resolveSmarterPhonePalette(
        'classic',
        followSun: true,
        now: DateTime(2026, 12, 3, 12, 0),
      );
      final nightPalette = resolveSmarterPhonePalette(
        'classic',
        followSun: true,
        now: DateTime(2026, 12, 3, 22, 0),
      );
      expect(dayPalette.isDarkDefault, isFalse);
      expect(nightPalette.isDarkDefault, isTrue);

      const withWidgets = SmarterPhoneState(activeWidgets: ['checklist']);
      const noWidgets = SmarterPhoneState(activeWidgets: []);
      expect(withWidgets.maxEssentials, 20);
      expect(noWidgets.maxEssentials, 32);
    });

    testWidgets('SmarterPhoneLauncherScreen renders Retro LCD essentials & tools',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            journeyConfigProvider.overrideWith((_) async => const JourneyConfig()),
            activeTasksProvider.overrideWith((_) => Stream.value(const [])),
            topTasksProvider.overrideWith((_) async => const []),
            weatherProvider.overrideWith(
                (_) async => const WeatherData(temperature: 22.0, weatherCode: 0)),
            todayScreenTimeProvider.overrideWith((_) async => 25),
            todayGameMinutesProvider.overrideWith((_) async => 15),
            todayBgmiMinutesProvider.overrideWith((_) async => 15),
            rawUsageStatsProvider.overrideWith((_) async => const []),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const SmarterPhoneLauncherScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('INDIA (IST)'), findsOneWidget);
      expect(find.text('SCREEN TIME'), findsOneWidget);
      expect(find.text('BGMI TODAY'), findsOneWidget);
      expect(find.text('MCP'), findsOneWidget);
      expect(find.text('OPT'), findsOneWidget);
      expect(find.text('TODAY (0)'), findsOneWidget);
      expect(find.text('HABITS'), findsOneWidget);
      expect(find.text('SETTINGS'), findsOneWidget);
      expect(find.text('APPS'), findsOneWidget);
    });

    test('BGMI categorization & MCP JSON-RPC tool dispatch work cleanly', () async {
      expect(getAppDisplayName('com.pubg.imobile'), 'BGMI');
      expect(getDefaultCategory('com.pubg.imobile'), 'Game');

      final container = ProviderContainer();
      addTearDown(container.dispose);

      final mcp = container.read(mcpBridgeProvider.notifier);
      final initResp = await mcp.handleJsonRpc({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {},
      });
      expect(initResp?['result']?['serverInfo']?['name'],
          'anchor-smarterphone-mcp');

      final blockResp = await mcp.handleJsonRpc({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': {
          'name': 'block_app',
          'arguments': {'app': 'instagram'},
        },
      });
      expect(blockResp?['result']?['isError'], isFalse);
      expect(
        container.read(focusGuardProvider).blockedPackages,
        contains('com.instagram.android'),
      );
    });

    test('FocusGuard enforces blocked apps, weekend games, and game timer', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final ctrl = container.read(focusGuardProvider.notifier);
      await ctrl.blockPackage('com.instagram.android', label: 'Instagram');
      await ctrl.setGameWeekendsOnly(true);
      await ctrl.setGameDailyLimitMinutes(20);

      final ig = ctrl.evaluateLaunch('com.instagram.android', label: 'Instagram');
      expect(ig.blocked, isTrue);
      expect(ig.reasonCode, 'blocked');

      // Thursday (weekday) -> games blocked
      final weekdaySnake = ctrl.evaluateLaunch(
        'smarter:snake',
        label: 'Snake',
        now: DateTime(2026, 12, 3, 14, 0),
      );
      expect(weekdaySnake.blocked, isTrue);
      expect(weekdaySnake.reasonCode, 'weekend_only');

      // Saturday -> games allowed within timer, blocked once limit reached
      final satAllowed = ctrl.evaluateLaunch(
        'smarter:snake',
        label: 'Snake',
        externalGameMinutesToday: 10,
        now: DateTime(2026, 12, 5, 14, 0),
      );
      expect(satAllowed.blocked, isFalse);
      expect(satAllowed.remainingGameMinutes, 10);

      final satExpired = ctrl.evaluateLaunch(
        'smarter:snake',
        label: 'Snake',
        externalGameMinutesToday: 25,
        now: DateTime(2026, 12, 5, 14, 0),
      );
      expect(satExpired.blocked, isTrue);
      expect(satExpired.reasonCode, 'game_limit');

      // BGMI (`com.pubg.imobile`) detected as game automatically & blocked at limit
      expect(FocusGuardController.looksLikeGame('com.pubg.imobile', label: 'BGMI'), isTrue);
      final bgmiExpired = ctrl.evaluateLaunch(
        'com.pubg.imobile',
        label: 'BGMI',
        externalGameMinutesToday: 20,
        now: DateTime(2026, 12, 5, 14, 0),
      );
      expect(bgmiExpired.blocked, isTrue);
      expect(bgmiExpired.reasonCode, 'game_limit');
    });

    test('WhatsApp normalization & AI action tag stripping work cleanly', () {
      expect(
        WhatsappNotificationService.isSummaryNotification(
          'WhatsApp',
          '5 messages from 2 chats',
        ),
        isTrue,
      );
      expect(
        WhatsappNotificationService.cleanChatTitle('CS Study Group (4 messages)'),
        'CS Study Group',
      );
      expect(
        AiControlService.stripActionTags(
          'Done. [[ACTION:block_app:instagram]] Stay focused.',
        ),
        'Done. Stay focused.',
      );
      expect(
        formatIndiaTime12h(DateTime.utc(2026, 12, 3, 16, 30)),
        '10:00p IST',
      );
    });

    testWidgets('WallpaperScreen Daily Wallpaper dialog closes and updates state',
        (tester) async {
      // Test on compact 320x700 viewport to ensure zero overflow errors.
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            journeyConfigProvider.overrideWith((_) async => const JourneyConfig()),
            streakDaysProvider.overrideWith((_) async => [
                  StreakDay(date: yesterday, isCompleted: true, intensity: 0.8),
                  StreakDay(date: now, isCompleted: true, intensity: 1.0),
                ]),
            currentStreakProvider.overrideWith((_) async => 2),
            activeTasksProvider.overrideWith((_) => Stream.value(const [])),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const WallpaperScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('Streak: 2d'), findsOneWidget);
      expect(find.text('Daily OFF'), findsOneWidget);
      expect(find.text('Retro'), findsOneWidget);
      await tester.ensureVisible(find.text('Retro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retro'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Daily OFF'));
      await tester.pumpAndSettle();

      expect(find.text('Enable'), findsOneWidget);
      await tester.tap(find.text('Enable'));
      await tester.pumpAndSettle();

      expect(find.text('Daily Wallpaper'), findsNothing);
      expect(find.text('Daily ON'), findsOneWidget);
    });

    test('RetroWallpaperPainter computes optimal pixel ratio safely', () {
      expect(computeOptimalWallpaperPixelRatio(360), closeTo(2.5, 0.01));
      expect(computeOptimalWallpaperPixelRatio(540), closeTo(2.0, 0.01));
      expect(computeOptimalWallpaperPixelRatio(1080), closeTo(1.5, 0.01));
    });

    testWidgets('RetroWallpaperPainter renders dotted HUD and grid styles cleanly',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 600,
              child: Column(
                children: [
                  Expanded(
                    child: CustomPaint(
                      painter: RetroWallpaperPainter(
                        style: 'hud',
                        palette: kSmarterPhonePalettes[0],
                        daysRemaining: 100,
                        totalDays: 365,
                        completedDays: const [true, true, false],
                        currentStreak: 2,
                        todayIndex: 2,
                        goalTitle: 'Focus Goal',
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Expanded(
                    child: CustomPaint(
                      painter: RetroWallpaperPainter(
                        style: 'grid',
                        palette: kSmarterPhonePalettes[1],
                        daysRemaining: 100,
                        totalDays: 365,
                        completedDays: const [true, true],
                        currentStreak: 2,
                        goalTitle: 'Focus Goal',
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    test('Black & White palette stays pure neutral across light, dark, and tint',
        () {
      final bwLight = resolveSmarterPhonePalette(
        'bw',
        followSun: false,
        polarity: 'light',
        tint: 9,
        contrast: 5,
      );
      expect(bwLight.bg, const Color(0xFFFFFFFF));
      expect(bwLight.ink, const Color(0xFF000000));
      expect(bwLight.colorIcons, isFalse);

      final bwDark = resolveSmarterPhonePalette(
        'bw',
        followSun: false,
        polarity: 'dark',
        tint: 1,
        contrast: 5,
      );
      expect(bwDark.bg, const Color(0xFF000000));
      expect(bwDark.ink, const Color(0xFFFFFFFF));
      expect(bwDark.colorIcons, isFalse);
    });

    test('Focus Mode switches SmarterPhone palette to pure Black & White', () {
      const inactiveGuard = FocusGuardState(
        focusSessionActive: false,
        focusBlackAndWhite: true,
      );
      const activeGuard = FocusGuardState(
        focusSessionActive: true,
        focusBlackAndWhite: true,
      );
      const colorState = SmarterPhoneState(colorwayId: 'color');

      expect(
        colorState
            .effectivePalette(forceMonochrome: inactiveGuard.isFocusMonochromeActive)
            .id,
        'color',
      );
      final focusPalette = colorState.effectivePalette(
        forceMonochrome: activeGuard.isFocusMonochromeActive,
      );
      expect(focusPalette.id, 'bw');
      expect(focusPalette.colorIcons, isFalse);
      expect(focusPalette.bg, const Color(0xFFFFFFFF));
      expect(focusPalette.ink, const Color(0xFF000000));
    });

    test('PhoneOptReport exposes full-phone grayscale and permission flags', () {
      const report = PhoneOptReport(
        systemGrayscaleEnabled: true,
        writeSecureSettingsGranted: true,
      );
      expect(report.systemGrayscaleEnabled, isTrue);
      expect(report.writeSecureSettingsGranted, isTrue);
    });

    test('AiPhoneAdvisor recommends B&W timing, apps to block, and Black Apps',
        () async {
      final plan = AiPhoneAdvisor.buildPlan(
        installedApps: const [
          InstalledAppInfo(
              packageName: 'com.instagram.android', label: 'Instagram'),
          InstalledAppInfo(
              packageName: 'com.google.android.youtube', label: 'YouTube'),
          InstalledAppInfo(packageName: 'com.pubg.imobile', label: 'BGMI'),
        ],
        usageStats: [
          AppUsageStat(
            packageName: 'com.instagram.android',
            totalTimeInForegroundMs: 42 * 60000,
          ),
          AppUsageStat(
            packageName: 'com.pubg.imobile',
            totalTimeInForegroundMs: 35 * 60000,
          ),
        ],
        guard: const FocusGuardState(),
        pendingTaskCount: 2,
        bgmiMinutesToday: 35,
        screenMinutesToday: 130,
        now: DateTime.utc(2026, 12, 5, 17, 0), // 22:30 IST
      );

      expect(plan.shouldEnableFullBwNow, isTrue);
      expect(plan.isImportantMoment, isTrue);
      expect(
        plan.recommendedBlockApps.map((e) => e.packageName),
        contains('com.instagram.android'),
      );
      expect(
        plan.recommendedBlackApps.map((e) => e.packageName),
        containsAll(['com.google.android.youtube', 'com.pubg.imobile']),
      );

      const upd = AppUpdateState(versionCode: 1, availableVersionCode: 2);
      expect(upd.hasNewerVersion, isTrue);

      final stats = SyncedPhoneStats.fromJson(const {
        'todayScreenTimeMinutes': 95,
        'todayBgmiMinutes': 22,
        'todayGameMinutes': 30,
        'deviceName': 'Nothing A015',
      });
      expect(stats.todayScreenTimeMinutes, 95);
      expect(stats.todayBgmiMinutes, 22);
      expect(stats.deviceName, 'Nothing A015');
    });

    test('GeminiApi.normalizeModel upgrades retired models to gemini-3.5-flash-lite',
        () {
      expect(GeminiApi.normalizeModel(null), 'gemini-3.5-flash-lite');
      expect(GeminiApi.normalizeModel(''), 'gemini-3.5-flash-lite');
      expect(
        GeminiApi.normalizeModel('gemini-2.0-flash'),
        'gemini-3.5-flash-lite',
      );
      expect(
        GeminiApi.normalizeModel('gemini-2.5-flash'),
        'gemini-3.5-flash-lite',
      );
      expect(
        GeminiApi.normalizeModel('gemini-2.5-pro'),
        'gemini-3.5-flash-lite',
      );
      expect(GeminiApi.normalizeModel('gemini-3.5-flash'), 'gemini-3.5-flash');
      expect(
        GeminiApi.normalizeModel('gemini-flash-lite-latest'),
        'gemini-flash-lite-latest',
      );
    });

    test('FocusGuard blocks any package including Settings and locks launcher switching',
        () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final ctrl = container.read(focusGuardProvider.notifier);
      await ctrl.blockPackage('com.android.settings', label: 'Settings');
      await ctrl.blockPackage('com.google.android.youtube', label: 'YouTube');

      final settingsDecision =
          ctrl.evaluateLaunch('com.android.settings', label: 'Settings');
      expect(settingsDecision.blocked, isTrue);
      expect(settingsDecision.reasonCode, 'blocked');

      final ytDecision =
          ctrl.evaluateLaunch('com.google.android.youtube', label: 'YouTube');
      expect(ytDecision.blocked, isTrue);

      await ctrl.applyCloudSnapshot({
        'blockedPackages': ['com.google.android.youtube'],
        'lockLauncherSettings': true,
      });
      // Inject simulated other launcher package into state via read/set
      expect(container.read(focusGuardProvider).lockLauncherSettings, isTrue);

      await ctrl.setLockLauncherSettings(false);
      expect(container.read(focusGuardProvider).lockLauncherSettings, isFalse);

      expect(normalizeWebDomain('https://www.Reddit.com/r/all'), 'reddit.com');
      const webGuard = FocusGuardState(
        blockedPackages: {'com.instagram.android', 'web:youtube.com'},
        bwPackages: {'web:x.com', 'com.google.android.youtube'},
      );
      expect(webGuard.blockedDomains, containsAll(['instagram.com', 'youtube.com']));
      expect(webGuard.bwDomains, containsAll(['x.com', 'youtube.com', 'youtu.be']));

      final macStat = AppUsageStat.fromMap(const {
        'packageName': 'com.microsoft.VSCode',
        'displayName': 'VS Code',
        'totalTimeInForeground': 450000,
      });
      expect(macStat.effectiveName, 'VS Code');
      expect(macStat.totalMinutes, 7);
      expect(getDefaultCategory('com.microsoft.VSCode'), 'productive');
      expect(getDefaultCategory('com.hnc.Discord'), 'distracted');
      expect(getDefaultCategory('com.valvesoftware.steam'), 'Game');
    });

    test('Todoist priority conversion and buildTaskTree multi-level subtasks work cleanly',
        () {
      expect(TodoistApi.fromTodoistPriority(4), 1);
      expect(TodoistApi.fromTodoistPriority(1), 4);
      expect(TodoistApi.toTodoistPriority(1), 4);
      expect(TodoistApi.toTodoistPriority(4), 1);

      final now = DateTime.utc(2026, 12, 10);
      final root = Task(
        id: 'todoist_root',
        title: 'DSA',
        priority: 4,
        isCompleted: false,
        createdAt: now,
        isRecurring: false,
        source: 'todoist',
        sortOrder: 1,
      );
      final mid = Task(
        id: 'todoist_mid',
        title: 'Array & hashing',
        priority: 4,
        parentId: 'todoist_root',
        isCompleted: false,
        createdAt: now,
        isRecurring: false,
        source: 'todoist',
        sortOrder: 2,
      );
      final leaf = Task(
        id: 'todoist_leaf',
        title: 'sort colors',
        priority: 4,
        parentId: 'todoist_mid',
        isCompleted: false,
        createdAt: now,
        isRecurring: false,
        source: 'todoist',
        sortOrder: 1,
      );

      final expanded = buildTaskTree([leaf, mid, root]);
      expect(expanded.map((e) => e.task.title).toList(),
          ['DSA', 'Array & hashing', 'sort colors']);
      expect(expanded.map((e) => e.depth).toList(), [0, 1, 2]);
      expect(expanded.first.totalDescendantCount, 2);

      final collapsed =
          buildTaskTree([leaf, mid, root], collapsedIds: {'todoist_mid'});
      expect(collapsed.map((e) => e.task.title).toList(),
          ['DSA', 'Array & hashing']);
    });
  });
}
