import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Maps blocked app packages to their corresponding web domains for Browser Extension sync.
const Map<String, List<String>> kPackageToDomains = {
  'com.instagram.android': ['instagram.com'],
  'com.google.android.youtube': ['youtube.com', 'youtu.be'],
  'com.snapchat.android': ['snapchat.com'],
  'com.reddit.frontpage': ['reddit.com'],
  'com.twitter.android': ['x.com', 'twitter.com'],
  'com.facebook.katana': ['facebook.com'],
  'com.instagram.barcelona': ['threads.net'],
  'com.zhiliaoapp.musically': ['tiktok.com'],
  'com.netflix.mediaclient': ['netflix.com'],
  'com.discord': ['discord.com'],
  'com.pubg.imobile': ['battlegroundsmobileindia.com'],
  'com.riotgames.league.wildrift': ['leagueoflegends.com'],
  'com.roblox.client': ['roblox.com'],
  'com.chess': ['chess.com'],
};

const List<String> kDefaultWebGameDomains = [
  'poki.com',
  'crazygames.com',
  'roblox.com',
  'chess.com',
  'lichess.org',
  'krunker.io',
  'miniclip.com',
];

String normalizeWebDomain(String raw) {
  var d = raw.trim().toLowerCase();
  if (d.startsWith('web:')) d = d.substring(4);
  d = d.replaceFirst(RegExp(r'^https?://'), '');
  d = d.split('/').first.split('?').first.split('#').first;
  if (d.startsWith('www.')) d = d.substring(4);
  return d;
}

/// Known social / distraction app presets for one-tap and AI-controlled blocking.
const Map<String, ({String packageName, String label})> kBlockerAppAliases = {
  'instagram': (packageName: 'com.instagram.android', label: 'Instagram'),
  'insta': (packageName: 'com.instagram.android', label: 'Instagram'),
  'ig': (packageName: 'com.instagram.android', label: 'Instagram'),
  'youtube': (packageName: 'com.google.android.youtube', label: 'YouTube'),
  'yt': (packageName: 'com.google.android.youtube', label: 'YouTube'),
  'snapchat': (packageName: 'com.snapchat.android', label: 'Snapchat'),
  'reddit': (packageName: 'com.reddit.frontpage', label: 'Reddit'),
  'twitter': (packageName: 'com.twitter.android', label: 'X (Twitter)'),
  'x': (packageName: 'com.twitter.android', label: 'X (Twitter)'),
  'facebook': (packageName: 'com.facebook.katana', label: 'Facebook'),
  'fb': (packageName: 'com.facebook.katana', label: 'Facebook'),
  'threads': (packageName: 'com.instagram.barcelona', label: 'Threads'),
  'tiktok': (packageName: 'com.zhiliaoapp.musically', label: 'TikTok'),
  'netflix': (packageName: 'com.netflix.mediaclient', label: 'Netflix'),
  'discord': (packageName: 'com.discord', label: 'Discord'),
};

/// Result of checking whether an app or game can be opened right now.
@immutable
class BlockDecision {
  final bool blocked;
  final bool isGame;
  final String reasonCode; // 'ok' | 'blocked' | 'weekend_only' | 'game_limit'
  final String headline;
  final String detail;
  final int? remainingGameMinutes;

  const BlockDecision({
    required this.blocked,
    required this.isGame,
    required this.reasonCode,
    required this.headline,
    required this.detail,
    this.remainingGameMinutes,
  });

  const BlockDecision.allowed({
    this.isGame = false,
    this.remainingGameMinutes,
  })  : blocked = false,
        reasonCode = 'ok',
        headline = '',
        detail = '';
}

