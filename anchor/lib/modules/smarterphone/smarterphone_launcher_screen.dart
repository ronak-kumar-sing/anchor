import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:wallpaper_manager_flutter/wallpaper_manager_flutter.dart';
import 'package:workmanager/workmanager.dart' as wm;

import '../../core/platform/native_bridge.dart';
import '../../core/router/app_router.dart';
import '../../core/services/ai_phone_advisor.dart';
import '../../core/services/app_update_service.dart';
import '../../core/services/background_service.dart';
import '../../core/services/cloud_sync_service.dart';
import '../../core/services/focus_guard_service.dart';
import '../../core/services/mcp_bridge_service.dart';
import '../../core/services/notification_feed_service.dart';
import '../../core/services/usage_stats_service.dart';
import '../../data/local/database.dart';
import '../../data/remote/weather_api.dart';
import '../../providers/database_provider.dart';
import '../../providers/journey_config_provider.dart';
import '../../providers/screen_time_provider.dart';
import '../../providers/sync_provider.dart';
import '../../providers/task_provider.dart';
import '../morning_brief/morning_brief_screen.dart' show weatherProvider;
import 'launcher_service.dart';
import 'pixel_icons.dart';
import 'smarter_wallpaper_painter.dart';
import 'smarterphone_models.dart';
import 'smarterphone_tools.dart';

const _spUuid = Uuid();

class SmarterPhoneLauncherScreen extends ConsumerStatefulWidget {
  const SmarterPhoneLauncherScreen({super.key});

  @override
  ConsumerState<SmarterPhoneLauncherScreen> createState() =>
      _SmarterPhoneLauncherScreenState();
}

