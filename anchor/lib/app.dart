import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/constants/env_config.dart';
import 'core/design/anchor_theme.dart';
import 'core/permissions/permissions_provider.dart';
import 'core/permissions/permissions_screen.dart';
import 'core/router/app_router.dart';
import 'core/services/cloud_sync_service.dart';
import 'core/services/focus_guard_service.dart';
import 'core/services/mcp_bridge_service.dart';
import 'core/services/notification_feed_service.dart';
import 'core/theme/app_theme.dart';
import 'data/local/daos/settings_dao.dart';
import 'data/local/database.dart' show AppSetting, AppSettingsCompanion;
import 'features/streak/services/widget_sync_service.dart';
import 'modules/smarterphone/launcher_service.dart';
import 'modules/smarterphone/smarterphone_models.dart';
import 'providers/api_provider.dart';
import 'providers/database_provider.dart';

/// Anchor app widget.
/// Shows Android permissions onboarding when required, then launches the main router.
class AnchorApp extends ConsumerWidget {
  const AnchorApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final permissionsAsync = ref.watch(permissionsGrantedProvider);
    final noColorMode = ref.watch(
      smarterPhoneProvider.select((s) => s.noColorMode),
    );
    final focusMonochrome = ref.watch(
      focusGuardProvider.select((g) => g.isFocusMonochromeActive),
    );
    final effectiveMonochrome = noColorMode || focusMonochrome;

    ref.listen<bool>(
      smarterPhoneProvider.select((s) => s.noColorMode),
      (_, next) {
        final focusActive = ref.read(focusGuardProvider).isFocusMonochromeActive;
        ref.read(focusGuardProvider.notifier).setAlwaysBwSynced(next);
        LauncherService.instance.setSystemGrayscale(next || focusActive);
      },
    );
    ref.listen<bool>(
      focusGuardProvider.select((g) => g.isFocusMonochromeActive),
      (_, next) {
        final alwaysBw = ref.read(smarterPhoneProvider).noColorMode;
        LauncherService.instance.setSystemGrayscale(alwaysBw || next);
      },
    );

    Widget applyNoColor(Widget child) => effectiveMonochrome
        ? ColorFiltered(colorFilter: kGrayscaleColorFilter, child: child)
        : child;

    Widget permissions() => applyNoColor(
          PermissionsScreen(
            onPermissionsGranted: () {
              ref.invalidate(permissionsGrantedProvider);
            },
          ),
        );

    // A single MaterialApp.router, so the URL the web app was opened with
    // reaches GoRouter. An outer MaterialApp would replace it with '/'.
    return MaterialApp.router(
      title: 'Anchor',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      routerConfig: appRouter,
      builder: (context, child) => permissionsAsync.when(
        // _ApiInitializer stays outside applyNoColor so that switching
        // grayscale on or off does not run the start-up work again.
        data: (granted) => granted
            ? _ApiInitializer(
                child: applyNoColor(child ?? const SizedBox.shrink()),
              )
            : permissions(),
        loading: () => applyNoColor(const _LoadingScreen()),
        error: (e, s) => permissions(),
      ),
    );
  }
}

/// Values from `.env` for the settings that are still empty. What the user saved
/// in the app is never overwritten.
@visibleForTesting
AppSettingsCompanion settingsFromEnv(
  AppSetting saved, {
  String? todoistToken,
  String? geminiKey,
  String? userName,
  String? weatherCity,
}) {
  Value<String?> fill(String? current, String? fromEnv) =>
      (current ?? '').isEmpty && (fromEnv ?? '').isNotEmpty
          ? Value(fromEnv)
          : const Value.absent();

  return AppSettingsCompanion(
    todoistApiToken: fill(saved.todoistApiToken, todoistToken),
    geminiApiKey: fill(saved.geminiApiKey, geminiKey),
    userName: fill(saved.userName, userName),
    weatherCity: fill(saved.weatherCity, weatherCity),
  );
}

