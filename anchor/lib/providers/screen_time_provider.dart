import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/focus_guard_service.dart';
import '../core/services/usage_stats_service.dart';
import '../data/local/database.dart';
import '../data/local/tables/screen_time_table.dart';
import 'database_provider.dart';

/// Syncs real Android usage stats into the local database.
///
/// This provider reads usage data from the Android UsageStatsManager
/// and populates the [ScreenTimeSessions] table. It should be called
/// before reading screen time data to ensure the DB is up to date.
///
/// Returns the number of sessions synced.
final syncUsageStatsProvider = FutureProvider<int>((ref) async {
  final dao = ref.watch(screenTimeDaoProvider);
  final usageStats = UsageStatsService();

  final hasPermission = await usageStats.hasPermission();
  if (!hasPermission) return 0;

  // Get today's usage stats from Android
  final now = DateTime.now();
  final todayStart = DateTime(now.year, now.month, now.day);
  final stats = await usageStats.getUsageStats(todayStart, now);

  if (stats.isEmpty) return 0;

  // Get existing categories and detected game packages
  final categories = await dao.getAllCategories();
  final guardGames = ref.read(focusGuardProvider).gamePackages;

  int syncedCount = 0;
  final db = ref.read(databaseProvider);

  int gameTimeSeconds = 0;

  for (final stat in stats) {
    // Skip tiny transient flashes (< 10 seconds)
    if (stat.totalTimeInForegroundMs < 10000) continue;

    // Skip OS background system daemons
    if (_isSystemApp(stat.packageName)) continue;

    // Get or infer category
    String? category = categories[stat.packageName];
    final looksLikeGame = guardGames.contains(stat.packageName) ||
        FocusGuardController.looksLikeGame(stat.packageName);
    if (category == null) {
      category = looksLikeGame ? 'Game' : getDefaultCategory(stat.packageName);
      // Save inferred category for next time
      await dao.setAppCategory(stat.packageName, category);
    } else if (looksLikeGame && category != 'Game') {
      category = 'Game';
      await dao.setAppCategory(stat.packageName, 'Game');
    }

    if (category == 'Game') {
      gameTimeSeconds += stat.totalTimeInForegroundMs ~/ 1000;
    }

    // Create a session record
    final sessionId = 'st_${stat.packageName}_${todayStart.millisecondsSinceEpoch}';

    // Check if we already have a session for this app today
    final existing = await (db.select(db.screenTimeSessions)
          ..where((s) => s.id.equals(sessionId)))
        .getSingleOrNull();

    if (existing != null) {
      // Update existing session with new duration
      await (db.update(db.screenTimeSessions)
            ..where((s) => s.id.equals(sessionId)))
          .write(ScreenTimeSessionsCompanion(
        durationSeconds: Value(stat.totalTimeInForegroundMs ~/ 1000),
        endTime: Value(stat.lastTimeUsed ?? now),
      ));
    } else {
      // Insert new session
      await db.into(db.screenTimeSessions).insert(
        ScreenTimeSessionsCompanion(
          id: Value(sessionId),
          date: Value(todayStart),
          appName: Value(stat.effectiveName),
          category: Value(category),
          startTime: Value(todayStart),
          endTime: Value(stat.lastTimeUsed ?? now),
          durationSeconds: Value(stat.totalTimeInForegroundMs ~/ 1000),
        ),
        mode: InsertMode.insertOrReplace,
      );
      syncedCount++;
    }
  }

  if (gameTimeSeconds > 0) {
    final progressDao = ref.read(progressDaoProvider);
    await progressDao.recordValue('dim_game_sessions', todayStart, gameTimeSeconds / 3600.0);
  }

  return syncedCount;
});

/// Today's total screen time in minutes.
///
/// This provider first syncs usage stats from Android, then reads
/// the total from the local database.
final todayScreenTimeProvider = FutureProvider<int>((ref) async {
  // Sync first, then read
  await ref.watch(syncUsageStatsProvider.future);
  final dao = ref.watch(screenTimeDaoProvider);
  return dao.getTodayTotalMinutes();
});

/// Today's screen time by category.
///
/// This provider first syncs usage stats from Android, then reads
/// category breakdown from the local database.
final screenTimeByCategoryProvider = FutureProvider<Map<String, int>>((ref) async {
  // Sync first, then read
  await ref.watch(syncUsageStatsProvider.future);
  final dao = ref.watch(screenTimeDaoProvider);
  return dao.getTodayCategoryMinutes();
});