@immutable
class FocusGuardState {
  final bool blockerEnabled;
  final Set<String> blockedPackages;
  final Map<String, String> blockedLabels;
  final Set<String> bwPackages;
  final Map<String, String> bwLabels;
  final bool alwaysBwSynced;
  final bool gameWeekendsOnly;
  final int gameDailyLimitMinutes; // 0 = no daily limit
  final int gameSecondsUsedToday;
  final Set<String> gamePackages;
  final String gameUsageDateKey;
  final Map<String, int> tempUnlockUntilMs;
  final bool lockLauncherSettings;
  final bool monitorRunning;
  final bool usagePermissionGranted;
  final bool overlayPermissionGranted;
  final bool accessibilityEnabled;
  final bool isDefaultLauncher;
  final Set<String> otherLaunchers;
  final String? liveBlockedEvent;
  final bool focusSessionActive;
  final bool focusBlackAndWhite;

  const FocusGuardState({
    this.blockerEnabled = true,
    this.blockedPackages = const {},
    this.blockedLabels = const {},
    this.bwPackages = const {},
    this.bwLabels = const {},
    this.alwaysBwSynced = false,
    this.gameWeekendsOnly = false,
    this.gameDailyLimitMinutes = 30,
    this.gameSecondsUsedToday = 0,
    this.gamePackages = const {'smarter:snake'},
    this.gameUsageDateKey = '',
    this.tempUnlockUntilMs = const {},
    this.lockLauncherSettings = true,
    this.monitorRunning = false,
    this.usagePermissionGranted = false,
    this.overlayPermissionGranted = false,
    this.accessibilityEnabled = false,
    this.isDefaultLauncher = false,
    this.otherLaunchers = const {},
    this.liveBlockedEvent,
    this.focusSessionActive = false,
    this.focusBlackAndWhite = true,
  });

  int get gameMinutesUsedLocal => gameSecondsUsedToday ~/ 60;

  bool get isFocusMonochromeActive => focusSessionActive && focusBlackAndWhite;

  static Set<String> _expandDomains(Set<String> packages) {
    final domains = <String>{};
    for (final pkg in packages) {
      if (pkg.startsWith('web:')) {
        final d = normalizeWebDomain(pkg);
        if (d.isNotEmpty) domains.add(d);
      } else if (kPackageToDomains.containsKey(pkg)) {
        domains.addAll(kPackageToDomains[pkg]!);
      }
    }
    return domains;
  }

  Set<String> get blockedDomains => _expandDomains(blockedPackages);

  Set<String> get bwDomains => _expandDomains(bwPackages);

  bool isGameBlockedNow([DateTime? now, int externalGameMinutesToday = 0]) {
    if (!blockerEnabled) return false;
    final current = now ?? DateTime.now();
    final isWeekend =
        current.weekday == DateTime.saturday || current.weekday == DateTime.sunday;
    if (gameWeekendsOnly && !isWeekend) return true;
    if (gameDailyLimitMinutes > 0 &&
        (gameMinutesUsedLocal + externalGameMinutesToday) >=
            gameDailyLimitMinutes) {
      return true;
    }
    return false;
  }

  bool isTempUnlocked(String packageName, [DateTime? now]) {
    final until = tempUnlockUntilMs[packageName];
    if (until == null) return false;
    return (now ?? DateTime.now()).millisecondsSinceEpoch < until;
  }