/// Fills empty settings from `.env` and returns the result. One transaction, so a
/// value saved at the same moment is not replaced.
@visibleForTesting
Future<AppSetting> loadSettingsWithEnv(
  SettingsDao dao, {
  String? todoistToken,
  String? geminiKey,
  String? userName,
  String? weatherCity,
}) {
  return dao.transaction(() async {
    await dao.updateSettings(
      settingsFromEnv(
        await dao.getSettings(),
        todoistToken: todoistToken,
        geminiKey: geminiKey,
        userName: userName,
        weatherCity: weatherCity,
      ),
    );
    return dao.getSettings();
  });
}

/// Initializes APIs from saved settings and starts notification listeners.
class _ApiInitializer extends ConsumerStatefulWidget {
  final Widget child;
  const _ApiInitializer({required this.child});

  @override
  ConsumerState<_ApiInitializer> createState() => _ApiInitializerState();
}

class _ApiInitializerState extends ConsumerState<_ApiInitializer> {
  @override
  void initState() {
    super.initState();
    _initApis();
  }

  Future<void> _initApis() async {
    // The app can close during any await here, and ref is unusable after that.
    await EnvConfig.load();
    if (!mounted) return;

    // .env goes into the settings first, so everything below reads one source.
    final settings = await loadSettingsWithEnv(
      ref.read(settingsDaoProvider),
      todoistToken: EnvConfig.todoistApiToken,
      geminiKey: EnvConfig.geminiApiKey,
      userName: EnvConfig.userName,
      weatherCity: EnvConfig.weatherCity,
    );
    if (!mounted) return;

    final todoistApi = ref.read(todoistApiProvider);
    final geminiApi = ref.read(geminiApiProvider);

    final todoistToken = settings.todoistApiToken ?? '';
    if (todoistToken.isNotEmpty) {
      todoistApi.setToken(todoistToken);
    }

    final geminiKey = settings.geminiApiKey ?? '';
    if (geminiKey.isNotEmpty) {
      geminiApi.setApiKey(geminiKey);
    }

    geminiApi.setModel(settings.geminiModel);

    // Initialize local AI coordinator (scans installed GGUFs & probes Ollama).
    await ref.read(localAiServiceProvider).initialize();
    if (!mounted) return;

    await ref.read(notificationFeedProvider.notifier).ensureListening();
    debugPrint('[App] Notification & WhatsApp Feed Initialized');

    final prefs = await SharedPreferences.getInstance();
    final noColor = prefs.getBool('sp_no_color_mode') ?? false;
    final focusBw = (prefs.getBool('fg_focus_session_active') ?? false) &&
        (prefs.getBool('fg_focus_bw') ?? true);
    if (noColor || focusBw) {
      await LauncherService.instance.setSystemGrayscale(true);
    }
    final retroEnabled = prefs.getBool('sp_retro_mode') ?? false;
    final status = await LauncherService.instance.getSystemStatus();
    if (!mounted) return;
    // Connect and sync Mac <-> Android data + API keys in background
    ref.read(cloudSyncProvider.notifier).syncNow(silent: true);
    if (retroEnabled || status.isDefaultLauncher) {
      appRouter.go(Routes.smarterPhone);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(widgetSyncProvider);
    ref.watch(cloudSyncProvider);
    ref.watch(mcpBridgeProvider);
    return widget.child;
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AnchorTheme.background,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: AnchorTheme.accent,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: AnchorTheme.accent.withValues(alpha: 0.25),
                    blurRadius: 20,
                  ),
                ],
              ),
              child: const Icon(
                Icons.anchor_rounded,
                color: AnchorTheme.onAccent,
                size: 28,
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'ANCHOR',
              style: AnchorTheme.display(20, letterSpacing: 4),
            ),
            const SizedBox(height: 6),
            Text(
              'Your Life. Owned.',
              style: AnchorTheme.body(13, color: AnchorTheme.textMuted),
            ),
            const SizedBox(height: 28),
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AnchorTheme.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