/// Today's total game time in minutes (including BGMI, CODM, Free Fire, and detected Android games).
final todayGameMinutesProvider = FutureProvider<int>((ref) async {
  await ref.watch(syncUsageStatsProvider.future);
  final rawStats = await ref.watch(rawUsageStatsProvider.future);
  final guardGames = ref.watch(focusGuardProvider.select((g) => g.gamePackages));
  int gameMs = 0;
  for (final s in rawStats) {
    if (guardGames.contains(s.packageName) ||
        getDefaultCategory(s.packageName) == 'Game' ||
        FocusGuardController.looksLikeGame(s.packageName)) {
      gameMs += s.totalTimeInForegroundMs;
    }
  }
  return gameMs ~/ 60000;
});

/// Today's BGMI (`com.pubg.imobile`) screen time in minutes.
final todayBgmiMinutesProvider = FutureProvider<int>((ref) async {
  final rawStats = await ref.watch(rawUsageStatsProvider.future);
  int bgmiMs = 0;
  for (final s in rawStats) {
    if (s.packageName == 'com.pubg.imobile' ||
        s.packageName == 'com.pubg.krmobile' ||
        s.packageName == 'com.tencent.ig' ||
        s.packageName.toLowerCase().contains('pubg') ||
        s.packageName.toLowerCase().contains('bgmi')) {
      bgmiMs += s.totalTimeInForegroundMs;
    }
  }
  return bgmiMs ~/ 60000;
});

/// Weekly screen time totals by day.
final weeklyScreenTimeProvider = FutureProvider<Map<DateTime, int>>((ref) async {
  final dao = ref.watch(screenTimeDaoProvider);
  return dao.getWeeklyMinutes();
});

/// Raw usage stats from Android (for advanced use cases).
/// Returns a list of app usage stats without syncing to the database.
final rawUsageStatsProvider = FutureProvider<List<AppUsageStat>>((ref) async {
  final usageStats = UsageStatsService();
  final hasPermission = await usageStats.hasPermission();
  if (!hasPermission) return [];

  final now = DateTime.now();
  final todayStart = DateTime(now.year, now.month, now.day);
  return usageStats.getUsageStats(todayStart, now);
});

/// Whether usage stats permission is granted.
final usageStatsEnabledProvider = FutureProvider<bool>((ref) async {
  final usageStats = UsageStatsService();
  return usageStats.hasPermission();
});

/// Live macOS Screen Time source & Full Disk Access state.
final macScreenTimeInfoProvider = FutureProvider<MacScreenTimeInfo>((ref) async {
  return UsageStatsService().getMacScreenTimeInfo();
});

/// Check if a package is a system app that should be excluded.
bool _isSystemApp(String packageName) {
  final systemPrefixes = [
    'android',
    'com.android.systemui',
    'com.android.launcher',
    'com.google.android.gms',
    'com.google.android.googlequicksearchbox',
    'com.google.android.inputmethod',
    'com.samsung.android',
    'com.miui',
    'com.huawei',
    'com.oneplus',
    'com.oppo',
    'com.vivo',
    'com.coloros',
    'com.funtouch',
    'com.realme',
    'com.asus',
    'com.sony',
    'com.lge',
    'com.motorola',
    'com.google.android.packageinstaller',
    'com.google.android.permissioncontroller',
    'com.google.android.ext.services',
    'com.google.android.cellbroadcastreceiver',
    'com.google.android.providers.settings',
    'com.android.providers',
    'com.android.printspooler',
    'com.android.captiveportallogin',
    'com.android.shell',
    'com.android.nfc',
    'com.android.bluetooth',
    'com.android.traceur',
    'com.android.wallpaper',
    'com.android.keychain',
    'com.android.defcontainer',
    'com.android.packageinstaller',
    // macOS background UI daemons (not user apps)
    'com.apple.loginwindow',
    'com.apple.dock',
    'com.apple.controlcenter',
    'com.apple.notificationcenterui',
    'com.apple.WindowManager',
    'com.apple.SecurityAgent',
    'com.apple.Spotlight',
  ];

  for (final prefix in systemPrefixes) {
    if (packageName == prefix || packageName.startsWith('$prefix.')) {
      return true;
    }
  }
  return false;
}