class _SmarterPhoneLauncherScreenState
    extends ConsumerState<SmarterPhoneLauncherScreen>
    with WidgetsBindingObserver {
  DateTime _now = DateTime.now();
  Timer? _clockTimer;
  List<InstalledAppInfo> _apps = const [];
  PhoneSystemStatus _sysStatus = const PhoneSystemStatus();
  bool _loadingApps = true;
  bool _startupPromptsChecked = false;
  bool _isBlockedModalOpen = false;

  static const List<InstalledAppInfo> _builtInShortcuts = [
    InstalledAppInfo(packageName: 'smarter:ai', label: 'Anchor AI'),
    InstalledAppInfo(packageName: 'smarter:mcp', label: 'Gemini MCP'),
    InstalledAppInfo(packageName: 'smarter:optimize', label: 'Optimizer'),
    InstalledAppInfo(packageName: 'smarter:notifications', label: 'Alerts'),
    InstalledAppInfo(packageName: 'smarter:whatsapp', label: 'WhatsApp'),
    InstalledAppInfo(packageName: 'smarter:notes', label: 'Notes'),
    InstalledAppInfo(packageName: 'smarter:checklist', label: 'Checklist'),
    InstalledAppInfo(packageName: 'smarter:converter', label: 'Converter'),
    InstalledAppInfo(packageName: 'smarter:insights', label: 'Insights'),
    InstalledAppInfo(packageName: 'smarter:snake', label: 'Snake', isGame: true),
    InstalledAppInfo(packageName: 'smarter:anchor', label: 'Anchor'),
  ];

  void _syncSystemBarChrome() {
    final sp = ref.read(smarterPhoneProvider);
    final guard = ref.read(focusGuardProvider);
    final p = sp.effectivePalette(forceMonochrome: guard.isFocusMonochromeActive);
    final isLightBg = p.bg.computeLuminance() > 0.5;
    SystemChrome.setEnabledSystemUIMode(
      sp.hideNotificationBar ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: p.bg,
        statusBarIconBrightness: isLightBg ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: p.bg,
        systemNavigationBarIconBrightness:
            isLightBg ? Brightness.dark : Brightness.light,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _clockTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
        _refreshStatusOnly();
      }
    });
    _refreshSystemAndApps();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncSystemBarChrome();
      _checkPendingBlockedAndListeners();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() => _now = DateTime.now());
      _syncSystemBarChrome();
      _refreshStatusOnly();
      _checkPendingBlockedAndListeners();
      ref.invalidate(rawUsageStatsProvider);
      ref.invalidate(syncUsageStatsProvider);
      ref.invalidate(todayScreenTimeProvider);
      ref.invalidate(todayGameMinutesProvider);
      ref.invalidate(todayBgmiMinutesProvider);
      ref.invalidate(activeTasksProvider);
      ref.invalidate(topTasksProvider);
    }
  }

  Future<void> _checkPendingBlockedAndListeners() async {
    await ref.read(notificationFeedProvider.notifier).ensureListening();
    await ref.read(focusGuardProvider.notifier).refreshNativeStatus();
    final pending =
        await ref.read(focusGuardProvider.notifier).consumePendingBlockedPackage();
    if (pending == null || !mounted) return;
    final parts = pending.split('|');
    final pkg = parts.first;
    final nativeReason = parts.length > 1 ? parts[1] : '';
    await _presentBlockedPackage(pkg, nativeReason);
  }

  Future<void> _presentBlockedPackage(String pkg, String nativeReason) async {
    if (!mounted || _isBlockedModalOpen) return;
    final match = _apps.where((a) => a.packageName == pkg).toList();
    final app = match.isNotEmpty
        ? match.first
        : InstalledAppInfo(
            packageName: pkg,
            label: pkg == 'com.android.settings' ||
                    pkg.contains('permissioncontroller')
                ? 'Settings · Launcher'
                : getAppDisplayName(pkg),
          );
    final extGameMins = ref.read(todayGameMinutesProvider).valueOrNull ??
        await ref.read(todayGameMinutesProvider.future).catchError((_) => 0);
    var decision = ref.read(focusGuardProvider.notifier).evaluateLaunch(
          pkg,
          label: app.label,
          externalGameMinutesToday: extGameMins,
        );
    if (!decision.blocked && nativeReason.isNotEmpty) {
      decision = _buildNativeBlockDecision(app.label, nativeReason);
    }
    if (decision.blocked && mounted && !_isBlockedModalOpen) {
      final sp = ref.read(smarterPhoneProvider);
      final guard = ref.read(focusGuardProvider);
      _isBlockedModalOpen = true;
      try {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => _AppBlockedScreen(
              palette: sp.effectivePalette(
                forceMonochrome: guard.isFocusMonochromeActive,
              ),
              app: app,
              decision: decision,
            ),
          ),
        );
      } finally {
        _isBlockedModalOpen = false;
      }
    }
  }

  BlockDecision _buildNativeBlockDecision(String appLabel, String nativeReason) {
    switch (nativeReason) {
      case 'launcher_lock':
        return BlockDecision(
          blocked: true,
          isGame: false,
          reasonCode: 'launcher_lock',
          headline: 'LAUNCHER CHANGE LOCKED',
          detail:
              'Changing default Home launcher or leaving Anchor Home via Settings is blocked by Focus Guard.',
        );
      case 'weekend_only':
        return BlockDecision(
          blocked: true,
          isGame: true,
          reasonCode: 'weekend_only',
          headline: 'WEEKEND GAMES ONLY',
          detail: '$appLabel is locked until Saturday–Sunday.',
        );
      case 'game_limit':
        return BlockDecision(
          blocked: true,
          isGame: true,
          reasonCode: 'game_limit',
          headline: 'GAME TIMER EXPIRED',
          detail: 'Daily game timer reached for $appLabel.',
        );
      default:
        return BlockDecision(
          blocked: true,
          isGame: false,
          reasonCode: 'blocked',
          headline: '${appLabel.toUpperCase()} BLOCKED',
          detail: '$appLabel is locked by Anchor Focus Guard.',
        );
    }
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    super.dispose();
  }

  Future<void> _refreshStatusOnly() async {
    final status = await LauncherService.instance.getSystemStatus();
    if (mounted) setState(() => _sysStatus = status);
  }

  Future<void> _refreshSystemAndApps() async {
    final installed = await LauncherService.instance.getInstalledApps();
    final status = await LauncherService.instance.getSystemStatus();
    if (!mounted) return;
    final combined = [...installed, ..._builtInShortcuts];
    setState(() {
      _apps = combined;
      _sysStatus = status;
      _loadingApps = false;
    });

    final detectedGames = combined
        .where((a) =>
            a.isGame ||
            FocusGuardController.looksLikeGame(a.packageName, label: a.label))
        .map((a) => a.packageName);
    await ref
        .read(focusGuardProvider.notifier)
        .registerGamePackages(detectedGames);

    final seedPackages = _pickDefaultEssentials(combined);
    await ref
        .read(smarterPhoneProvider.notifier)
        .seedEssentialsIfEmpty(seedPackages);

    if (!kIsWeb && Platform.isAndroid && !_startupPromptsChecked && mounted) {
      _startupPromptsChecked = true;
      await _maybeShowStartupPopups(status);
    }
  }

  Future<void> _maybeShowStartupPopups(PhoneSystemStatus status) async {
    final prefs = await SharedPreferences.getInstance();
    final skipLauncherPrompt =
        prefs.getBool('sp_skip_default_launcher_prompt') ?? false;

    if (!status.isDefaultLauncher && !skipLauncherPrompt && mounted) {
      final sp = ref.read(smarterPhoneProvider);
      final guard = ref.read(focusGuardProvider);
      final p = sp.effectivePalette(forceMonochrome: guard.isFocusMonochromeActive);
      await _showDefaultLauncherPopup(p);
      if (!mounted) return;
    }

    final lastAdvisorMs = prefs.getInt('sp_last_ai_advisor_popup_ms') ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    // Show AI Focus/B&W intervention popup at most once every 4 hours automatically.
    if (nowMs - lastAdvisorMs < 4 * 60 * 60 * 1000) return;

    final guard = ref.read(focusGuardProvider);
    final sp = ref.read(smarterPhoneProvider);
    if (sp.noColorMode && guard.blockedPackages.isNotEmpty) return;

    final tasks = ref.read(activeTasksProvider).valueOrNull ?? const [];
    final rawStats = ref.read(rawUsageStatsProvider).valueOrNull ?? const [];
    final screenMins = ref.read(todayScreenTimeProvider).valueOrNull ?? 0;
    final bgmiMins = ref.read(todayBgmiMinutesProvider).valueOrNull ?? 0;
    final plan = AiPhoneAdvisor.buildPlan(
      installedApps: _apps,
      usageStats: rawStats,
      guard: guard,
      pendingTaskCount: tasks.length,
      bgmiMinutesToday: bgmiMins,
      screenMinutesToday: screenMins,
    );

    if (plan.isImportantMoment && mounted) {
      await prefs.setInt('sp_last_ai_advisor_popup_ms', nowMs);
      final p = sp.effectivePalette(forceMonochrome: guard.isFocusMonochromeActive);
      await _showAiAdvisorPopup(p, prebuiltPlan: plan);
    }
  }

  Future<void> _showDefaultLauncherPopup(SmarterPhonePalette p) async {
    await showDialog<void>(
      context: context,
      builder: (dlgCtx) => Dialog(
        backgroundColor: p.bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
          side: BorderSide(color: p.ink, width: 2.2),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                color: p.ink,
                child: Text(
                  'SET PHONE LAUNCHER DEFAULT',
                  style: spPixel(p.bg, 10.5),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Anchor SmarterPhone is not your default Home launcher yet. Make it default so your retro home screen, app blocker, Black Apps, and game timer always stay active on Home press.',
                style: spMono(p.ink, 13),
              ),
              const SizedBox(height: 14),
              InkWell(
                onTap: () async {
                  Navigator.pop(dlgCtx);
                  await LauncherService.instance.openHomeLauncherSettings();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  color: p.ink,
                  alignment: Alignment.center,
                  child: Text('SET DEFAULT NOW', style: spPixel(p.bg, 10.5)),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => Navigator.pop(dlgCtx),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          border: Border.all(color: p.ink, width: 1.5),
                        ),
                        alignment: Alignment.center,
                        child: Text('LATER', style: spPixel(p.ink, 9.5)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      onTap: () async {
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setBool(
                            'sp_skip_default_launcher_prompt', true);
                        if (dlgCtx.mounted) Navigator.pop(dlgCtx);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          border: Border.all(color: p.rule, width: 1.5),
                        ),
                        alignment: Alignment.center,
                        child: Text("DON'T ASK", style: spPixel(p.muted, 9.5)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAiAdvisorPopup(
    SmarterPhonePalette p, {
    AiPhonePlan? prebuiltPlan,
  }) async {
    final guard = ref.read(focusGuardProvider);
    final sp = ref.read(smarterPhoneProvider);
    final tasks = ref.read(activeTasksProvider).valueOrNull ?? const [];
    final rawStats = ref.read(rawUsageStatsProvider).valueOrNull ?? const [];
    final screenMins = ref.read(todayScreenTimeProvider).valueOrNull ?? 0;
    final bgmiMins = ref.read(todayBgmiMinutesProvider).valueOrNull ?? 0;

    final plan = prebuiltPlan ??
        AiPhoneAdvisor.buildPlan(
          installedApps: _apps,
          usageStats: rawStats,
          guard: guard,
          pendingTaskCount: tasks.length,
          bgmiMinutesToday: bgmiMins,
          screenMinutesToday: screenMins,
        );

    final selectedBlock = <String>{
      for (final s in plan.recommendedBlockApps) s.packageName,
      ...guard.blockedPackages,
    };
    final selectedBlack = <String>{
      for (final s in plan.recommendedBlackApps) s.packageName,
      ...guard.bwPackages,
    };
    var enableFullBw = sp.noColorMode || plan.shouldEnableFullBwNow;
    String? liveAiNote;
    bool fetchingAi = true;

    await showDialog<void>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          if (fetchingAi && liveAiNote == null) {
            AiPhoneAdvisor.fetchLiveAiGuidance(ref, plan).then((note) {
              if (!ctx.mounted) return;
              setDlgState(() {
                liveAiNote = note;
                fetchingAi = false;
              });
            });
          }

          return Dialog(
            backgroundColor: p.bg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.zero,
              side: BorderSide(color: p.ink, width: 2.2),
            ),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.82,
              ),
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    color: p.ink,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'ANCHOR AI · B&W & BLOCKER ADVISOR',
                            style: spPixel(p.bg, 9.5),
                          ),
                        ),
                        InkWell(
                          onTap: () => Navigator.pop(dlgCtx),
                          child: Text('X', style: spPixel(p.bg, 10)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(plan.importanceHeadline,
                              style: spPixel(p.ink, 9.5)),
                          const SizedBox(height: 4),
                          Text(
                            liveAiNote ?? plan.bwTimingGuidance,
                            style: spMono(p.muted, 12.5),
                          ),
                          if (fetchingAi)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Connecting to Anchor AI...',
                                style: spPixel(p.muted, 8),
                              ),
                            ),
                          const SizedBox(height: 10),
                          InkWell(
                            onTap: () =>
                                setDlgState(() => enableFullBw = !enableFullBw),
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: enableFullBw ? p.ink : p.bgAlt,
                                border: Border.all(color: p.ink, width: 1.6),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'WHEN IMPORTANT: FULL PHONE B&W NOW',
                                      style: spPixel(
                                          enableFullBw ? p.bg : p.ink, 9),
                                    ),
                                  ),
                                  Text(
                                    enableFullBw ? 'ON' : 'OFF',
                                    style: spPixel(
                                        enableFullBw ? p.bg : p.ink, 9.5),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text('APPS TO BLOCK (LOCK OPEN)',
                              style: spPixel(p.muted, 9)),
                          const SizedBox(height: 6),
                          for (final item in plan.recommendedBlockApps)
                            InkWell(
                              onTap: () => setDlgState(() {
                                if (!selectedBlock.remove(item.packageName)) {
                                  selectedBlock.add(item.packageName);
                                }
                              }),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 5),
                                child: Row(
                                  children: [
                                    Icon(
                                      selectedBlock.contains(item.packageName)
                                          ? Icons.check_box
                                          : Icons.check_box_outline_blank,
                                      size: 18,
                                      color: p.ink,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${item.label}${item.todayMinutes > 0 ? " (${item.todayMinutes}m)" : ""}',
                                            style: spMono(p.ink, 13,
                                                weight: FontWeight.w600),
                                          ),
                                          Text(item.reason,
                                              style: spMono(p.muted, 11)),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          const SizedBox(height: 10),
                          Text('BLACK APPS (AUTO B&W WHEN OPENED)',
                              style: spPixel(p.muted, 9)),
                          const SizedBox(height: 6),
                          for (final item in plan.recommendedBlackApps)
                            InkWell(
                              onTap: () => setDlgState(() {
                                if (!selectedBlack.remove(item.packageName)) {
                                  selectedBlack.add(item.packageName);
                                }
                              }),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 5),
                                child: Row(
                                  children: [
                                    Icon(
                                      selectedBlack.contains(item.packageName)
                                          ? Icons.check_box
                                          : Icons.check_box_outline_blank,
                                      size: 18,
                                      color: p.ink,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${item.label}${item.todayMinutes > 0 ? " (${item.todayMinutes}m)" : ""}',
                                            style: spMono(p.ink, 13,
                                                weight: FontWeight.w600),
                                          ),
                                          Text(item.reason,
                                              style: spMono(p.muted, 11)),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: () async {
                      final labels = <String, String>{
                        for (final e in plan.recommendedBlockApps)
                          e.packageName: e.label,
                        for (final e in plan.recommendedBlackApps)
                          e.packageName: e.label,
                      };
                      await ref
                          .read(smarterPhoneProvider.notifier)
                          .setNoColorMode(enableFullBw);
                      await LauncherService.instance
                          .setSystemGrayscale(enableFullBw);
                      await ref.read(focusGuardProvider.notifier).applyAiRules(
                            blockPackages: selectedBlock,
                            bwPackages: selectedBlack,
                            labels: labels,
                          );
                      if (dlgCtx.mounted) Navigator.pop(dlgCtx);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Applied AI Plan: ${selectedBlock.length} blocked · ${selectedBlack.length} Black Apps · B&W ${enableFullBw ? "ON" : "AUTO"}',
                            ),
                          ),
                        );
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      color: p.ink,
                      alignment: Alignment.center,
                      child:
                          Text('APPLY AI RECOMMENDATIONS', style: spPixel(p.bg, 10)),
                    ),
                  ),
                  const SizedBox(height: 8),
                  InkWell(
                    onTap: () {
                      Navigator.pop(dlgCtx);
                      context.go(Routes.aiCoach);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        border: Border.all(color: p.ink, width: 1.5),
                      ),
                      alignment: Alignment.center,
                      child: Text('CHAT WITH ANCHOR AI',
                          style: spPixel(p.ink, 9.5)),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  List<String> _pickDefaultEssentials(List<InstalledAppInfo> apps) {
    const preferredOrder = [
      'phone',
      'messages',
      'camera',
      'maps',
      'gmail',
      'calendar',
      'clock',
      'photos',
      'chrome',
      'music',
      'contacts',
      'files',
      'smarter:notes',
      'smarter:checklist',
      'smarter:converter',
      'smarter:insights',
      'youtube',
      'drive',
      'settings',
      'play store',
    ];
    final picked = <String>[];
    for (final key in preferredOrder) {
      for (final app in apps) {
        if (picked.length >= 20) break;
        final matches = app.packageName == key ||
            app.label.toLowerCase().contains(key);
        if (matches && !picked.contains(app.packageName)) {
          picked.add(app.packageName);
          break;
        }
      }
    }
    for (final app in apps) {
      if (picked.length >= 20) break;
      if (!picked.contains(app.packageName)) picked.add(app.packageName);
    }
    return picked;
  }

  Future<void> _handleAppTap(
    InstalledAppInfo app, {
    required bool isEssential,
  }) async {
    final sp = ref.read(smarterPhoneProvider);
    if (app.packageName == 'smarter:anchor') {
      context.go(Routes.morningBrief);
      return;
    }
    if (app.packageName == 'smarter:ai') {
      context.go(Routes.aiCoach);
      return;
    }
    if (app.packageName == 'smarter:whatsapp') {
      context.go(Routes.whatsappDigest);
      return;
    }

    // Evaluate Focus Guard (blocked apps like Instagram + weekday/timer game rules).
    final rawStats = ref.read(rawUsageStatsProvider).valueOrNull ?? const [];
    final guardState = ref.read(focusGuardProvider);
    int externalGameMins = 0;
    int todayAppMins = 0;
    for (final s in rawStats) {
      if (s.packageName == app.packageName) {
        todayAppMins = s.totalMinutes;
      }
      if (guardState.gamePackages.contains(s.packageName) ||
          getDefaultCategory(s.packageName) == 'Game' ||
          FocusGuardController.looksLikeGame(s.packageName)) {
        externalGameMins += s.totalMinutes;
      }
    }

    final decision = ref.read(focusGuardProvider.notifier).evaluateLaunch(
          app.packageName,
          label: app.label,
          externalGameMinutesToday: externalGameMins,
        );
    if (decision.blocked) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _AppBlockedScreen(
            palette: sp.effectivePalette(
              forceMonochrome: guardState.isFocusMonochromeActive,
            ),
            app: app,
            decision: decision,
          ),
        ),
      );
      return;
    }

    if (app.packageName.startsWith('smarter:')) {
      final tab = app.packageName.replaceFirst('smarter:', '');
      await openSmarterPhoneTool(context, palette: sp.palette, initialTab: tab);
      return;
    }

    if (!isEssential && sp.frictionEnabled) {
      final passed = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => _MindfulCodeScreen(
            palette: sp.palette,
            app: app,
            digits: sp.frictionDigits,
            todayMinutes: todayAppMins,
          ),
        ),
      );
      if (passed != true) return;
    }

    bool launched = false;
    if (app.packageName.startsWith('quick:')) {
      launched = await LauncherService.instance
          .openQuickApp(app.packageName.replaceFirst('quick:', ''));
    } else {
      launched = await LauncherService.instance.launchApp(app.packageName);
    }
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open ${app.label}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(
      focusGuardProvider.select((s) => s.liveBlockedEvent),
      (_, next) {
        if (next == null || next.isEmpty) return;
        ref.read(focusGuardProvider.notifier).clearLiveBlockedEvent();
        final parts = next.split('|');
        final pkg = parts.first;
        final reason = parts.length > 1 ? parts[1] : 'blocked';
        _presentBlockedPackage(pkg, reason);
      },
    );
    final sp = ref.watch(smarterPhoneProvider);
    final guard = ref.watch(focusGuardProvider);
    final p = sp.effectivePalette(forceMonochrome: guard.isFocusMonochromeActive);
    final weather = ref.watch(weatherProvider).valueOrNull;
    final screenMinutes = ref.watch(todayScreenTimeProvider).valueOrNull ?? 0;
    final gameMinutes = ref.watch(todayGameMinutesProvider).valueOrNull ?? 0;
    final bgmiMinutes = ref.watch(todayBgmiMinutesProvider).valueOrNull ?? 0;
    final remotePhone = ref.watch(cloudSyncProvider).remotePhoneStats;
    final effectiveScreen =
        (!kIsWeb && !Platform.isAndroid && screenMinutes == 0 && remotePhone != null)
            ? remotePhone.todayScreenTimeMinutes
            : screenMinutes;
    final effectiveGame =
        (!kIsWeb && !Platform.isAndroid && gameMinutes == 0 && remotePhone != null)
            ? remotePhone.todayGameMinutes
            : gameMinutes;
    final effectiveBgmi =
        (!kIsWeb && !Platform.isAndroid && bgmiMinutes == 0 && remotePhone != null)
            ? remotePhone.todayBgmiMinutes
            : bgmiMinutes;

    final visibleApps = _apps
        .where((a) => !sp.hiddenPackages.contains(a.packageName))
        .toList();
    final appMap = {for (final a in visibleApps) a.packageName: a};

    final essentialApps = sp.essentialPackages
        .map((pkg) => appMap[pkg])
        .whereType<InstalledAppInfo>()
        .take(sp.maxEssentials)
        .toList();

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        top: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildCustomRetroStatusBar(p),
              const SizedBox(height: 6),
              _buildDateBatteryHeader(p, weather),
              const SizedBox(height: 8),
              _buildStatsStrip(
                sp,
                p,
                effectiveScreen,
                effectiveGame,
                effectiveBgmi,
              ),
              const SizedBox(height: 8),
              _buildNotificationGuardBar(p),
              const SizedBox(height: 10),
              if (sp.activeWidgets.isNotEmpty) ...[
                _buildUnifiedWidgetBox(sp, p),
                const SizedBox(height: 12),
              ],
              Expanded(
                child: _loadingApps
                    ? Center(
                        child: Text('LOADING APPS...',
                            style: spPixel(p.muted, 11)),
                      )
                    : _buildBorderlessAppGrid(context, sp, p, essentialApps),
              ),
              const SizedBox(height: 8),
              _buildBottomFooter(context, sp, p, visibleApps),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCustomRetroStatusBar(SmarterPhonePalette p) {
    final feed = ref.watch(notificationFeedProvider);
    final mcp = ref.watch(mcpBridgeProvider);
    final guard = ref.watch(focusGuardProvider);
    final istStr = formatIndiaTime12h(_now, includeSuffix: true);
    final battStr = _sysStatus.batteryLevel >= 0
        ? '${_sysStatus.batteryLevel}%${_sysStatus.isCharging ? "+" : ""}'
        : '--%';
    final netLabel = _sysStatus.networkType;
    final ramLabel = _sysStatus.freeRamMb > 0
        ? '${(_sysStatus.freeRamMb / 1024).toStringAsFixed(1)}G'
        : 'OPT';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: p.bgAlt,
        border: Border.all(color: p.ink, width: 1.4),
      ),
      child: LayoutBuilder(
        builder: (_, box) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: box.maxWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(istStr, style: spPixel(p.ink, 9.0)),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1),
                      color: p.ink,
                      child: Text(netLabel, style: spPixel(p.bg, 8.0)),
                    ),
                    if (guard.focusSessionActive) ...[
                      const SizedBox(width: 5),
                      InkWell(
                        onTap: () => ref
                            .read(focusGuardProvider.notifier)
                            .setFocusSessionActive(false),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1),
                          color: p.ink,
                          child: Text(
                            guard.isFocusMonochromeActive
                                ? 'FOCUS:B&W'
                                : 'FOCUS',
                            style: spPixel(p.bg, 8.0),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 5),
                    InkWell(
                      onTap: () => _showAiAdvisorPopup(p),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          border: Border.all(color: p.ink, width: 1),
                        ),
                        child: Text('AI:B&W', style: spPixel(p.ink, 7.5)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: () => openSmarterPhoneTool(context,
                          palette: p, initialTab: 'optimize'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          'RAM:$ramLabel',
                          style: spPixel(p.ink, 8.5),
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () => openSmarterPhoneTool(context,
                          palette: p, initialTab: 'mcp'),
                      child: Container(
                        margin: const EdgeInsets.only(right: 5),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        color: mcp.serverRunning ? p.ink : p.rule,
                        child: Text('MCP', style: spPixel(p.bg, 8.0)),
                      ),
                    ),
                    InkWell(
                      onTap: () => openSmarterPhoneTool(context,
                          palette: p, initialTab: 'notifications'),
                      child: Padding(
                        padding: const EdgeInsets.only(right: 5),
                        child: Text(
                          'MSG:${feed.unreadCount}',
                          style: spPixel(
                              feed.unreadCount > 0 ? p.ink : p.muted, 8.5),
                        ),
                      ),
                    ),
                    Text(battStr, style: spPixel(p.ink, 8.5)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDateBatteryHeader(SmarterPhonePalette p, WeatherData? weather) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final dateLabel =
        '${weekdays[_now.weekday - 1]} ${months[_now.month - 1]} ${_now.day}';
    final tempC = weather?.temperature.round();
    final tempF = tempC != null ? ((tempC * 9 / 5) + 32).round() : null;
    final weatherStr = tempC != null ? '${tempF}°F / $tempC°C' : '--°F / --°C';

    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              color: p.ink,
              child: Text(
                dateLabel,
                style: spMono(p.bg, 15, weight: FontWeight.w500),
              ),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                children: [
                  PixelBatteryIcon(
                    level: _sysStatus.batteryLevel,
                    color: p.ink,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    weatherStr,
                    style: spMono(p.ink, 13.5, weight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        DottedRule(color: p.ink, thickness: 2),
      ],
    );
  }

  Widget _buildStatsStrip(
    SmarterPhoneState sp,
    SmarterPhonePalette p,
    int screenMinutes,
    int gameMinutes,
    int bgmiMinutes,
  ) {
    final guard = ref.watch(focusGuardProvider);
    final worldTime =
        _now.toUtc().add(Duration(minutes: sp.worldClockOffsetMinutes));
    final hour12 = worldTime.hour % 12 == 0 ? 12 : worldTime.hour % 12;
    final amPm = worldTime.hour < 12 ? 'a' : 'p';
    final worldClockStr =
        '$hour12:${worldTime.minute.toString().padLeft(2, '0')}$amPm';

    final hasUsage = guard.usagePermissionGranted || screenMinutes > 0;
    final screenStr = !hasUsage
        ? 'GRANT'
        : (screenMinutes >= 60
            ? '${screenMinutes ~/ 60}h ${screenMinutes % 60}m'
            : '${screenMinutes}m');

    final combinedGameMins = gameMinutes + guard.gameMinutesUsedLocal;
    final snakeDecision = ref.read(focusGuardProvider.notifier).evaluateLaunch(
          'smarter:snake',
          label: 'Snake',
          externalGameMinutesToday: gameMinutes,
        );
    final String gameLabel;
    final String gameVal;
    if (guard.gameWeekendsOnly &&
        snakeDecision.reasonCode == 'weekend_only') {
      gameLabel = bgmiMinutes > 0 ? 'BGMI · WKND' : 'GAME TIMER';
      gameVal = 'WKND (${combinedGameMins}m)';
    } else if (guard.gameDailyLimitMinutes > 0) {
      final rem =
          snakeDecision.remainingGameMinutes ?? guard.gameDailyLimitMinutes;
      gameLabel = bgmiMinutes > 0 ? 'BGMI TODAY' : 'GAME TIME';
      gameVal = rem <= 0
          ? 'LIMIT (${combinedGameMins}m)'
          : '${combinedGameMins}m/${guard.gameDailyLimitMinutes}m';
    } else {
      gameLabel = bgmiMinutes > 0 ? 'BGMI TODAY' : 'GAME TIME';
      gameVal = '${bgmiMinutes > 0 ? bgmiMinutes : combinedGameMins}m';
    }

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: p.ink, width: 1.8),
      ),
      child: IntrinsicHeight(
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () => openSmarterPhoneTool(context,
                    palette: p, initialTab: 'notifications'),
                child: _StatColumn(
                  p: p,
                  label: sp.worldClockCity.toUpperCase(),
                  value: worldClockStr,
                  dots: false,
                ),
              ),
            ),
            DottedRule(color: p.ink, axis: Axis.vertical, thickness: 1.5),
            Expanded(
              child: InkWell(
                onTap: () async {
                  if (!guard.usagePermissionGranted) {
                    await UsageStatsService().requestPermission();
                    if (mounted) {
                      ref.invalidate(todayScreenTimeProvider);
                      ref.invalidate(todayGameMinutesProvider);
                      ref.invalidate(todayBgmiMinutesProvider);
                      await ref
                          .read(focusGuardProvider.notifier)
                          .refreshNativeStatus();
                    }
                    return;
                  }
                  if (mounted) {
                    await openSmarterPhoneTool(context,
                        palette: p, initialTab: 'insights');
                  }
                },
                child: _StatColumn(
                  p: p,
                  label: 'SCREEN TIME',
                  value: screenStr,
                  dots: true,
                ),
              ),
            ),
            DottedRule(color: p.ink, axis: Axis.vertical, thickness: 1.5),
            Expanded(
              child: InkWell(
                onTap: () => openSmarterPhoneTool(context,
                    palette: p, initialTab: 'insights'),
                child: _StatColumn(
                  p: p,
                  label: gameLabel,
                  value: gameVal,
                  dots: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openNotificationItem(CapturedNotificationItem item) async {
    await ref.read(notificationFeedProvider.notifier).markAllRead();
    final matched = _apps.where((a) => a.packageName == item.packageName).toList();
    final targetApp = matched.isNotEmpty
        ? matched.first
        : InstalledAppInfo(
            packageName: item.packageName,
            label: item.appLabel,
          );
    await _handleAppTap(targetApp, isEssential: true);
  }

  Widget _buildNotificationGuardBar(SmarterPhonePalette p) {
    final feed = ref.watch(notificationFeedProvider);
    final guard = ref.watch(focusGuardProvider);
    final latest = feed.items.isNotEmpty ? feed.items.first : null;

    final String notifText;
    if (!feed.permissionGranted) {
      notifText = 'NOTIFS · Tap to grant WhatsApp & alert access';
    } else if (latest != null) {
      final ist = formatIndiaTime12h(latest.timestamp, includeSuffix: false);
      final badge = feed.unreadCount > 0 ? '${feed.unreadCount} NEW · ' : '';
      notifText = '$badge${latest.appLabel}: ${latest.title} ($ist) ▸';
    } else {
      notifText = 'ALERTS · IST synced · No unread alerts';
    }

    final blockedCount = guard.blockedPackages.length;

    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () {
              if (latest != null && feed.permissionGranted) {
                _openNotificationItem(latest);
              } else {
                openSmarterPhoneTool(context,
                    palette: p, initialTab: 'notifications');
              }
            },
            onLongPress: () => openSmarterPhoneTool(context,
                palette: p, initialTab: 'notifications'),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: feed.unreadCount > 0 ? p.ink : p.bgAlt,
                border: Border.all(color: p.ink, width: 1.4),
              ),
              child: Text(
                notifText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: spMono(
                  feed.unreadCount > 0 ? p.bg : p.ink,
                  11.5,
                  weight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        InkWell(
          onTap: () =>
              openSmarterPhoneTool(context, palette: p, initialTab: 'optimize'),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: p.bg,
              border: Border.all(color: p.ink, width: 1.4),
            ),
            child: Text('OPT', style: spPixel(p.ink, 9.0)),
          ),
        ),
        const SizedBox(width: 5),
        InkWell(
          onTap: () => context.go(Routes.aiCoach),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: blockedCount > 0 ? p.ink : p.bg,
              border: Border.all(color: p.ink, width: 1.4),
            ),
            child: Text(
              blockedCount > 0 ? 'AI:$blockedCount' : 'AI',
              style: spPixel(blockedCount > 0 ? p.bg : p.ink, 9.0),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildUnifiedWidgetBox(SmarterPhoneState sp, SmarterPhonePalette p) {
    final topTasks = ref.watch(topTasksProvider).valueOrNull;
    final activeTasks = ref.watch(activeTasksProvider).valueOrNull ?? const [];
    final tasks = (topTasks != null && topTasks.isNotEmpty) ? topTasks : activeTasks;
    final ctrl = ref.read(smarterPhoneProvider.notifier);
    final widgets = sp.activeWidgets.take(2).toList();

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: p.ink, width: 1.8),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < widgets.length; i++) ...[
            if (i > 0) ...[
              const SizedBox(height: 8),
              DottedRule(color: p.ink, thickness: 1.5),
              const SizedBox(height: 8),
            ],
            if (widgets[i] == 'calendar') ...[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      InkWell(
                        onTap: () => context.go(Routes.taskCenter),
                        child: Text(
                          'TODAY (${tasks.length})',
                          style: spPixel(p.muted, 10),
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: () => _showQuickAddTaskDialog(p),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text('+ ADD', style: spPixel(p.ink, 9.5)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => context.go(Routes.taskCenter),
                        child: Text('ALL ▸', style: spPixel(p.muted, 9.5)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (tasks.isEmpty)
                    InkWell(
                      onTap: () => _showQuickAddTaskDialog(p),
                      child: Text('No active tasks — tap + ADD',
                          style: spMono(p.muted, 13)),
                    )
                  else
                    ...tasks.take(3).map((t) {
                      final time = t.dueDate != null
                          ? formatIndiaTime12h(t.dueDate!, includeSuffix: false)
                          : 'Today';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Row(
                          children: [
                            InkWell(
                              onTap: () async {
                                await ref.read(taskDaoProvider).completeTask(t.id);
                                ref.invalidate(activeTasksProvider);
                                ref.invalidate(tasksDueTodayProvider);
                                ref.invalidate(overdueTasksProvider);
                                ref.invalidate(topTasksProvider);
                                ref.invalidate(completedTasksProvider);
                                ref.read(syncServiceProvider).syncTasks();
                              },
                              child: Container(
                                width: 15,
                                height: 15,
                                margin: const EdgeInsets.only(right: 10),
                                decoration: BoxDecoration(
                                  border: Border.all(color: p.ink, width: 1.5),
                                ),
                              ),
                            ),
                            Expanded(
                              child: InkWell(
                                onTap: () => context.go(Routes.taskCenter),
                                child: Text(
                                  t.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: spMono(p.ink, 13.5),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(time, style: spMono(p.muted, 11.5)),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ] else if (widgets[i] == 'habits' || widgets[i] == 'checklist') ...[
              Row(
                children: [
                  Text(
                    widgets[i] == 'habits' ? 'HABITS' : 'CHECKLIST',
                    style: spPixel(p.muted, 10),
                  ),
                  const Spacer(),
                  Text(
                    '${sp.checklist.where((c) => c.done).length} of ${sp.checklist.length}',
                    style: spMono(p.muted, 12),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (sp.checklist.isEmpty)
                InkWell(
                  onTap: () => openSmarterPhoneTool(context,
                      palette: p, initialTab: 'checklist'),
                  child: Text('Tap to add habit or item',
                      style: spMono(p.muted, 12.5)),
                )
              else
                ...sp.checklist.take(3).map((item) => InkWell(
                      onTap: () => ctrl.toggleChecklistItem(item.id),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Row(
                          children: [
                            Container(
                              width: 15,
                              height: 15,
                              decoration: BoxDecoration(
                                border: Border.all(color: p.ink, width: 1.5),
                              ),
                              alignment: Alignment.center,
                              child: item.done
                                  ? Icon(Icons.check, color: p.ink, size: 12)
                                  : null,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: spMono(
                                  item.done ? p.muted : p.ink,
                                  13,
                                  decoration: item.done
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )),
            ] else if (widgets[i] == 'notes') ...[
              InkWell(
                onTap: () => openSmarterPhoneTool(context,
                    palette: p, initialTab: 'notes'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('NOTES', style: spPixel(p.muted, 10)),
                    const SizedBox(height: 5),
                    Text(
                      sp.notes.isEmpty
                          ? 'Tap to write note'
                          : sp.notes.first.firstLine,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: spMono(p.ink, 13),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildBorderlessAppGrid(
    BuildContext context,
    SmarterPhoneState sp,
    SmarterPhonePalette p,
    List<InstalledAppInfo> essentials,
  ) {
    if (essentials.isEmpty) {
      return Center(
        child: Text(
          'Open APPS to pin essentials.',
          style: spMono(p.muted, 12.5),
        ),
      );
    }

    return GridView.builder(
      itemCount: essentials.length,
      physics: const BouncingScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.0,
      ),
      itemBuilder: (_, idx) {
        final app = essentials[idx];
        final iconKey = PixelArtIcon.inferKey(app.packageName, app.label);
        return InkWell(
          onTap: () => _handleAppTap(app, isEssential: true),
          onLongPress: () => _showAppOptionsSheet(context, sp, p, app),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (p.colorIcons && !app.packageName.startsWith('smarter:'))
                _NativeColorIcon(
                  packageName: app.packageName,
                  fallbackKey: iconKey,
                  color: p.ink,
                )
              else
                PixelArtIcon(
                  iconKey: iconKey,
                  color: p.ink,
                  size: 32,
                ),
              const SizedBox(height: 5),
              Text(
                app.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: spMono(p.ink, 11),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showQuickAddTaskDialog(SmarterPhonePalette p) async {
    final textCtrl = TextEditingController();
    final added = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: p.bg,
        shape: Border.all(color: p.ink, width: 2),
        title: Text('ADD ANCHOR TASK', style: spPixel(p.ink, 11)),
        content: TextField(
          controller: textCtrl,
          autofocus: true,
          style: spMono(p.ink, 14),
          cursorColor: p.ink,
          decoration: InputDecoration(
            hintText: 'Task synced to Anchor...',
            hintStyle: spMono(p.muted, 13),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: p.ink, width: 1.5),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: p.ink, width: 2),
            ),
          ),
          onSubmitted: (v) => Navigator.pop(dlgCtx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: Text('CANCEL', style: spPixel(p.muted, 10)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, textCtrl.text.trim()),
            child: Text('SAVE TASK', style: spPixel(p.ink, 10)),
          ),
        ],
      ),
    );
    textCtrl.dispose();
    if (added == null || added.isEmpty) return;
    final now = DateTime.now();
    await ref.read(taskDaoProvider).upsertTask(TasksCompanion(
          id: Value(_spUuid.v4()),
          title: Value(added),
          dueDate: Value(now),
          label: const Value('SmarterPhone'),
          source: const Value('local'),
          isCompleted: const Value(false),
          priority: const Value(2),
          createdAt: Value(now),
        ));
    ref.invalidate(activeTasksProvider);
    ref.invalidate(tasksDueTodayProvider);
    ref.invalidate(topTasksProvider);
    ref.read(syncServiceProvider).syncTasks();
  }

  Widget _buildBottomFooter(
    BuildContext context,
    SmarterPhoneState sp,
    SmarterPhonePalette p,
    List<InstalledAppInfo> visibleApps,
  ) {
    return Column(
      children: [
        Container(height: 2, color: p.ink),
        const SizedBox(height: 10),
        Row(
          children: [
            InkWell(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _SmarterPhoneSettingsPage(
                    isDefaultLauncher: _sysStatus.isDefaultLauncher,
                    allApps: _apps,
                    onOpenLockWalls: () => _openPixelWallpaperPicker(context, p),
                    onOpenDrawer: () => _openAllAppsPage(context, visibleApps),
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('SETTINGS', style: spPixel(p.ink, 11.5)),
                  const SizedBox(height: 4),
                  Container(width: 78, height: 5, color: p.ink),
                ],
              ),
            ),
            const Spacer(),
            InkWell(
              onTap: () => _openAllAppsPage(context, visibleApps),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('APPS', style: spPixel(p.ink, 11.5)),
                  const SizedBox(height: 4),
                  Container(width: 58, height: 5, color: p.ink),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _openAllAppsPage(
    BuildContext context,
    List<InstalledAppInfo> visibleApps,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _AllAppsPage(
          allApps: _apps,
          onLaunch: (app, isEssential) =>
              _handleAppTap(app, isEssential: isEssential),
        ),
      ),
    );
  }

  void _showAppOptionsSheet(
    BuildContext context,
    SmarterPhoneState sp,
    SmarterPhonePalette p,
    InstalledAppInfo app,
  ) {
    final isEssential = sp.essentialPackages.contains(app.packageName);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.bg,
      builder: (ctx) => SafeArea(
        child: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: p.ink, width: 2)),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(app.label, style: spMono(p.ink, 15, weight: FontWeight.w700)),
              const SizedBox(height: 10),
              _SheetOption(
                p: p,
                label: isEssential ? 'REMOVE FROM HOME' : 'PIN TO HOME',
                onTap: () {
                  ref
                      .read(smarterPhoneProvider.notifier)
                      .toggleEssential(app.packageName);
                  Navigator.pop(ctx);
                },
              ),
              const SizedBox(height: 6),
              _SheetOption(
                p: p,
                label: ref
                        .read(focusGuardProvider)
                        .blockedPackages
                        .contains(app.packageName)
                    ? 'UNBLOCK APP'
                    : 'BLOCK APP (FOCUS GUARD)',
                onTap: () {
                  ref
                      .read(focusGuardProvider.notifier)
                      .toggleBlockPackage(app.packageName, label: app.label);
                  Navigator.pop(ctx);
                },
              ),
              const SizedBox(height: 6),
              _SheetOption(
                p: p,
                label: ref
                        .read(focusGuardProvider)
                        .bwPackages
                        .contains(app.packageName)
                    ? 'REMOVE BLACK APP (AUTO B&W)'
                    : 'MAKE BLACK APP (AUTO B&W ON OPEN)',
                onTap: () {
                  ref
                      .read(focusGuardProvider.notifier)
                      .toggleBwPackage(app.packageName, label: app.label);
                  Navigator.pop(ctx);
                },
              ),
              const SizedBox(height: 6),
              _SheetOption(
                p: p,
                label: 'HIDE APP',
                onTap: () {
                  ref
                      .read(smarterPhoneProvider.notifier)
                      .toggleHiddenApp(app.packageName);
                  Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openPixelWallpaperPicker(
    BuildContext context,
    SmarterPhonePalette p,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _RetroPixelWallpaperPage(palette: p),
      ),
    );
  }
}

class _StatColumn extends StatelessWidget {
  final SmarterPhonePalette p;
  final String label;
  final String value;
  final bool dots;

  const _StatColumn({
    required this.p,
    required this.label,
    required this.value,
    required this.dots,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: spPixel(p.muted, 8.5),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: spMono(p.ink, 14, weight: FontWeight.w500),
          ),
          const SizedBox(height: 3),
          if (dots)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(width: 4, height: 4, color: p.ink),
                const SizedBox(width: 4),
                Container(width: 4, height: 4, color: p.muted),
              ],
            )
          else
            const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class _NativeColorIcon extends StatefulWidget {
  final String packageName;
  final String fallbackKey;
  final Color color;

  const _NativeColorIcon({
    required this.packageName,
    required this.fallbackKey,
    required this.color,
  });

  @override
  State<_NativeColorIcon> createState() => _NativeColorIconState();
}

class _NativeColorIconState extends State<_NativeColorIcon> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final bytes = await LauncherService.instance.getAppIcon(widget.packageName);
    if (mounted) setState(() => _bytes = bytes);
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes == null) {
      return PixelArtIcon(
          iconKey: widget.fallbackKey, color: widget.color, size: 32);
    }
    return Image.memory(_bytes!, width: 32, height: 32);
  }
}

class _MindfulCodeScreen extends StatefulWidget {
  final SmarterPhonePalette palette;
  final InstalledAppInfo app;
  final int digits;
  final int todayMinutes;

  const _MindfulCodeScreen({
    required this.palette,
    required this.app,
    required this.digits,
    required this.todayMinutes,
  });

  @override
  State<_MindfulCodeScreen> createState() => _MindfulCodeScreenState();
}

class _MindfulCodeScreenState extends State<_MindfulCodeScreen> {
  late final String _targetCode = List.generate(
    widget.digits,
    (_) => math.Random().nextInt(10).toString(),
  ).join();
  String _entered = '';

  void _tapDigit(String d) {
    if (_entered.length >= _targetCode.length) return;
    setState(() => _entered += d);
    if (_entered == _targetCode) {
      Navigator.pop(context, true);
    } else if (_entered.length == _targetCode.length) {
      Future.delayed(const Duration(milliseconds: 220), () {
        if (mounted) setState(() => _entered = '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final iconKey =
        PixelArtIcon.inferKey(widget.app.packageName, widget.app.label);
    const keypad = [
      [('1', ''), ('2', 'ABC'), ('3', 'DEF')],
      [('4', 'GHI'), ('5', 'JKL'), ('6', 'MNO')],
      [('7', 'PQRS'), ('8', 'TUV'), ('9', 'WXYZ')],
      [('CLR', ''), ('0', ''), ('⌫', '')],
    ];

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
          child: Column(
            children: [
              PixelArtIcon(iconKey: iconKey, color: p.ink, size: 38),
              const SizedBox(height: 6),
              Text(widget.app.label, style: spMono(p.ink, 18)),
              Text('${widget.todayMinutes}m today', style: spMono(p.muted, 13)),
              const Spacer(),
              Text('TYPE THIS CODE', style: spPixel(p.ink, 10.5)),
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                color: p.ink,
                child: Text(
                  _targetCode.split('').join('  '),
                  style: spPixel(p.bg, 22),
                ),
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(_targetCode.length, (i) {
                  final ch = i < _entered.length ? _entered[i] : '';
                  return Container(
                    width: 44,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    padding: const EdgeInsets.only(bottom: 4),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: p.ink, width: 2.2),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      ch.isEmpty ? ' ' : ch,
                      style: spPixel(p.ink, 20),
                    ),
                  );
                }),
              ),
              const Spacer(),
              for (final row in keypad)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: row.map((cell) {
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: InkWell(
                            onTap: () {
                              if (cell.$1 == 'CLR') {
                                setState(() => _entered = '');
                              } else if (cell.$1 == '⌫') {
                                if (_entered.isNotEmpty) {
                                  setState(() => _entered = _entered.substring(
                                      0, _entered.length - 1));
                                }
                              } else {
                                _tapDigit(cell.$1);
                              }
                            },
                            child: Container(
                              height: 54,
                              decoration: BoxDecoration(
                                border: Border.all(color: p.ink, width: 1.8),
                              ),
                              alignment: Alignment.center,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    cell.$1,
                                    style: spPixel(
                                        p.ink, cell.$1 == 'CLR' ? 12 : 17),
                                  ),
                                  if (cell.$2.isNotEmpty)
                                    Text(cell.$2, style: spPixel(p.muted, 8)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              const SizedBox(height: 6),
              Container(height: 2, color: p.ink),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: InkWell(
                  onTap: () => Navigator.pop(context, false),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('NOT NOW', style: spPixel(p.ink, 11)),
                      const SizedBox(height: 4),
                      Container(width: 72, height: 5, color: p.ink),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AllAppsPage extends ConsumerStatefulWidget {
  final List<InstalledAppInfo> allApps;
  final Future<void> Function(InstalledAppInfo app, bool isEssential) onLaunch;

  const _AllAppsPage({
    required this.allApps,
    required this.onLaunch,
  });

  @override
  ConsumerState<_AllAppsPage> createState() => _AllAppsPageState();
}

class _AllAppsPageState extends ConsumerState<_AllAppsPage> {
  final _searchCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  bool _showHidden = false;
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sp = ref.watch(smarterPhoneProvider);
    final ctrl = ref.read(smarterPhoneProvider.notifier);
    final p = sp.palette;

    final filtered = widget.allApps.where((a) {
      final hidden = sp.hiddenPackages.contains(a.packageName);
      if (!_showHidden && hidden) return false;
      if (_query.isNotEmpty &&
          !a.label.toLowerCase().contains(_query.toLowerCase())) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));

    final letters = <String>{for (final a in filtered) a.firstLetter}.toList()
      ..sort();

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              child: Column(
                children: [
                  Row(
                    children: [
                      InkWell(
                        onTap: () => Navigator.pop(context),
                        child: Text('<  Apps (${filtered.length})',
                            style: spMono(p.ink, 19, weight: FontWeight.w500)),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: () => setState(() => _showHidden = !_showHidden),
                        child: Text(
                          _showHidden ? 'HIDE MUTED' : 'SHOW HIDDEN',
                          style: spPixel(p.muted, 9.5),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _searchCtrl,
                    style: spMono(p.ink, 14),
                    decoration: InputDecoration(
                      hintText: 'Search apps...',
                      hintStyle: spMono(p.muted, 13),
                      isDense: true,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.zero,
                        borderSide: BorderSide(color: p.ink, width: 1.8),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.zero,
                        borderSide: BorderSide(color: p.ink, width: 2.2),
                      ),
                    ),
                    onChanged: (v) => setState(() => _query = v.trim()),
                  ),
                ],
              ),
            ),
            Container(height: 2, color: p.ink),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: ListView.separated(
                      controller: _scrollCtrl,
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) =>
                          DottedRule(color: p.rule, thickness: 1),
                      itemBuilder: (_, idx) {
                        final app = filtered[idx];
                        final isEssential =
                            sp.essentialPackages.contains(app.packageName);
                        final isHidden =
                            sp.hiddenPackages.contains(app.packageName);
                        return InkWell(
                          onTap: () async {
                            Navigator.pop(context);
                            await widget.onLaunch(app, isEssential);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 11),
                            child: Row(
                              children: [
                                PixelArtIcon(
                                  iconKey: PixelArtIcon.inferKey(
                                      app.packageName, app.label),
                                  color: isHidden ? p.muted : p.ink,
                                  size: 20,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    app.label,
                                    style: spMono(
                                        isHidden ? p.muted : p.ink, 14),
                                  ),
                                ),
                                InkWell(
                                  onTap: () =>
                                      ctrl.toggleEssential(app.packageName),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: isEssential ? p.ink : p.bg,
                                      border: Border.all(color: p.ink),
                                    ),
                                    child: Text(
                                      isEssential ? 'PINNED' : '+ PIN',
                                      style: spPixel(
                                          isEssential ? p.bg : p.ink, 9),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                InkWell(
                                  onTap: () =>
                                      ctrl.toggleHiddenApp(app.packageName),
                                  child: Text(
                                    isHidden ? 'UNHIDE' : 'HIDE',
                                    style: spPixel(p.muted, 9),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (letters.isNotEmpty)
                    Container(
                      width: 26,
                      decoration: BoxDecoration(
                        border: Border(left: BorderSide(color: p.ink, width: 1.5)),
                      ),
                      child: ListView(
                        children: letters.map((letter) {
                          return InkWell(
                            onTap: () {
                              final targetIdx = filtered
                                  .indexWhere((a) => a.firstLetter == letter);
                              if (targetIdx >= 0) {
                                _scrollCtrl.animateTo(
                                  targetIdx * 46.0,
                                  duration: const Duration(milliseconds: 160),
                                  curve: Curves.easeOut,
                                );
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Text(
                                letter,
                                textAlign: TextAlign.center,
                                style: spPixel(p.ink, 9.5),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmarterPhoneSettingsPage extends ConsumerWidget {
  final bool isDefaultLauncher;
  final List<InstalledAppInfo> allApps;
  final VoidCallback onOpenLockWalls;
  final VoidCallback onOpenDrawer;

  const _SmarterPhoneSettingsPage({
    required this.isDefaultLauncher,
    required this.allApps,
    required this.onOpenLockWalls,
    required this.onOpenDrawer,
  });

  static const _worldCities = [
    ('India (IST)', 330),
    ('Ludhiana', 330),
    ('New York', -300),
    ('London', 0),
    ('Dubai', 240),
    ('Singapore', 480),
    ('Tokyo', 540),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sp = ref.watch(smarterPhoneProvider);
    final ctrl = ref.read(smarterPhoneProvider.notifier);
    final guard = ref.watch(focusGuardProvider);
    final guardCtrl = ref.read(focusGuardProvider.notifier);
    final cloudSync = ref.watch(cloudSyncProvider);
    final upd = ref.watch(appUpdateProvider);
    final p = sp.effectivePalette(forceMonochrome: guard.isFocusMonochromeActive);
    final instaBlocked = guard.blockedPackages.contains('com.instagram.android');
    const gameTimerSteps = [0, 15, 30, 45, 60];

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
          children: [
            InkWell(
              onTap: () => Navigator.pop(context),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Text('<  SmarterPhone settings',
                    style: spMono(p.ink, 19, weight: FontWeight.w500)),
              ),
            ),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: p.ink, width: 1.8),
              ),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('SCREEN', style: spPixel(p.muted, 10)),
                  const SizedBox(height: 10),
                  InkWell(
                    onTap: () => _pickThemeSheet(context, ref, p),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Text('Theme', style: spMono(p.ink, 15)),
                          const Spacer(),
                          Text(
                            '${kSmarterPhonePalettes.firstWhere((e) => e.id == sp.colorwayId, orElse: () => kSmarterPhonePalettes.first).name} ▸',
                            style: spMono(p.muted, 14),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text('Colors', style: spMono(p.ink, 15)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      ('light', 'LIGHT'),
                      ('dark', 'DARK'),
                      ('follow_sun', 'FOLLOW SUN'),
                    ].map((opt) {
                      final active = opt.$1 == 'follow_sun'
                          ? sp.followSun
                          : (!sp.followSun && sp.polarity == opt.$1);
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InkWell(
                            onTap: () => ctrl.setPolarity(opt.$1),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              decoration: BoxDecoration(
                                color: active ? p.ink : p.bg,
                                border: Border.all(color: p.ink, width: 1.6),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                opt.$2,
                                style: spPixel(active ? p.bg : p.ink, 9.5),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  _StepBlocksControl(
                    p: p,
                    label: 'Tint',
                    value: sp.tintLevel,
                    onChanged: ctrl.setTint,
                  ),
                  const SizedBox(height: 12),
                  _StepBlocksControl(
                    p: p,
                    label: 'Contrast',
                    value: sp.contrastLevel,
                    onChanged: ctrl.setContrast,
                  ),
                  const SizedBox(height: 14),
                  InkWell(
                    onTap: () {
                      final next = !sp.hideNotificationBar;
                      ctrl.setHideNotificationBar(next);
                      SystemChrome.setEnabledSystemUIMode(
                        next ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
                      );
                    },
                    child: Row(
                      children: [
                        Expanded(
                          child: Text('Hide the notification bar',
                              style: spMono(p.ink, 14)),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          color: sp.hideNotificationBar ? p.ink : p.rule,
                          child: Text(
                            sp.hideNotificationBar ? 'ON' : 'OFF',
                            style: spPixel(p.bg, 10),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: () => ctrl.setNoColorMode(!sp.noColorMode),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Black & White (No colour)',
                                  style: spMono(p.ink, 14)),
                              Text(
                                'Removes all colour across app & wallpapers',
                                style: spMono(p.muted, 11.5),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          color: sp.noColorMode ? p.ink : p.rule,
                          child: Text(
                            sp.noColorMode ? 'ON' : 'OFF',
                            style: spPixel(p.bg, 10),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: p.ink, width: 1.8),
              ),
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  _SettingsNavRow(
                    p: p,
                    title: 'Apps',
                    trailing: '${sp.essentialPackages.length} on Home ▸',
                    onTap: () {
                      Navigator.pop(context);
                      onOpenDrawer();
                    },
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Widgets',
                    trailing: sp.activeWidgets.isEmpty
                        ? 'None (32 apps) ▸'
                        : '${sp.activeWidgets.join(", ")} ▸',
                    onTap: () => _pickWidgetsSheet(context, ref, p),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Focus',
                    trailing: sp.frictionEnabled
                        ? 'Code on (${sp.frictionDigits}) ▸'
                        : 'Code off ▸',
                    onTap: () => ctrl.setFriction(
                      enabled: sp.frictionEnabled && sp.frictionDigits == 8
                          ? false
                          : true,
                      digits: !sp.frictionEnabled
                          ? 4
                          : (sp.frictionDigits == 4
                              ? 6
                              : (sp.frictionDigits == 6 ? 8 : 4)),
                    ),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Time zones',
                    trailing: '${sp.worldClockCity} ▸',
                    onTap: () {
                      final idx = _worldCities
                          .indexWhere((c) => c.$1 == sp.worldClockCity);
                      final next = _worldCities[(idx + 1) % _worldCities.length];
                      ctrl.setWorldClock(next.$1, next.$2);
                    },
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Open directly in Retro Mode',
                    trailing: sp.retroModeEnabled ? 'ON' : 'OFF',
                    onTap: () => ctrl.setRetroMode(!sp.retroModeEnabled),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Lock screen wallpapers',
                    trailing: 'Pixel art ▸',
                    onTap: onOpenLockWalls,
                  ),
                  if (!kIsWeb && Platform.isAndroid)
                    _SettingsNavRow(
                      p: p,
                      title: 'Your phone',
                      trailing: isDefaultLauncher
                          ? 'Anchor active ▸'
                          : 'Change home app ▸',
                      onTap: () =>
                          LauncherService.instance.openHomeLauncherSettings(),
                    ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Anchor dashboard',
                    trailing: 'Open workspace ▸',
                    onTap: () {
                      Navigator.pop(context);
                      context.go(Routes.morningBrief);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: p.ink, width: 1.8),
              ),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('FOCUS GUARD & GAME RULES (AI)',
                      style: spPixel(p.muted, 9.5)),
                  const SizedBox(height: 8),
                  _SettingsNavRow(
                    p: p,
                    title: 'Focus mode (Black & White)',
                    trailing: guard.focusSessionActive ? 'ACTIVE ▸' : 'OFF ▸',
                    onTap: () => guardCtrl
                        .setFocusSessionActive(!guard.focusSessionActive),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Auto B&W during Focus',
                    trailing: guard.focusBlackAndWhite ? 'ON ▸' : 'OFF ▸',
                    onTap: () => guardCtrl
                        .setFocusBlackAndWhite(!guard.focusBlackAndWhite),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Block Instagram',
                    trailing: instaBlocked ? 'BLOCKED ▸' : 'OFF ▸',
                    onTap: () => guardCtrl.toggleBlockPackage(
                      'com.instagram.android',
                      label: 'Instagram',
                    ),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Games weekends only',
                    trailing: guard.gameWeekendsOnly ? 'SAT–SUN ONLY ▸' : 'ALL DAYS ▸',
                    onTap: () =>
                        guardCtrl.setGameWeekendsOnly(!guard.gameWeekendsOnly),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Daily game timer',
                    trailing: guard.gameDailyLimitMinutes == 0
                        ? 'UNLIMITED ▸'
                        : '${guard.gameDailyLimitMinutes}m/day ▸',
                    onTap: () {
                      final idx =
                          gameTimerSteps.indexOf(guard.gameDailyLimitMinutes);
                      final next =
                          gameTimerSteps[(idx + 1) % gameTimerSteps.length];
                      guardCtrl.setGameDailyLimitMinutes(next);
                    },
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Blocked apps',
                    trailing: '${guard.blockedPackages.length} locked ▸',
                    onTap: () => _pickBlockedAppsSheet(context, ref, p),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Black apps (Auto B&W on open)',
                    trailing: '${guard.bwPackages.length} apps ▸',
                    onTap: () => _pickBlackAppsSheet(context, ref, p),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'AI Focus & B&W advisor popup',
                    trailing: 'Ask AI ▸',
                    onTap: () {
                      Navigator.pop(context);
                      context.go(Routes.aiCoach);
                    },
                  ),
                  if (!kIsWeb && Platform.isAndroid)
                    _SettingsNavRow(
                      p: p,
                      title: 'In-app updates',
                      trailing: upd.hasNewerVersion
                          ? 'UPDATE v${upd.availableVersionName} ▸'
                          : 'v${upd.versionName} (${upd.versionCode}) ▸',
                      onTap: () => _showInAppUpdateSheet(context, ref, p),
                    ),
                  if (!kIsWeb && Platform.isAndroid)
                    _SettingsNavRow(
                      p: p,
                      title: 'Lock Settings (launcher change)',
                      trailing: guard.lockLauncherSettings ? 'LOCKED ▸' : 'OFF ▸',
                      onTap: () => guardCtrl
                          .setLockLauncherSettings(!guard.lockLauncherSettings),
                    ),
                  if (!kIsWeb && Platform.isAndroid)
                    _SettingsNavRow(
                      p: p,
                      title: 'System blocker guard',
                      trailing: !guard.usagePermissionGranted
                          ? 'GRANT USAGE ▸'
                          : (!guard.overlayPermissionGranted
                              ? 'GRANT OVERLAY ▸'
                              : (!guard.accessibilityEnabled
                                  ? 'ENABLE INSTANT ▸'
                                  : 'INSTANT GUARD ▸')),
                      onTap: () async {
                        if (!guard.usagePermissionGranted) {
                          await UsageStatsService().requestPermission();
                        } else if (!guard.overlayPermissionGranted) {
                          await guardCtrl.requestOverlayPermission();
                        } else if (!guard.accessibilityEnabled) {
                          await guardCtrl.openAccessibilitySettings();
                        }
                        await guardCtrl.refreshNativeStatus();
                      },
                    ),
                  if (!kIsWeb && Platform.isAndroid && !guard.accessibilityEnabled)
                    _SettingsNavRow(
                      p: p,
                      title: 'Instant guard (Accessibility)',
                      trailing: 'ENABLE ▸',
                      onTap: () async {
                        await guardCtrl.openAccessibilitySettings();
                        await guardCtrl.refreshNativeStatus();
                      },
                    ),
                  if (!kIsWeb && Platform.isMacOS) ...[
                    _SettingsNavRow(
                      p: p,
                      title: 'Mac System Guard (Apps + B&W)',
                      trailing: guard.usagePermissionGranted
                          ? 'ACTIVE ▸'
                          : 'REFRESH ▸',
                      onTap: () => guardCtrl.refreshNativeStatus(),
                    ),
                    _SettingsNavRow(
                      p: p,
                      title: 'Browser extension (Chrome / Arc)',
                      trailing: 'INSTALL ▸',
                      onTap: () => _showBrowserExtensionSheet(context, ref, p),
                    ),
                  ],
                  _SettingsNavRow(
                    p: p,
                    title: 'Gemini & MCP Server',
                    trailing: '127.0.0.1:8765 ▸',
                    onTap: () => openSmarterPhoneTool(context,
                        palette: p, initialTab: 'mcp'),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Phone Optimizer (BGMI)',
                    trailing: 'RAM · Temp · Boost ▸',
                    onTap: () => openSmarterPhoneTool(context,
                        palette: p, initialTab: 'optimize'),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Cloud Sync (MacBook ↔ Phone)',
                    trailing: cloudSync.syncing
                        ? 'SYNCING...'
                        : (cloudSync.connected ? 'SYNCED ▸' : 'SYNC NOW ▸'),
                    onTap: () => ref.read(cloudSyncProvider.notifier).syncNow(),
                  ),
                  _SettingsNavRow(
                    p: p,
                    title: 'Control with Anchor AI',
                    trailing: 'Open AI ▸',
                    onTap: () {
                      Navigator.pop(context);
                      context.go(Routes.aiCoach);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _pickBlockedAppsSheet(
    BuildContext context,
    WidgetRef ref,
    SmarterPhonePalette p,
  ) {
    _openPackageRuleSheet(
      context: context,
      p: p,
      forBlocking: true,
    );
  }

  void _pickBlackAppsSheet(
    BuildContext context,
    WidgetRef ref,
    SmarterPhonePalette p,
  ) {
    _openPackageRuleSheet(
      context: context,
      p: p,
      forBlocking: false,
    );
  }

  void _openPackageRuleSheet({
    required BuildContext context,
    required SmarterPhonePalette p,
    required bool forBlocking,
  }) {
    final presets = <InstalledAppInfo>[
      if (forBlocking) ...const [
        InstalledAppInfo(
            packageName: 'com.instagram.android', label: 'Instagram'),
        InstalledAppInfo(
            packageName: 'com.google.android.youtube', label: 'YouTube'),
        InstalledAppInfo(
            packageName: 'com.snapchat.android', label: 'Snapchat'),
        InstalledAppInfo(packageName: 'com.reddit.frontpage', label: 'Reddit'),
        InstalledAppInfo(
            packageName: 'com.twitter.android', label: 'X (Twitter)'),
        InstalledAppInfo(
            packageName: 'com.android.settings',
            label: 'Settings (All)',
            isSystem: true),
        InstalledAppInfo(
            packageName: 'com.android.vending',
            label: 'Google Play Store',
            isSystem: true),
        InstalledAppInfo(
            packageName: 'web:youtube.com', label: 'YouTube (Website)'),
        InstalledAppInfo(
            packageName: 'web:instagram.com', label: 'Instagram (Website)'),
        InstalledAppInfo(
            packageName: 'web:reddit.com', label: 'Reddit (Website)'),
        InstalledAppInfo(
            packageName: 'web:x.com', label: 'X / Twitter (Website)'),
        InstalledAppInfo(
            packageName: 'web:netflix.com', label: 'Netflix (Website)'),
        InstalledAppInfo(
            packageName: 'web:poki.com',
            label: 'Poki Web Games',
            isGame: true),
      ] else ...const [
        InstalledAppInfo(
            packageName: 'com.google.android.youtube', label: 'YouTube'),
        InstalledAppInfo(
            packageName: 'web:youtube.com', label: 'YouTube (Website)'),
        InstalledAppInfo(packageName: 'com.pubg.imobile', label: 'BGMI'),
        InstalledAppInfo(
            packageName: 'com.instagram.android', label: 'Instagram'),
        InstalledAppInfo(
            packageName: 'web:instagram.com', label: 'Instagram (Website)'),
        InstalledAppInfo(packageName: 'com.android.chrome', label: 'Chrome'),
        InstalledAppInfo(packageName: 'com.google.Chrome', label: 'Google Chrome'),
        InstalledAppInfo(packageName: 'com.reddit.frontpage', label: 'Reddit'),
        InstalledAppInfo(
            packageName: 'web:reddit.com', label: 'Reddit (Website)'),
      ],
      ...allApps.where((a) => !a.packageName.startsWith('smarter:')),
    ];

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.bg,
      isScrollControlled: true,
      builder: (ctx) => _PackageRulePickerSheet(
        palette: p,
        forBlocking: forBlocking,
        initialApps: presets,
      ),
    );
  }

  void _showBrowserExtensionSheet(
    BuildContext context,
    WidgetRef ref,
    SmarterPhonePalette p,
  ) {
    const extPath = '/Users/ronakkumarsingh/Desktop/anchor/extension';
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.bg,
      builder: (ctx) => SafeArea(
        child: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: p.ink, width: 2)),
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('CHROME / ARC / BRAVE EXTENSION', style: spPixel(p.ink, 11)),
              const SizedBox(height: 8),
              Text(
                '1. Open chrome://extensions and enable Developer mode.\n'
                '2. Click "Load unpacked" and pick:\n$extPath\n'
                '3. Blocked sites & B&W sync automatically over 127.0.0.1:8765.',
                style: spMono(p.muted, 12.5),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () =>
                          LauncherService.instance.revealPathInFinder(extPath),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        color: p.ink,
                        alignment: Alignment.center,
                        child: Text('OPEN IN FINDER', style: spPixel(p.bg, 10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      onTap: () async {
                        await Clipboard.setData(
                            const ClipboardData(text: extPath));
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content:
                                  Text('Extension folder path copied ✓'),
                            ),
                          );
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        decoration: BoxDecoration(
                          border: Border.all(color: p.ink, width: 1.6),
                        ),
                        alignment: Alignment.center,
                        child: Text('COPY PATH', style: spPixel(p.ink, 10)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showInAppUpdateSheet(
    BuildContext context,
    WidgetRef ref,
    SmarterPhonePalette p,
  ) {
    final urlCtrl =
        TextEditingController(text: ref.read(appUpdateProvider).manifestUrl);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.bg,
      isScrollControlled: true,
      builder: (ctx) => Consumer(
        builder: (_, innerRef, _) {
          final upd = innerRef.watch(appUpdateProvider);
          final updCtrl = innerRef.read(appUpdateProvider.notifier);
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Container(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: p.ink, width: 2)),
                ),
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('IN-APP UPDATE (ANDROID)', style: spPixel(p.ink, 11)),
                    const SizedBox(height: 8),
                    Text(
                      'Installed: v${upd.versionName} (${upd.versionCode})',
                      style: spMono(p.ink, 13.5, weight: FontWeight.w600),
                    ),
                    if (upd.statusMessage != null) ...[
                      const SizedBox(height: 4),
                      Text(upd.statusMessage!, style: spMono(p.muted, 12)),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: urlCtrl,
                      style: spMono(p.ink, 12.5),
                      decoration: InputDecoration(
                        hintText: 'Manifest JSON URL (optional)',
                        hintStyle: spMono(p.muted, 12),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: BorderSide(color: p.ink, width: 1.4),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: BorderSide(color: p.ink, width: 1.8),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: upd.checking
                                ? null
                                : () => updCtrl.checkForUpdate(urlCtrl.text),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              color: p.ink,
                              alignment: Alignment.center,
                              child: Text(
                                upd.checking ? 'CHECKING...' : 'CHECK UPDATE',
                                style: spPixel(p.bg, 9.5),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: InkWell(
                            onTap: upd.downloading
                                ? null
                                : () => updCtrl.pickAndInstallLocalApk(),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              decoration: BoxDecoration(
                                border: Border.all(color: p.ink, width: 1.5),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                'PICK APK FILE',
                                style: spPixel(p.ink, 9.5),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (upd.hasNewerVersion &&
                        (upd.availableApkUrl ?? '').isNotEmpty) ...[
                      const SizedBox(height: 8),
                      InkWell(
                        onTap: upd.downloading
                            ? null
                            : () => updCtrl.downloadAndInstallUpdate(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          color: p.ink,
                          alignment: Alignment.center,
                          child: Text(
                            upd.downloading
                                ? 'DOWNLOADING ${(upd.downloadProgress * 100).round()}%...'
                                : 'DOWNLOAD & INSTALL v${upd.availableVersionName}',
                            style: spPixel(p.bg, 9.5),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _pickThemeSheet(
    BuildContext context,
    WidgetRef ref,
    SmarterPhonePalette p,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.bg,
      builder: (ctx) => Consumer(
        builder: (_, innerRef, _) {
          final currentSp = innerRef.watch(smarterPhoneProvider);
          final innerCtrl = innerRef.read(smarterPhoneProvider.notifier);
          return SafeArea(
            child: Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: p.ink, width: 2)),
              ),
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    onTap: () => innerCtrl.setNoColorMode(!currentSp.noColorMode),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: currentSp.noColorMode ? p.ink : p.bgAlt,
                        border: Border.all(color: p.ink, width: 1.8),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'NO COLOUR IN PHONE (PURE B&W)',
                              style: spPixel(
                                  currentSp.noColorMode ? p.bg : p.ink, 10),
                            ),
                          ),
                          Text(
                            currentSp.noColorMode ? 'ON' : 'OFF',
                            style: spPixel(
                                currentSp.noColorMode ? p.bg : p.ink, 10),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: kSmarterPhonePalettes.map((pal) {
                      return InkWell(
                        onTap: () {
                          innerCtrl.setColorway(pal.id);
                          Navigator.pop(ctx);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: pal.bg,
                            border: Border.all(color: p.ink, width: 1.8),
                          ),
                          child: Text(pal.name.toUpperCase(),
                              style: spPixel(pal.ink, 11)),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _pickWidgetsSheet(
    BuildContext context,
    WidgetRef ref,
    SmarterPhonePalette p,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.bg,
      builder: (ctx) => Consumer(
        builder: (_, innerRef, _) {
          final sp = innerRef.watch(smarterPhoneProvider);
          final ctrl = innerRef.read(smarterPhoneProvider.notifier);
          return SafeArea(
            child: Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: p.ink, width: 2)),
              ),
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('PICK UP TO 2 WIDGETS (0 WIDGETS = 32 APPS)',
                      style: spPixel(p.muted, 10)),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children:
                        ['calendar', 'habits', 'checklist', 'notes'].map((w) {
                      final active = sp.activeWidgets.contains(w);
                      return InkWell(
                        onTap: () => ctrl.toggleWidget(w),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: active ? p.ink : p.bg,
                            border: Border.all(color: p.ink, width: 1.6),
                          ),
                          child: Text(w.toUpperCase(),
                              style: spPixel(active ? p.bg : p.ink, 10.5)),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _StepBlocksControl extends StatelessWidget {
  final SmarterPhonePalette p;
  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  const _StepBlocksControl({
    required this.p,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Text(label, style: spMono(p.ink, 15)),
            const Spacer(),
            Text('$value', style: spMono(p.muted, 14)),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            InkWell(
              onTap: () => onChanged(value - 1),
              child: Container(
                width: 34,
                height: 30,
                decoration: BoxDecoration(
                    border: Border.all(color: p.ink, width: 1.6)),
                alignment: Alignment.center,
                child: Text('-', style: spMono(p.ink, 18)),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Row(
                children: List.generate(9, (idx) {
                  final filled = idx < value;
                  return Expanded(
                    child: GestureDetector(
                      onTap: () => onChanged(idx + 1),
                      child: Container(
                        height: 22,
                        margin: const EdgeInsets.symmetric(horizontal: 1.5),
                        decoration: BoxDecoration(
                          color: filled ? p.ink : p.bg,
                          border: Border.all(color: p.ink, width: 1.4),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
            const SizedBox(width: 6),
            InkWell(
              onTap: () => onChanged(value + 1),
              child: Container(
                width: 34,
                height: 30,
                decoration: BoxDecoration(
                    border: Border.all(color: p.ink, width: 1.6)),
                alignment: Alignment.center,
                child: Text('+', style: spMono(p.ink, 18)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SettingsNavRow extends StatelessWidget {
  final SmarterPhonePalette p;
  final String title;
  final String trailing;
  final VoidCallback onTap;

  const _SettingsNavRow({
    required this.p,
    required this.title,
    required this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(child: Text(title, style: spMono(p.ink, 14.5))),
            Text(trailing, style: spMono(p.muted, 13)),
          ],
        ),
      ),
    );
  }
}

class _SheetOption extends StatelessWidget {
  final SmarterPhonePalette p;
  final String label;
  final VoidCallback onTap;

  const _SheetOption({
    required this.p,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          border: Border.all(color: p.ink, width: 1.6),
        ),
        child: Text(label, style: spPixel(p.ink, 11)),
      ),
    );
  }
}

class _RetroPixelWallpaperPage extends ConsumerStatefulWidget {
  final SmarterPhonePalette palette;
  const _RetroPixelWallpaperPage({required this.palette});

  @override
  ConsumerState<_RetroPixelWallpaperPage> createState() =>
      _RetroPixelWallpaperPageState();
}

class _RetroPixelWallpaperPageState
    extends ConsumerState<_RetroPixelWallpaperPage> {
  String _style = 'hud';
  bool _applying = false;
  bool _autoDaily = false;
  final _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _style = prefs.getString('anchor_wallpaper_retro_style') ?? 'hud';
      _autoDaily = prefs.getBool('anchor_wallpaper_auto') ?? false;
    });
  }

  Future<void> _syncWallpaperPrefs(String target) async {
    final size = MediaQuery.sizeOf(context);
    final journey = await ref.read(journeyConfigProvider.future);
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final startDate = journey.startDate ?? today;
    final goalDate =
        journey.goalDate ?? startDate.add(Duration(days: journey.totalDays));

    await prefs.setString('anchor_wallpaper_mode', 'retro');
    await prefs.setString('anchor_wallpaper_retro_style', _style);
    await prefs.setString('anchor_wallpaper_target', target);
    await prefs.setDouble('anchor_wallpaper_width', size.width);
    await prefs.setDouble('anchor_wallpaper_height', size.height);
    await prefs.setString('anchor_target_date', goalDate.toIso8601String());
    await prefs.setString('anchor_start_date', startDate.toIso8601String());
    await prefs.setString('anchor_goal_title', journey.label);
    await prefs.setInt('anchor_wallpaper_days_remaining', journey.daysRemaining);
  }

  Future<void> _toggleAutoDaily() async {
    final next = !_autoDaily;
    final prefs = await SharedPreferences.getInstance();
    if (next) {
      await _syncWallpaperPrefs('lock');
      if (!kIsWeb && Platform.isAndroid) {
        final now = DateTime.now();
        final midnight = DateTime(now.year, now.month, now.day + 1, 0, 2, 0);
        await wm.Workmanager().registerPeriodicTask(
          'anchor_wallpaper_midnight',
          applyWallpaperTask,
          frequency: const Duration(hours: 24),
          initialDelay: midnight.difference(now),
          existingWorkPolicy: wm.ExistingPeriodicWorkPolicy.update,
          constraints: wm.Constraints(networkType: wm.NetworkType.notRequired),
        );
      }
      await prefs.setBool('anchor_wallpaper_auto', true);
    } else {
      if (!kIsWeb && Platform.isAndroid) {
        await wm.Workmanager().cancelByUniqueName('anchor_wallpaper_midnight');
      }
      await prefs.setBool('anchor_wallpaper_auto', false);
    }
    if (mounted) {
      setState(() => _autoDaily = next);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            next
                ? 'Daily retro wallpaper auto-refresh enabled ✓'
                : 'Daily auto-refresh disabled',
          ),
        ),
      );
    }
  }

  Future<void> _applyWallpaper(String target) async {
    setState(() => _applying = true);
    try {
      final boundary =
          _key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      Uint8List? bytes;
      if (boundary != null) {
        bytes = await captureOptimizedWallpaperPng(
          boundary,
          logicalWidth: boundary.size.width,
        );
      }
      if (bytes == null) {
        final sp = ref.read(smarterPhoneProvider);
        final journey =
            ref.read(journeyConfigProvider).valueOrNull ?? const JourneyConfig();
        final streakDays =
            ref.read(streakDaysProvider).valueOrNull ?? const [];
        final curStreak = ref.read(currentStreakProvider).valueOrNull ?? 0;
        final activeTasks =
            ref.read(activeTasksProvider).valueOrNull ?? const [];
        final guard = ref.read(focusGuardProvider);
        final completedFlags = List<bool>.generate(
          journey.totalDays,
          (i) => i < streakDays.length && streakDays[i].isCompleted,
        );
        bytes = await renderRetroWallpaperHeadlessPng(
          style: _style,
          palette: sp.effectivePalette(
            forceMonochrome: guard.isFocusMonochromeActive,
          ),
          daysRemaining: journey.daysRemaining,
          totalDays: journey.totalDays,
          completedDays: completedFlags,
          currentStreak: curStreak,
          goalTitle: journey.label,
          topTaskTitles: activeTasks.take(3).map((t) => t.title).toList(),
          blockedSummary: guard.blockedPackages.isNotEmpty
              ? 'GUARD: ${guard.blockedPackages.length} APPS LOCKED'
              : 'ANCHOR × SMARTERPHONE OS',
        );
      }
      if (bytes == null) throw Exception('Failed to render PNG');

      await _syncWallpaperPrefs(target);

      if (!kIsWeb && Platform.isAndroid) {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}/smarterphone_wall.png');
        await file.writeAsBytes(bytes);
        final targetInt = target == 'lock'
            ? WallpaperManagerFlutter.lockScreen
            : WallpaperManagerFlutter.bothScreens;
        try {
          await WallpaperManagerFlutter().setWallpaper(file, targetInt);
        } catch (_) {
          await NativeBridge.wallpaperChannel.invokeMethod<bool>(
            'setWallpaper',
            {'path': file.path, 'type': target},
          );
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Retro LCD wallpaper applied ✓')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sp = ref.watch(smarterPhoneProvider);
    final guard = ref.watch(focusGuardProvider);
    final p = sp.effectivePalette(forceMonochrome: guard.isFocusMonochromeActive);
    final journey = ref.watch(journeyConfigProvider).valueOrNull ?? const JourneyConfig();
    final streakDays = ref.watch(streakDaysProvider).valueOrNull ?? const [];
    final currentStreak = ref.watch(currentStreakProvider).valueOrNull ?? 0;
    final activeTasks = ref.watch(activeTasksProvider).valueOrNull ?? const [];
    final now = DateTime.now();
    final todayKey = DateTime(now.year, now.month, now.day);
    int? todayIndex;
    for (var i = 0; i < streakDays.length; i++) {
      final d = streakDays[i].date;
      if (d.year == todayKey.year &&
          d.month == todayKey.month &&
          d.day == todayKey.day) {
        todayIndex = i;
        break;
      }
    }
    final completedFlags = List<bool>.generate(
      journey.totalDays,
      (i) => i < streakDays.length && streakDays[i].isCompleted,
    );

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => Navigator.pop(context),
                      child: Text('<  Retro Wallpapers',
                          style: spMono(p.ink, 18, weight: FontWeight.w500)),
                    ),
                  ),
                  InkWell(
                    onTap: _toggleAutoDaily,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: _autoDaily ? p.ink : p.bg,
                        border: Border.all(color: p.ink, width: 1.5),
                      ),
                      child: Text(
                        _autoDaily ? 'DAILY ON' : 'DAILY OFF',
                        style: spPixel(_autoDaily ? p.bg : p.ink, 9.5),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: kRetroWallpaperStyles.map((s) {
                    final active = _style == s.$1;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        onTap: () => setState(() => _style = s.$1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: active ? p.ink : p.bg,
                            border: Border.all(color: p.ink, width: 1.6),
                          ),
                          child: Text(s.$2,
                              style: spPixel(active ? p.bg : p.ink, 10)),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: kSmarterPhonePalettes.map((pal) {
                    final active = sp.colorwayId == pal.id;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        onTap: () => ref
                            .read(smarterPhoneProvider.notifier)
                            .setColorway(pal.id),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: pal.bg,
                            border: Border.all(
                              color: p.ink,
                              width: active ? 2.2 : 1.0,
                            ),
                          ),
                          child: Text(pal.name.toUpperCase(),
                              style: spPixel(pal.ink, 8.5)),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 9 / 19.5,
                    child: RepaintBoundary(
                      key: _key,
                      child: Container(
                        decoration: BoxDecoration(
                          color: p.bg,
                          border: Border.all(color: p.ink, width: 2),
                        ),
                        child: CustomPaint(
                          painter: RetroWallpaperPainter(
                            style: _style,
                            palette: p,
                            daysRemaining: journey.daysRemaining,
                            totalDays: journey.totalDays,
                            completedDays: completedFlags,
                            currentStreak: currentStreak,
                            todayIndex: todayIndex,
                            goalTitle: journey.label,
                            topTaskTitles: activeTasks
                                .take(3)
                                .map((t) => t.title)
                                .toList(),
                            blockedSummary: guard.blockedPackages.isNotEmpty
                                ? 'GUARD: ${guard.blockedPackages.length} APPS LOCKED'
                                : 'ANCHOR × SMARTERPHONE OS',
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _applying ? null : () => _applyWallpaper('lock'),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: p.bg,
                          border: Border.all(color: p.ink, width: 1.8),
                        ),
                        alignment: Alignment.center,
                        child: Text('SET LOCK SCREEN',
                            style: spPixel(p.ink, 10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      onTap: _applying ? null : () => _applyWallpaper('both'),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        color: p.ink,
                        alignment: Alignment.center,
                        child: Text('SET BOTH', style: spPixel(p.bg, 10)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppBlockedScreen extends StatelessWidget {
  final SmarterPhonePalette palette;
  final InstalledAppInfo app;
  final BlockDecision decision;

  const _AppBlockedScreen({
    required this.palette,
    required this.app,
    required this.decision,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final iconKey = PixelArtIcon.inferKey(app.packageName, app.label);

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: InkWell(
                  onTap: () => Navigator.pop(context),
                  child: Text('<  BACK TO HOME', style: spPixel(p.ink, 11)),
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  border: Border.all(color: p.ink, width: 2.2),
                ),
                child: Column(
                  children: [
                    PixelArtIcon(iconKey: iconKey, color: p.ink, size: 42),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      color: p.ink,
                      child: Text(
                        decision.headline,
                        textAlign: TextAlign.center,
                        style: spPixel(p.bg, 12),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      decision.detail,
                      textAlign: TextAlign.center,
                      style: spMono(p.muted, 13.5),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'IST: ${formatIndiaTime12h(DateTime.now())}',
                      style: spPixel(p.ink, 10),
                    ),
                    const SizedBox(height: 22),
                    if (decision.reasonCode != 'launcher_lock') ...[
                      InkWell(
                        onTap: () {
                          Navigator.pop(context);
                          context.go(Routes.aiCoach);
                        },
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          color: p.ink,
                          alignment: Alignment.center,
                          child: Text(
                            'ASK ANCHOR AI FOR ACCESS',
                            style: spPixel(p.bg, 10.5),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    InkWell(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: decision.reasonCode == 'launcher_lock'
                              ? p.ink
                              : null,
                          border: Border.all(color: p.ink, width: 1.6),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          'RETURN TO FOCUS',
                          style: spPixel(
                            decision.reasonCode == 'launcher_lock'
                                ? p.bg
                                : p.ink,
                            10,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}

class _PackageRulePickerSheet extends ConsumerStatefulWidget {
  final SmarterPhonePalette palette;
  final bool forBlocking;
  final List<InstalledAppInfo> initialApps;

  const _PackageRulePickerSheet({
    required this.palette,
    required this.forBlocking,
    required this.initialApps,
  });

  @override
  ConsumerState<_PackageRulePickerSheet> createState() =>
      _PackageRulePickerSheetState();
}

class _PackageRulePickerSheetState
    extends ConsumerState<_PackageRulePickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  late List<InstalledAppInfo> _apps;
  bool _includeSystem = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _apps = _dedupe(widget.initialApps);
    _loadAllInstalled();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<InstalledAppInfo> _dedupe(List<InstalledAppInfo> source) {
    final seen = <String>{};
    return source.where((a) => seen.add(a.packageName)).toList();
  }

  Future<void> _loadAllInstalled() async {
    final all =
        await LauncherService.instance.getInstalledApps(includeSystem: true);
    if (!mounted) return;
    setState(() {
      _apps = _dedupe([...widget.initialApps, ...all]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final guard = ref.watch(focusGuardProvider);
    final guardCtrl = ref.read(focusGuardProvider.notifier);

    final q = _query.trim().toLowerCase();
    final filtered = _apps.where((a) {
      if (!_includeSystem && a.isSystem && q.isEmpty) return false;
      if (q.isEmpty) return true;
      return a.label.toLowerCase().contains(q) ||
          a.packageName.toLowerCase().contains(q);
    }).toList();

    final normalizedDomain = normalizeWebDomain(_query);
    final looksLikeWeb = _query.trim().startsWith('web:') ||
        _query.trim().startsWith('http') ||
        (normalizedDomain.contains('.') &&
            !normalizedDomain.contains(' ') &&
            !normalizedDomain.startsWith('com.') &&
            !normalizedDomain.startsWith('org.') &&
            !normalizedDomain.startsWith('net.') &&
            !normalizedDomain.startsWith('io.'));
    final customTargetId = looksLikeWeb ? 'web:$normalizedDomain' : q;
    final customLabel = looksLikeWeb ? normalizedDomain : q;
    final isCustomPackage = q.contains('.') &&
        !q.contains(' ') &&
        !filtered.any((a) =>
            a.packageName.toLowerCase() == q ||
            a.packageName.toLowerCase() == customTargetId);

    return SafeArea(
      child: Container(
        height: MediaQuery.of(context).size.height * 0.78,
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: p.ink, width: 2)),
        ),
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.forBlocking
                        ? 'BLOCK ANY APP OR SETTING'
                        : 'BLACK APPS (AUTO B&W WHEN OPENED)',
                    style: spPixel(p.ink, 10.5),
                  ),
                ),
                InkWell(
                  onTap: () =>
                      setState(() => _includeSystem = !_includeSystem),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: _includeSystem ? p.ink : p.bg,
                      border: Border.all(color: p.ink, width: 1.4),
                    ),
                    child: Text(
                      _includeSystem ? 'ALL APPS' : 'USER APPS',
                      style: spPixel(_includeSystem ? p.bg : p.ink, 8.5),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (widget.forBlocking) ...[
              InkWell(
                onTap: () =>
                    guardCtrl.setLockLauncherSettings(!guard.lockLauncherSettings),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  decoration: BoxDecoration(
                    color: guard.lockLauncherSettings ? p.ink : p.bg,
                    border: Border.all(color: p.ink, width: 1.6),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Lock Settings -> Change Launcher',
                          style: spMono(
                            guard.lockLauncherSettings ? p.bg : p.ink,
                            13,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        guard.lockLauncherSettings ? 'LOCKED' : 'OFF',
                        style: spPixel(
                          guard.lockLauncherSettings ? p.bg : p.ink,
                          9.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: p.ink, width: 1.5),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: TextField(
                controller: _searchCtrl,
                style: spMono(p.ink, 13.5),
                cursorColor: p.ink,
                decoration: InputDecoration(
                  hintText: 'Search any app or package (e.g. settings)...',
                  hintStyle: spMono(p.muted, 12.5),
                  border: InputBorder.none,
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            if (isCustomPackage) ...[
              const SizedBox(height: 8),
              InkWell(
                onTap: () {
                  if (widget.forBlocking) {
                    guardCtrl.toggleBlockPackage(customTargetId,
                        label: customLabel);
                  } else {
                    guardCtrl.toggleBwPackage(customTargetId,
                        label: customLabel);
                  }
                },
                child: Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    border: Border.all(color: p.ink, width: 1.5),
                  ),
                  child: Text(
                    '+ ${widget.forBlocking ? 'BLOCK' : 'ADD B&W'} ${looksLikeWeb ? 'WEBSITE' : 'PACKAGE'}: $customLabel',
                    style: spPixel(p.ink, 9.5),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Expanded(
              child: ListView.separated(
                itemCount: filtered.length,
                separatorBuilder: (_, _) =>
                    DottedRule(color: p.rule, thickness: 1),
                itemBuilder: (_, idx) {
                  final app = filtered[idx];
                  final active = widget.forBlocking
                      ? guard.blockedPackages.contains(app.packageName)
                      : guard.bwPackages.contains(app.packageName);
                  return InkWell(
                    onTap: () => widget.forBlocking
                        ? guardCtrl.toggleBlockPackage(
                            app.packageName,
                            label: app.label,
                          )
                        : guardCtrl.toggleBwPackage(
                            app.packageName,
                            label: app.label,
                          ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(app.label, style: spMono(p.ink, 14)),
                                Text(
                                  app.packageName,
                                  style: spMono(p.muted, 10.5),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: active ? p.ink : p.bg,
                              border: Border.all(color: p.ink, width: 1.5),
                            ),
                            child: Text(
                              widget.forBlocking
                                  ? (active ? 'BLOCKED' : 'ALLOW')
                                  : (active ? 'B&W APP' : 'NORMAL'),
                              style: spPixel(active ? p.bg : p.ink, 9.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