  FocusGuardState copyWith({
    bool? blockerEnabled,
    Set<String>? blockedPackages,
    Map<String, String>? blockedLabels,
    Set<String>? bwPackages,
    Map<String, String>? bwLabels,
    bool? alwaysBwSynced,
    bool? gameWeekendsOnly,
    int? gameDailyLimitMinutes,
    int? gameSecondsUsedToday,
    Set<String>? gamePackages,
    String? gameUsageDateKey,
    Map<String, int>? tempUnlockUntilMs,
    bool? lockLauncherSettings,
    bool? monitorRunning,
    bool? usagePermissionGranted,
    bool? overlayPermissionGranted,
    bool? accessibilityEnabled,
    bool? isDefaultLauncher,
    Set<String>? otherLaunchers,
    String? liveBlockedEvent,
    bool clearLiveBlockedEvent = false,
    bool? focusSessionActive,
    bool? focusBlackAndWhite,
  }) {
    return FocusGuardState(
      blockerEnabled: blockerEnabled ?? this.blockerEnabled,
      blockedPackages: blockedPackages ?? this.blockedPackages,
      blockedLabels: blockedLabels ?? this.blockedLabels,
      bwPackages: bwPackages ?? this.bwPackages,
      bwLabels: bwLabels ?? this.bwLabels,
      alwaysBwSynced: alwaysBwSynced ?? this.alwaysBwSynced,
      gameWeekendsOnly: gameWeekendsOnly ?? this.gameWeekendsOnly,
      gameDailyLimitMinutes:
          gameDailyLimitMinutes ?? this.gameDailyLimitMinutes,
      gameSecondsUsedToday: gameSecondsUsedToday ?? this.gameSecondsUsedToday,
      gamePackages: gamePackages ?? this.gamePackages,
      gameUsageDateKey: gameUsageDateKey ?? this.gameUsageDateKey,
      tempUnlockUntilMs: tempUnlockUntilMs ?? this.tempUnlockUntilMs,
      lockLauncherSettings: lockLauncherSettings ?? this.lockLauncherSettings,
      monitorRunning: monitorRunning ?? this.monitorRunning,
      usagePermissionGranted:
          usagePermissionGranted ?? this.usagePermissionGranted,
      overlayPermissionGranted:
          overlayPermissionGranted ?? this.overlayPermissionGranted,
      accessibilityEnabled: accessibilityEnabled ?? this.accessibilityEnabled,
      isDefaultLauncher: isDefaultLauncher ?? this.isDefaultLauncher,
      otherLaunchers: otherLaunchers ?? this.otherLaunchers,
      liveBlockedEvent: clearLiveBlockedEvent
          ? null
          : (liveBlockedEvent ?? this.liveBlockedEvent),
      focusSessionActive: focusSessionActive ?? this.focusSessionActive,
      focusBlackAndWhite: focusBlackAndWhite ?? this.focusBlackAndWhite,
    );
  }
}

/// Manages Anchor app blocking, daily game timer limits, weekend-only game rules,
/// and native Android background enforcement synced with the AI controller.
class FocusGuardController extends Notifier<FocusGuardState> {
  static const _channel = MethodChannel('com.example.anchor/blocker');

  static const _kEnabled = 'fg_blocker_enabled';
  static const _kBlockedPkgs = 'fg_blocked_packages';
  static const _kBlockedLabels = 'fg_blocked_labels';
  static const _kBwPkgs = 'fg_bw_packages';
  static const _kBwLabels = 'fg_bw_labels';
  static const _kGameWeekendsOnly = 'fg_game_weekends_only';
  static const _kGameLimit = 'fg_game_limit_mins';
  static const _kGameUsedSecs = 'fg_game_used_secs';
  static const _kGameDateKey = 'fg_game_date_key';
  static const _kGamePkgs = 'fg_game_packages';
  static const _kTempUnlocks = 'fg_temp_unlocks';
  static const _kLockLauncherSettings = 'fg_lock_launcher_settings';
  static const _kFocusSessionActive = 'fg_focus_session_active';
  static const _kFocusBlackAndWhite = 'fg_focus_bw';

  bool _channelBound = false;
  late Future<void> _loadFuture;

  @override
  FocusGuardState build() {
    if (!_channelBound && !kIsWeb && (Platform.isAndroid || Platform.isMacOS)) {
      _channelBound = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onBlockedAppAttempt') {
          final raw = call.arguments as String?;
          if (raw != null && raw.isNotEmpty) {
            state = state.copyWith(
              liveBlockedEvent:
                  '$raw|${DateTime.now().millisecondsSinceEpoch}',
            );
          }
        }
      });
    }
    _loadFuture = _load();
    return const FocusGuardState();
  }

  static String _todayKey([DateTime? now]) {
    final dt = now ?? DateTime.now();
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  /// Heuristic detection of installed or named mobile games alongside explicit game tags.
  static bool looksLikeGame(String packageName, {String? label}) {
    if (packageName == 'smarter:snake') return true;
    final lowerPkg = packageName.toLowerCase();
    final lowerLbl = (label ?? '').toLowerCase();
    const hints = [
      'game',
      'pubg',
      'bgmi',
      'freefire',
      'dts.freefire',
      'roblox',
      'minecraft',
      'supercell',
      'clash',
      'brawlstars',
      'candycrush',
      'ludo',
      'chess',
      'callofduty',
      'activision',
      'subwaysurf',
      'kiloo',
      'sybo',
      'genshin',
      'mihoyo',
      'hoyoverse',
      'mobile.legends',
      'valorant',
      'efootball',
      'fifa',
      'easports',
      'dreamleague',
      'asphalt',
      'gameloft',
      'stumble',
      'amongus',
      'innersloth',
      'snake',
      'tetris',
    ];
    return hints.any((h) => lowerPkg.contains(h) || lowerLbl.contains(h));
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final today = _todayKey();
    final storedDate = prefs.getString(_kGameDateKey) ?? today;
    final usedSecs =
        storedDate == today ? (prefs.getInt(_kGameUsedSecs) ?? 0) : 0;

    Map<String, String> labels = {};
    final rawLabels = prefs.getString(_kBlockedLabels);
    if (rawLabels != null) {
      try {
        labels = Map<String, String>.from(jsonDecode(rawLabels) as Map);
      } catch (_) {}
    }

    Map<String, int> tempUnlocks = {};
    final rawTemp = prefs.getString(_kTempUnlocks);
    if (rawTemp != null) {
      try {
        final decoded = jsonDecode(rawTemp) as Map;
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        tempUnlocks = {
          for (final e in decoded.entries)
            if ((e.value as num).toInt() > nowMs)
              e.key.toString(): (e.value as num).toInt(),
        };
      } catch (_) {}
    }

    Map<String, String> bwLabels = {};
    final rawBwLabels = prefs.getString(_kBwLabels);
    if (rawBwLabels != null) {
      try {
        bwLabels = Map<String, String>.from(jsonDecode(rawBwLabels) as Map);
      } catch (_) {}
    }

    final gamePkgs = (prefs.getStringList(_kGamePkgs) ?? ['smarter:snake'])
        .toSet()
      ..add('smarter:snake');

    state = state.copyWith(
      blockerEnabled: prefs.getBool(_kEnabled) ?? true,
      blockedPackages: (prefs.getStringList(_kBlockedPkgs) ?? const []).toSet(),
      blockedLabels: labels,
      bwPackages: (prefs.getStringList(_kBwPkgs) ?? const []).toSet(),
      bwLabels: bwLabels,
      alwaysBwSynced: prefs.getBool('sp_no_color_mode') ?? false,
      gameWeekendsOnly: prefs.getBool(_kGameWeekendsOnly) ?? false,
      gameDailyLimitMinutes: prefs.getInt(_kGameLimit) ?? 30,
      gameSecondsUsedToday: usedSecs,
      gameUsageDateKey: today,
      gamePackages: gamePkgs,
      tempUnlockUntilMs: tempUnlocks,
      lockLauncherSettings: prefs.getBool(_kLockLauncherSettings) ?? true,
      focusSessionActive: prefs.getBool(_kFocusSessionActive) ?? false,
      focusBlackAndWhite: prefs.getBool(_kFocusBlackAndWhite) ?? true,
    );

    if (storedDate != today) {
      await prefs.setString(_kGameDateKey, today);
      await prefs.setInt(_kGameUsedSecs, 0);
    }

    await refreshNativeStatus();
    await _syncNativeRules();
  }

  /// Evaluate whether [packageName] should be allowed to open now.
  BlockDecision evaluateLaunch(
    String packageName, {
    String? label,
    int externalGameMinutesToday = 0,
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    if (!state.blockerEnabled) {
      final isGame = state.gamePackages.contains(packageName) ||
          looksLikeGame(packageName, label: label);
      return BlockDecision.allowed(isGame: isGame);
    }

    if (state.isTempUnlocked(packageName, current)) {
      final isGame = state.gamePackages.contains(packageName) ||
          looksLikeGame(packageName, label: label);
      return BlockDecision.allowed(isGame: isGame);
    }

    final appName = label ?? state.blockedLabels[packageName] ?? packageName;

    if (state.blockedPackages.contains(packageName)) {
      return BlockDecision(
        blocked: true,
        isGame: false,
        reasonCode: 'blocked',
        headline: '${appName.toUpperCase()} BLOCKED',
        detail:
            'This app is locked by Anchor Focus Guard. Ask Anchor AI if you genuinely need temporary access.',
      );
    }

    if (state.lockLauncherSettings &&
        state.otherLaunchers.contains(packageName)) {
      return BlockDecision(
        blocked: true,
        isGame: false,
        reasonCode: 'launcher_lock',
        headline: 'LAUNCHER CHANGE LOCKED',
        detail:
            'Opening $appName or switching away from Anchor Home is blocked by Focus Guard.',
      );
    }

    final isGame = state.gamePackages.contains(packageName) ||
        looksLikeGame(packageName, label: label);
    if (!isGame) {
      return const BlockDecision.allowed(isGame: false);
    }

    final isWeekend =
        current.weekday == DateTime.saturday || current.weekday == DateTime.sunday;
    if (state.gameWeekendsOnly && !isWeekend) {
      const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return BlockDecision(
        blocked: true,
        isGame: true,
        reasonCode: 'weekend_only',
        headline: 'WEEKEND GAMES ONLY',
        detail:
            'Today is ${days[current.weekday - 1]}. Games are locked Monday–Friday and unlock Saturday–Sunday.',
        remainingGameMinutes: 0,
      );
    }

    if (state.gameDailyLimitMinutes > 0) {
      final usedTotal = state.gameMinutesUsedLocal + externalGameMinutesToday;
      final remaining = state.gameDailyLimitMinutes - usedTotal;
      if (remaining <= 0) {
        return BlockDecision(
          blocked: true,
          isGame: true,
          reasonCode: 'game_limit',
          headline: 'GAME TIMER EXPIRED',
          detail:
              'Daily game allowance reached (${usedTotal}m / ${state.gameDailyLimitMinutes}m used today). Resets at midnight.',
          remainingGameMinutes: 0,
        );
      }
      return BlockDecision.allowed(
        isGame: true,
        remainingGameMinutes: remaining,
      );
    }

    return const BlockDecision.allowed(isGame: true);
  }

  /// Resolve a human query like "instagram" or "youtube" into (packageName, label).
  ({String packageName, String label})? resolveAppTarget(
    String query, {
    List<({String packageName, String label})> installedApps = const [],
  }) {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return null;

    if (kBlockerAppAliases.containsKey(clean)) {
      return kBlockerAppAliases[clean]!;
    }
    for (final entry in kBlockerAppAliases.entries) {
      if (clean.contains(entry.key)) {
        return entry.value;
      }
    }
    for (final app in installedApps) {
      if (app.label.toLowerCase() == clean ||
          app.packageName.toLowerCase() == clean) {
        return app;
      }
    }
    for (final app in installedApps) {
      if (app.label.toLowerCase().contains(clean) ||
          app.packageName.toLowerCase().contains(clean)) {
        return app;
      }
    }
    if (clean.contains('.')) {
      return (packageName: clean, label: clean);
    }
    return null;
  }

  Future<void> setBlockerEnabled(bool enabled) async {
    await _loadFuture;
    state = state.copyWith(blockerEnabled: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, enabled);
    await _syncNativeRules();
  }

  /// Activates or ends Focus Mode, turning the UI black-and-white when enabled.
  Future<void> setFocusSessionActive(bool active) async {
    await _loadFuture;
    state = state.copyWith(
      focusSessionActive: active,
      blockerEnabled: active ? true : state.blockerEnabled,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFocusSessionActive, active);
    if (active) {
      await prefs.setBool(_kEnabled, true);
    }
    await _syncNativeRules();
  }

  /// Controls whether Focus Mode automatically switches the phone UI to Black & White.
  Future<void> setFocusBlackAndWhite(bool enabled) async {
    await _loadFuture;
    state = state.copyWith(focusBlackAndWhite: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFocusBlackAndWhite, enabled);
    await _syncNativeRules();
  }

  /// Marks an app as a "Black App": opens in full-phone Black & White automatically.
  Future<void> addBwPackage(String packageName, {String? label}) async {
    await _loadFuture;
    final next = Set<String>.from(state.bwPackages)..add(packageName);
    final nextLabels = Map<String, String>.from(state.bwLabels);
    if (label != null && label.trim().isNotEmpty) {
      nextLabels[packageName] = label.trim();
    }
    state = state.copyWith(
      blockerEnabled: true,
      bwPackages: next,
      bwLabels: nextLabels,
    );
    await _persistAll();
  }

  Future<void> removeBwPackage(String packageName) async {
    await _loadFuture;
    final next = Set<String>.from(state.bwPackages)..remove(packageName);
    state = state.copyWith(bwPackages: next);
    await _persistAll();
  }

  Future<void> toggleBwPackage(String packageName, {String? label}) async {
    await _loadFuture;
    if (state.bwPackages.contains(packageName)) {
      await removeBwPackage(packageName);
    } else {
      await addBwPackage(packageName, label: label);
    }
  }

  Future<void> setAlwaysBwSynced(bool alwaysBw) async {
    await _loadFuture;
    state = state.copyWith(alwaysBwSynced: alwaysBw);
    await _syncNativeRules();
  }

  /// Applies AI-recommended blocklist and Black-App rules in one batch.
  Future<void> applyAiRules({
    Iterable<String> blockPackages = const [],
    Iterable<String> bwPackages = const [],
    Map<String, String> labels = const {},
  }) async {
    await _loadFuture;
    final nextBlocked = Set<String>.from(state.blockedPackages)
      ..addAll(blockPackages);
    final nextBw = Set<String>.from(state.bwPackages)..addAll(bwPackages);
    final nextBlockedLabels = Map<String, String>.from(state.blockedLabels)
      ..addAll(labels);
    final nextBwLabels = Map<String, String>.from(state.bwLabels)
      ..addAll(labels);
    state = state.copyWith(
      blockerEnabled: true,
      blockedPackages: nextBlocked,
      blockedLabels: nextBlockedLabels,
      bwPackages: nextBw,
      bwLabels: nextBwLabels,
    );
    await _persistAll();
  }

  Future<void> blockPackage(String packageName, {String? label}) async {
    await _loadFuture;
    final nextPkgs = Set<String>.from(state.blockedPackages)..add(packageName);
    final nextLabels = Map<String, String>.from(state.blockedLabels);
    if (label != null && label.trim().isNotEmpty) {
      nextLabels[packageName] = label.trim();
    }
    final nextTemp = Map<String, int>.from(state.tempUnlockUntilMs)
      ..remove(packageName);

    state = state.copyWith(
      blockerEnabled: true,
      blockedPackages: nextPkgs,
      blockedLabels: nextLabels,
      tempUnlockUntilMs: nextTemp,
    );
    await _persistAll();
  }

  Future<void> unblockPackage(String packageName) async {
    await _loadFuture;
    final nextPkgs = Set<String>.from(state.blockedPackages)..remove(packageName);
    final nextTemp = Map<String, int>.from(state.tempUnlockUntilMs)
      ..remove(packageName);
    state = state.copyWith(
      blockedPackages: nextPkgs,
      tempUnlockUntilMs: nextTemp,
    );
    await _persistAll();
  }

  Future<void> toggleBlockPackage(String packageName, {String? label}) async {
    await _loadFuture;
    if (state.blockedPackages.contains(packageName)) {
      await unblockPackage(packageName);
    } else {
      await blockPackage(packageName, label: label);
    }
  }

  Future<void> grantTemporaryUnlock(
    String packageName, {
    int minutes = 10,
  }) async {
    await _loadFuture;
    final untilMs =
        DateTime.now().add(Duration(minutes: minutes)).millisecondsSinceEpoch;
    final nextTemp = Map<String, int>.from(state.tempUnlockUntilMs)
      ..[packageName] = untilMs;
    state = state.copyWith(tempUnlockUntilMs: nextTemp);
    await _persistAll();
  }

  Future<void> setGameWeekendsOnly(bool weekendsOnly) async {
    await _loadFuture;
    state = state.copyWith(gameWeekendsOnly: weekendsOnly, blockerEnabled: true);
    await _persistAll();
  }

  /// Locks Settings pages & other Home launchers so the default launcher cannot be switched away.
  Future<void> setLockLauncherSettings(bool locked) async {
    await _loadFuture;
    state = state.copyWith(
      lockLauncherSettings: locked,
      blockerEnabled: locked ? true : state.blockerEnabled,
    );
    await _persistAll();
  }

  Future<void> openAccessibilitySettings() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('openAccessibilitySettings');
    } catch (_) {}
  }

  void clearLiveBlockedEvent() {
    state = state.copyWith(clearLiveBlockedEvent: true);
  }

  Future<void> setGameDailyLimitMinutes(int minutes) async {
    await _loadFuture;
    final clamped = minutes.clamp(0, 360);
    state = state.copyWith(
      gameDailyLimitMinutes: clamped,
      blockerEnabled: true,
    );
    await _persistAll();
  }

  Future<void> registerGamePackages(Iterable<String> packageNames) async {
    await _loadFuture;
    final next = Set<String>.from(state.gamePackages)..addAll(packageNames);
    if (next.length == state.gamePackages.length) return;
    state = state.copyWith(gamePackages: next);
    await _persistAll();
  }

  Future<void> addGameSecondsUsed(int seconds) async {
    if (seconds <= 0) return;
    await _loadFuture;
    final today = _todayKey();
    final base = state.gameUsageDateKey == today ? state.gameSecondsUsedToday : 0;
    final next = base + seconds;
    state = state.copyWith(
      gameSecondsUsedToday: next,
      gameUsageDateKey: today,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kGameDateKey, today);
    await prefs.setInt(_kGameUsedSecs, next);
  }

  Future<void> resetGameTimerToday() async {
    await _loadFuture;
    final today = _todayKey();
    state = state.copyWith(
      gameSecondsUsedToday: 0,
      gameUsageDateKey: today,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kGameDateKey, today);
    await prefs.setInt(_kGameUsedSecs, 0);
  }

  Future<void> refreshNativeStatus() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isMacOS)) return;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getBlockerStatus');
      if (res != null) {
        final others = (res['otherLaunchers'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toSet();
        state = state.copyWith(
          monitorRunning: res['monitorRunning'] as bool? ?? false,
          usagePermissionGranted: res['usagePermission'] as bool? ?? false,
          overlayPermissionGranted: res['overlayPermission'] as bool? ?? false,
          accessibilityEnabled: res['accessibilityEnabled'] as bool? ?? false,
          isDefaultLauncher: res['isDefaultLauncher'] as bool? ?? false,
          otherLaunchers: others,
        );
      }
    } catch (e) {
      debugPrint('[FocusGuard] status check skipped: $e');
    }
  }

  Future<void> requestOverlayPermission() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('requestOverlayPermission');
    } catch (_) {}
  }

  Future<String?> consumePendingBlockedPackage() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isMacOS)) return null;
    try {
      return await _channel.invokeMethod<String>('consumePendingBlockedApp');
    } catch (_) {
      return null;
    }
  }

  Future<void> _persistAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, state.blockerEnabled);
    await prefs.setStringList(_kBlockedPkgs, state.blockedPackages.toList());
    await prefs.setString(_kBlockedLabels, jsonEncode(state.blockedLabels));
    await prefs.setStringList(_kBwPkgs, state.bwPackages.toList());
    await prefs.setString(_kBwLabels, jsonEncode(state.bwLabels));
    await prefs.setBool(_kGameWeekendsOnly, state.gameWeekendsOnly);
    await prefs.setInt(_kGameLimit, state.gameDailyLimitMinutes);
    await prefs.setStringList(_kGamePkgs, state.gamePackages.toList());
    await prefs.setBool(_kLockLauncherSettings, state.lockLauncherSettings);
    await prefs.setInt('fg_rules_updated_ms', DateTime.now().millisecondsSinceEpoch);
    await prefs.setString(
      _kTempUnlocks,
      jsonEncode(state.tempUnlockUntilMs),
    );
    await _syncNativeRules();
  }

  /// Applies Focus Guard rules received from Cloud Sync without overwriting cloud timestamp.
  Future<void> applyCloudSnapshot(Map<String, dynamic> remote) async {
    await _loadFuture;
    final blocked = (remote['blockedPackages'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toSet();
    final blockedLbl = Map<String, String>.from(
        remote['blockedLabels'] as Map? ?? const {});
    final bw = (remote['bwPackages'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toSet();
    final bwLbl = Map<String, String>.from(
        remote['bwLabels'] as Map? ?? const {});

    state = state.copyWith(
      blockerEnabled: remote['blockerEnabled'] as bool? ?? state.blockerEnabled,
      blockedPackages: blocked,
      blockedLabels: blockedLbl,
      bwPackages: bw,
      bwLabels: bwLbl,
      gameWeekendsOnly:
          remote['gameWeekendsOnly'] as bool? ?? state.gameWeekendsOnly,
      gameDailyLimitMinutes:
          (remote['gameDailyLimitMinutes'] as num?)?.toInt() ??
              state.gameDailyLimitMinutes,
      lockLauncherSettings:
          remote['lockLauncherSettings'] as bool? ?? state.lockLauncherSettings,
      focusBlackAndWhite:
          remote['focusBlackAndWhite'] as bool? ?? state.focusBlackAndWhite,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, state.blockerEnabled);
    await prefs.setStringList(_kBlockedPkgs, state.blockedPackages.toList());
    await prefs.setString(_kBlockedLabels, jsonEncode(state.blockedLabels));
    await prefs.setStringList(_kBwPkgs, state.bwPackages.toList());
    await prefs.setString(_kBwLabels, jsonEncode(state.bwLabels));
    await prefs.setBool(_kGameWeekendsOnly, state.gameWeekendsOnly);
    await prefs.setInt(_kGameLimit, state.gameDailyLimitMinutes);
    await prefs.setBool(_kLockLauncherSettings, state.lockLauncherSettings);
    await prefs.setBool(_kFocusBlackAndWhite, state.focusBlackAndWhite);
    await _syncNativeRules();
  }

  Future<void> _syncNativeRules() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isMacOS)) return;
    try {
      await _channel.invokeMethod('updateBlockerRules', {
        'enabled': state.blockerEnabled,
        'blockedPackages': state.blockedPackages.toList(),
        'bwPackages': state.bwPackages.toList(),
        'alwaysBw': state.alwaysBwSynced || state.isFocusMonochromeActive,
        'gamePackages':
            state.gamePackages.where((p) => !p.startsWith('smarter:')).toList(),
        'gameWeekendsOnly': state.gameWeekendsOnly,
        'gameDailyLimitMinutes': state.gameDailyLimitMinutes,
        'lockLauncherSettings': state.lockLauncherSettings,
        'tempUnlocks': state.tempUnlockUntilMs,
      });
      await refreshNativeStatus();
    } catch (e) {
      debugPrint('[FocusGuard] native rule sync skipped: $e');
    }
  }
}

final focusGuardProvider =
    NotifierProvider<FocusGuardController, FocusGuardState>(
  FocusGuardController.new,
);
