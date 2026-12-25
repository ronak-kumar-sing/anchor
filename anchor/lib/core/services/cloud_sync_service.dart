import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../data/local/database.dart';
import '../../data/local/local_ai_service.dart';
import '../../data/remote/gemini_api.dart';
import '../../modules/smarterphone/smarterphone_models.dart';
import '../../providers/api_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/journey_config_provider.dart';
import '../../providers/placement_provider.dart';
import '../../providers/progress_provider.dart';
import '../../providers/screen_time_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/sync_provider.dart';
import '../../providers/task_provider.dart';
import '../constants/env_config.dart';
import 'focus_guard_service.dart';
import 'sync_ledger.dart';

const String kDefaultCloudBackendUrl = 'https://anchor-cloud-backend.vercel.app';
/// Sync keys must be at least this long. The key is the only thing that
/// protects the synced workspace, so short keys are refused.
const int kMinSyncKeyLength = 16;

/// SHA-256 of the old built-in key that was published in this public repo.
/// It is refused so that nobody can read the workspace with it.
const String _kLeakedSyncKeyHash =
    'b0f25f00b1775c9e7062575fb568256bc376e80f5c484bc3df00e3d1ba4c8240';

bool isLeakedSyncKey(String key) =>
    sha256.convert(utf8.encode(key.trim())).toString() == _kLeakedSyncKeyHash;

/// Makes a new random sync key (32 random bytes, URL-safe base64).
String generateSyncKey() {
  final rnd = Random.secure();
  final bytes = List<int>.generate(32, (_) => rnd.nextInt(256));
  return base64Url.encode(bytes).replaceAll('=', '');
}

@immutable
class SyncedDeviceInfo {
  final String id;
  final String name;
  final String platform;
  final String lastSeenIso;

  const SyncedDeviceInfo({
    required this.id,
    required this.name,
    required this.platform,
    required this.lastSeenIso,
  });

  factory SyncedDeviceInfo.fromJson(Map<String, dynamic> json) {
    return SyncedDeviceInfo(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Device',
      platform: json['platform'] as String? ?? 'unknown',
      lastSeenIso: json['lastSeenIso'] as String? ?? '',
    );
  }
}

@immutable
class SyncedPhoneStats {
  final int todayScreenTimeMinutes;
  final int todayBgmiMinutes;
  final int todayGameMinutes;
  final String deviceName;
  final String syncedAtIso;

  const SyncedPhoneStats({
    this.todayScreenTimeMinutes = 0,
    this.todayBgmiMinutes = 0,
    this.todayGameMinutes = 0,
    this.deviceName = 'Android Phone',
    this.syncedAtIso = '',
  });

  factory SyncedPhoneStats.fromJson(Map<String, dynamic> json) {
    return SyncedPhoneStats(
      todayScreenTimeMinutes:
          (json['todayScreenTimeMinutes'] as num?)?.toInt() ?? 0,
      todayBgmiMinutes: (json['todayBgmiMinutes'] as num?)?.toInt() ?? 0,
      todayGameMinutes: (json['todayGameMinutes'] as num?)?.toInt() ?? 0,
      deviceName: json['deviceName'] as String? ?? 'Android Phone',
      syncedAtIso: json['syncedAtIso'] as String? ?? '',
    );
  }
}

@immutable
class CloudSyncState {
  final String backendUrl;
  final String syncKey;
  final bool autoSyncEnabled;
  final bool syncing;
  final bool connected;
  final String storageBackend;
  final DateTime? lastSyncedAt;
  final String? lastError;
  final int syncedTasksCount;
  final int syncedJournalCount;
  final List<SyncedDeviceInfo> connectedDevices;
  final SyncedPhoneStats? remotePhoneStats;

  const CloudSyncState({
    this.backendUrl = kDefaultCloudBackendUrl,
    this.syncKey = '',
    this.autoSyncEnabled = false,
    this.syncing = false,
    this.connected = false,
    this.storageBackend = 'vercel-blob',
    this.lastSyncedAt,
    this.lastError,
    this.syncedTasksCount = 0,
    this.syncedJournalCount = 0,
    this.connectedDevices = const [],
    this.remotePhoneStats,
  });

  CloudSyncState copyWith({
    String? backendUrl,
    String? syncKey,
    bool? autoSyncEnabled,
    bool? syncing,
    bool? connected,
    String? storageBackend,
    DateTime? lastSyncedAt,
    String? lastError,
    bool clearError = false,
    int? syncedTasksCount,
    int? syncedJournalCount,
    List<SyncedDeviceInfo>? connectedDevices,
    SyncedPhoneStats? remotePhoneStats,
  }) {
    return CloudSyncState(
      backendUrl: backendUrl ?? this.backendUrl,
      syncKey: syncKey ?? this.syncKey,
      autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
      syncing: syncing ?? this.syncing,
      connected: connected ?? this.connected,
      storageBackend: storageBackend ?? this.storageBackend,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      lastError: clearError ? null : (lastError ?? this.lastError),
      syncedTasksCount: syncedTasksCount ?? this.syncedTasksCount,
      syncedJournalCount: syncedJournalCount ?? this.syncedJournalCount,
      connectedDevices: connectedDevices ?? this.connectedDevices,
      remotePhoneStats: remotePhoneStats ?? this.remotePhoneStats,
    );
  }
}

/// Full bidirectional encrypted cloud sync engine for Android Phone <-> MacBook:
/// syncs Tasks, Journal/Streaks, Progress, Placements, Focus Guard + Black Apps,
/// SmarterPhone preferences, Phone Screen/BGMI telemetry, AND all API keys/configs.
class CloudSyncController extends Notifier<CloudSyncState> {
  static const _kBackendUrl = 'anchor_cloud_backend_url';
  static const _kSyncKey = 'anchor_cloud_sync_key';
  static const _kAutoSync = 'anchor_cloud_auto_sync';
  static const _kDeviceId = 'anchor_cloud_device_id';
  static const _kApiUpdatedMs = 'anchor_api_config_updated_ms';
  static const _kFgUpdatedMs = 'fg_rules_updated_ms';
  static const _kSpUpdatedMs = 'sp_updated_ms';

  Timer? _autoTimer;
  late Future<void> _loadFuture;

  @override
  CloudSyncState build() {
    ref.onDispose(() => _autoTimer?.cancel());
    _loadFuture = _init();
    return const CloudSyncState();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final envUrl = EnvConfig.get('ANCHOR_CLOUD_URL')?.trim() ?? '';
    final envKey = EnvConfig.get('ANCHOR_SYNC_KEY')?.trim() ?? '';

    final backendUrl = prefs.getString(_kBackendUrl)?.trim().isNotEmpty == true
        ? prefs.getString(_kBackendUrl)!.trim()
        : (envUrl.isNotEmpty ? envUrl : kDefaultCloudBackendUrl);
    var syncKey = prefs.getString(_kSyncKey)?.trim().isNotEmpty == true
        ? prefs.getString(_kSyncKey)!.trim()
        : envKey;
    // No key yet, a key that is too short, or the old published default:
    // make a private random key
    // for this install. Copy it to your other device in Settings > Cloud Sync.
    if (syncKey.length < kMinSyncKeyLength || isLeakedSyncKey(syncKey)) {
      syncKey = generateSyncKey();
      await prefs.setString(_kSyncKey, syncKey);
    }
    // Off until the user asks for it: nothing leaves the device by itself.
    final autoEnabled = prefs.getBool(_kAutoSync) ?? false;

    state = state.copyWith(
      backendUrl: backendUrl,
      syncKey: syncKey,
      autoSyncEnabled: autoEnabled,
    );

    _restartTimer();
  }

  void _restartTimer() {
    _autoTimer?.cancel();
    if (state.autoSyncEnabled) {
      _autoTimer = Timer.periodic(const Duration(seconds: 60), (_) {
        syncNow(silent: true);
      });
    }
  }

  /// Saves the cloud sync settings. Returns false when the key was refused.
  Future<bool> updateConfig({
    String? backendUrl,
    String? syncKey,
    bool? autoSyncEnabled,
  }) async {
    await _loadFuture;
    final prefs = await SharedPreferences.getInstance();
    // An empty URL field keeps the saved URL instead of wiping it.
    final givenUrl = backendUrl?.trim() ?? '';
    final nextUrl = givenUrl.isEmpty ? state.backendUrl.trim() : givenUrl;
    final requestedKey = (syncKey ?? state.syncKey).trim();
    String? keyError;
    if (isLeakedSyncKey(requestedKey)) {
      keyError =
          'That sync key was public. Tap "New key" and copy it to your other device.';
    } else if (requestedKey.length < kMinSyncKeyLength) {
      keyError = 'Sync key must be at least $kMinSyncKeyLength characters.';
    }
    // Refuse a bad key but still save the URL and auto-sync changes.
    final nextKey = keyError == null ? requestedKey : state.syncKey;
    final nextAuto = autoSyncEnabled ?? state.autoSyncEnabled;
    // Deletions recorded for one workspace must not be sent to another.
    if (nextKey != state.syncKey || nextUrl != state.backendUrl.trim()) {
      await SyncLedger(ref.read(databaseProvider)).clear();
    }

    await prefs.setString(_kBackendUrl, nextUrl);
    await prefs.setString(_kSyncKey, nextKey);
    await prefs.setBool(_kAutoSync, nextAuto);

    state = state.copyWith(
      backendUrl: nextUrl.isEmpty ? kDefaultCloudBackendUrl : nextUrl,
      syncKey: nextKey,
      autoSyncEnabled: nextAuto,
      lastError: keyError,
      clearError: keyError == null,
    );
    _restartTimer();
    return keyError == null;
  }

  Future<void> markApiConfigUpdated() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kApiUpdatedMs, DateTime.now().millisecondsSinceEpoch);
  }

  Future<String> _getOrCreateDeviceId(SharedPreferences prefs) async {
    final existing = prefs.getString(_kDeviceId);
    if (existing != null && existing.isNotEmpty) return existing;
    final created = const Uuid().v4();
    await prefs.setString(_kDeviceId, created);
    return created;
  }

  static String _currentPlatformName() {
    if (kIsWeb) return 'web';
    return Platform.operatingSystem;
  }

  static String _currentDeviceLabel() {
    if (kIsWeb) return 'Web Browser';
    if (Platform.isMacOS) return 'MacBook';
    if (Platform.isAndroid) return 'Android Phone';
    return Platform.operatingSystem;
  }

  /// Local records in the shape the sync backend stores them.
  Future<Map<String, List<Map<String, dynamic>>>> _exportRecords(
    AnchorDatabase db,
  ) async {
    // Tasks
    final localTasks = await db.select(db.tasks).get();
    final tasksJson = localTasks
        .map((t) => {
              'id': t.id,
              'title': t.title,
              'description': t.description,
              'dueDateIso': t.dueDate?.toIso8601String(),
              'priority': t.priority,
              'label': t.label,
              'projectName': t.projectName,
              'todoistProjectId': t.todoistProjectId,
              'parentId': t.parentId,
              'todoistParentId': t.todoistParentId,
              'sortOrder': t.sortOrder,
              'isCompleted': t.isCompleted,
              'completedAtIso': t.completedAt?.toIso8601String(),
              'createdAtIso': t.createdAt.toIso8601String(),
              'isRecurring': t.isRecurring,
              'recurringSchedule': t.recurringSchedule,
              'source': t.source,
              'todoistId': t.todoistId,
              'updatedAtMs': (t.completedAt ?? t.createdAt).millisecondsSinceEpoch,
            })
        .toList();

    // Journal / streak check-ins
    final localJournal = await db.select(db.journalEntries).get();
    final journalJson = localJournal
        .map((j) => {
              'id': j.id,
              'dateKey':
                  '${j.date.year}-${j.date.month.toString().padLeft(2, '0')}-${j.date.day.toString().padLeft(2, '0')}',
              'dateIso': j.date.toIso8601String(),
              'sleepRating': j.sleepRating,
              'energyRating': j.energyRating,
              'focusRating': j.focusRating,
              'moodRating': j.moodRating,
              'reflection': j.reflection,
              'moodNote': j.moodNote,
              'dailyIntention': j.dailyIntention,
              'endOfDayNote': j.endOfDayNote,
              'tasksCompleted': j.tasksCompleted,
              'createdAtIso': j.createdAt.toIso8601String(),
              // Check-ins have no edit time; the ledger sets one on changes.
              'updatedAtMs': 0,
            })
        .toList();

    // Progress dimensions & values
    final localDims = await db.select(db.progressDimensions).get();
    final dimsJson = localDims
        .map((d) => {
              'id': d.id,
              'name': d.name,
              'weeklyTarget': d.weeklyTarget,
              'unit': d.unit,
              'isAutomatic': d.isAutomatic,
              'colorHex': d.colorHex,
              'sortOrder': d.sortOrder,
              'createdAtIso': d.createdAt.toIso8601String(),
              // A new install seeds default dimensions, which must not
              // override the ones already in the workspace.
              'updatedAtMs': 0,
            })
        .toList();

    final localValues = await db.select(db.progressValues).get();
    final valuesJson = localValues
        .map((v) => {
              'id': v.id,
              'dimensionId': v.dimensionId,
              'dateIso': v.date.toIso8601String(),
              'value': v.value,
              'updatedAtMs': v.date.millisecondsSinceEpoch,
            })
        .toList();

    // Placements
    final localPlacements = await db.select(db.placements).get();
    final placementsJson = localPlacements
        .map((p) => {
              'id': p.id,
              'company': p.company,
              'role': p.role,
              'status': p.status,
              'appliedDateIso': p.appliedDate.toIso8601String(),
              'nextStep': p.nextStep,
              'nextStepDateIso': p.nextStepDate?.toIso8601String(),
              'notes': p.notes,
              'updatedAtMs': p.appliedDate.millisecondsSinceEpoch,
            })
        .toList();

    return {
      'tasks': tasksJson,
      'journal': journalJson,
      'progressDimensions': dimsJson,
      'progressValues': valuesJson,
      'placements': placementsJson,
    };
  }

  static Map<String, Map<String, Map<String, dynamic>>> _byId(
    Map<String, List<Map<String, dynamic>>> records,
  ) =>
      {
        for (final MapEntry(key: name, value: list) in records.entries)
          name: {for (final record in list) record['id'] as String: record},
      };

  Future<void> _deleteLocal(
    AnchorDatabase db,
    String collection,
    String id,
  ) async {
    switch (collection) {
      case 'tasks':
        await (db.delete(db.tasks)..where((t) => t.id.equals(id))).go();
      case 'placements':
        await (db.delete(db.placements)..where((p) => p.id.equals(id))).go();
      case 'progressDimensions':
        await (db.delete(db.progressDimensions)..where((d) => d.id.equals(id)))
            .go();
      case 'progressValues':
        await (db.delete(db.progressValues)..where((v) => v.id.equals(id))).go();
    }
  }

  /// Pushes local state + merges with live Vercel Blob cloud state, then applies
  /// any newer tasks, check-ins, Focus rules, and API keys back into local Drift/prefs.
  Future<bool> syncNow({bool silent = false}) async {
    await _loadFuture;
    // Silent syncs are the automatic ones, so they follow the auto-sync switch.
    if (silent && !state.autoSyncEnabled) return false;
    if (state.syncing) return false;
    final cleanUrl = state.backendUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final cleanKey = state.syncKey.trim();
    if (cleanUrl.isEmpty ||
        cleanKey.length < kMinSyncKeyLength ||
        isLeakedSyncKey(cleanKey)) {
      if (!silent) {
        state = state.copyWith(
          connected: false,
          lastError:
              'Enter backend URL and a private Sync Key (>= $kMinSyncKeyLength chars).',
        );
      }
      return false;
    }

    state = state.copyWith(syncing: true, clearError: true);

    try {
      final prefs = await SharedPreferences.getInstance();
      final deviceId = await _getOrCreateDeviceId(prefs);
      final db = ref.read(databaseProvider);
      final settings = await ref.read(settingsDaoProvider).getSettings();

      // 1-4. Export synced records, noting what was edited or deleted here
      final ledger = SyncLedger(db);
      final records = await _exportRecords(db);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final deletions = <String, Map<String, int>>{};
      for (final MapEntry(key: name, value: list) in records.entries) {
        final deleted = await ledger.stamp(name, list, nowMs: nowMs);
        if (deleted.isNotEmpty) deletions[name] = deleted;
      }

      // 5. Export API keys & configuration
      final apiUpdatedMs = prefs.getInt(_kApiUpdatedMs) ?? 0;
      final apiConfig = <String, dynamic>{
        'todoistApiToken': settings.todoistApiToken ?? '',
        'geminiApiKey': settings.geminiApiKey ?? '',
        'geminiModel': GeminiApi.normalizeModel(settings.geminiModel),
        'weatherCity': settings.weatherCity ?? '',
        'weatherLat': settings.weatherLat,
        'weatherLon': settings.weatherLon,
        'newsCategory': settings.newsCategory,
        'independenceLabel': settings.independenceLabel ?? '',
        'independenceDate': settings.independenceDate?.toIso8601String(),
        'independenceStartDate': settings.independenceStartDate?.toIso8601String(),
        'distractionLimitMinutes': settings.distractionLimitMinutes,
        'userName': settings.userName ?? '',
        'whatsappDigestEnabled': settings.whatsappDigestEnabled,
        // Empty when never set, so a default does not override another device.
        'ollamaUrl': prefs.getString(LocalAiService.ollamaUrlPrefsKey) ?? '',
        'ollamaModel': prefs.getString(LocalAiService.ollamaModelPrefsKey) ?? '',
        'aiMode': prefs.getString(LocalAiService.modePrefsKey) ?? '',
        'mcpExternalUrl': prefs.getString('mcp_external_url') ?? '',
        'appUpdateManifestUrl': prefs.getString('app_update_manifest_url') ?? '',
        'updatedAtMs': apiUpdatedMs,
      };

      // 6. Focus Guard & SmarterPhone states
      final guard = ref.read(focusGuardProvider);
      final sp = ref.read(smarterPhoneProvider);
      final fgUpdatedMs = prefs.getInt(_kFgUpdatedMs) ?? 0;
      final spUpdatedMs = prefs.getInt(_kSpUpdatedMs) ?? 0;

      final focusGuardJson = {
        'blockerEnabled': guard.blockerEnabled,
        'blockedPackages': guard.blockedPackages.toList(),
        'blockedLabels': guard.blockedLabels,
        'bwPackages': guard.bwPackages.toList(),
        'bwLabels': guard.bwLabels,
        'gameWeekendsOnly': guard.gameWeekendsOnly,
        'gameDailyLimitMinutes': guard.gameDailyLimitMinutes,
        'lockLauncherSettings': guard.lockLauncherSettings,
        'focusBlackAndWhite': guard.focusBlackAndWhite,
        'updatedAtMs': fgUpdatedMs,
      };

      final smarterPhoneJson = {
        'colorwayId': sp.colorwayId,
        'polarity': sp.polarity,
        'followSun': sp.followSun,
        'tintLevel': sp.tintLevel,
        'contrastLevel': sp.contrastLevel,
        'noColorMode': sp.noColorMode,
        'retroModeEnabled': sp.retroModeEnabled,
        'worldClockCity': sp.worldClockCity,
        'worldClockOffsetMinutes': sp.worldClockOffsetMinutes,
        'checklist': sp.checklist.map((e) => e.toJson()).toList(),
        'notes': sp.notes.map((e) => e.toJson()).toList(),
        'updatedAtMs': spUpdatedMs,
      };

      // 7. On Android, also upload today's phone Screen Time + BGMI telemetry for MacBook
      Map<String, dynamic>? phoneStatsJson;
      if (!kIsWeb && Platform.isAndroid) {
        final st = ref.read(todayScreenTimeProvider).valueOrNull ?? 0;
        final bgmi = ref.read(todayBgmiMinutesProvider).valueOrNull ?? 0;
        final games = ref.read(todayGameMinutesProvider).valueOrNull ?? 0;
        phoneStatsJson = {
          'todayScreenTimeMinutes': st,
          'todayBgmiMinutes': bgmi,
          'todayGameMinutes': games,
          'deviceName': 'Android Phone',
          'syncedAtIso': DateTime.now().toIso8601String(),
          'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
        };
      }

      // 8. POST & merge with Vercel cloud backend
      final resp = await http
          .post(
            Uri.parse('$cleanUrl/api/sync'),
            headers: {
              'Content-Type': 'application/json',
              'x-anchor-sync-key': cleanKey,
            },
            body: jsonEncode({
              'deviceId': deviceId,
              'deviceName': _currentDeviceLabel(),
              'platform': _currentPlatformName(),
              'payload': {
                'apiConfig': apiConfig,
                ...records,
                'deletions': deletions,
                'focusGuard': focusGuardJson,
                'smarterPhone': smarterPhoneJson,
                'phoneStats': ?phoneStatsJson,
              },
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        state = state.copyWith(
          syncing: false,
          connected: false,
          lastError: 'HTTP ${resp.statusCode}: ${resp.body}',
        );
        return false;
      }

      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final workspace = decoded['workspace'] as Map<String, dynamic>? ?? const {};
      final storageType = decoded['storage'] as String? ?? 'vercel-blob';

      // 9. Apply merged API keys & settings locally
      final remoteApi =
          workspace['apiConfig'] as Map<String, dynamic>? ?? const {};
      await _applyRemoteApiConfig(prefs, settings, remoteApi);

      // Records edited while the request was in flight are left alone and go up
      // next time.
      final sent = _byId(records);
      final current = _byId(await _exportRecords(db));
      bool editedMeanwhile(String name, String id) {
        final before = sent[name]?[id];
        final after = current[name]?[id];
        if (before == null || after == null) return before != after;
        return SyncLedger.hashOf(before) != SyncLedger.hashOf(after);
      }

      // Delete what was deleted on another device
      final remoteDeletions =
          workspace['deletions'] as Map<String, dynamic>? ?? const {};
      for (final name in kDeletableCollections) {
        final known = await ledger.entries(name);
        final gone =
            remoteDeletions[name] as Map<String, dynamic>? ?? const {};
        for (final MapEntry(key: id, value: at) in gone.entries) {
          final deletedAt = (at as num).toInt();
          final entry = known[id];
          final editedSince = entry != null &&
              !entry.deleted &&
              entry.updatedAtMs > deletedAt;
          if (editedSince || editedMeanwhile(name, id)) continue;
          await _deleteLocal(db, name, id);
          await ledger.rememberDeleted(name, id, deletedAt);
        }
      }

      final applied = <(String, String, int)>[];
      Future<List<Map<String, dynamic>>> incoming(String name) async {
        final known = await ledger.entries(name);
        return (workspace[name] as List<dynamic>? ?? const [])
            .cast<Map<String, dynamic>>()
            .where((record) {
          final id = record['id'] as String? ?? '';
          if (id.isEmpty || editedMeanwhile(name, id)) return false;
          final ms = (record['updatedAtMs'] as num?)?.toInt() ?? 0;
          // Deleted here, and the server's copy is no newer than that.
          final entry = known[id];
          if (entry != null && entry.deleted && entry.updatedAtMs >= ms) {
            return false;
          }
          applied.add((name, id, ms));
          return true;
        }).toList();
      }

      // 10. Apply merged Tasks
      final remoteTasks = await incoming('tasks');
      final taskDao = ref.read(taskDaoProvider);
      for (final rt in remoteTasks) {
        final id = rt['id'] as String? ?? '';
        final title = rt['title'] as String? ?? '';
        if (id.isEmpty || title.isEmpty) continue;
        await taskDao.upsertTask(TasksCompanion(
          id: Value(id),
          title: Value(title),
          description: Value(rt['description'] as String?),
          dueDate: Value(rt['dueDateIso'] != null
              ? DateTime.tryParse(rt['dueDateIso'] as String)
              : null),
          priority: Value((rt['priority'] as num?)?.toInt() ?? 4),
          label: Value(rt['label'] as String?),
          projectName: Value(rt['projectName'] as String?),
          todoistProjectId: Value(rt['todoistProjectId'] as String?),
          parentId: Value(rt['parentId'] as String?),
          todoistParentId: Value(rt['todoistParentId'] as String?),
          sortOrder: Value((rt['sortOrder'] as num?)?.toInt() ?? 0),
          isCompleted: Value(rt['isCompleted'] as bool? ?? false),
          completedAt: Value(rt['completedAtIso'] != null
              ? DateTime.tryParse(rt['completedAtIso'] as String)
              : null),
          createdAt: Value(rt['createdAtIso'] != null
              ? (DateTime.tryParse(rt['createdAtIso'] as String) ?? DateTime.now())
              : DateTime.now()),
          isRecurring: Value(rt['isRecurring'] as bool? ?? false),
          recurringSchedule: Value(rt['recurringSchedule'] as String?),
          source: Value(rt['source'] as String? ?? 'local'),
          todoistId: Value(rt['todoistId'] as String?),
        ));
      }

      // 11. Apply merged Journal entries
      final remoteJournal = await incoming('journal');
      final journalDao = ref.read(journalDaoProvider);
      for (final rj in remoteJournal) {
        final id = rj['id'] as String? ?? '';
        final dt = rj['dateIso'] != null
            ? DateTime.tryParse(rj['dateIso'] as String)
            : null;
        if (id.isEmpty || dt == null) continue;
        await journalDao.upsertEntry(JournalEntriesCompanion(
          id: Value(id),
          date: Value(dt),
          sleepRating: Value((rj['sleepRating'] as num?)?.toInt()),
          energyRating: Value((rj['energyRating'] as num?)?.toInt()),
          focusRating: Value((rj['focusRating'] as num?)?.toInt()),
          moodRating: Value((rj['moodRating'] as num?)?.toInt()),
          reflection: Value(rj['reflection'] as String?),
          moodNote: Value(rj['moodNote'] as String?),
          dailyIntention: Value(rj['dailyIntention'] as String?),
          endOfDayNote: Value(rj['endOfDayNote'] as String?),
          tasksCompleted: Value((rj['tasksCompleted'] as num?)?.toInt() ?? 0),
          createdAt: Value(rj['createdAtIso'] != null
              ? (DateTime.tryParse(rj['createdAtIso'] as String) ?? DateTime.now())
              : DateTime.now()),
        ));
      }

      // 12. Apply Progress dimensions & values
      final progressDao = ref.read(progressDaoProvider);
      final remoteDims = await incoming('progressDimensions');
      for (final rd in remoteDims) {
        final id = rd['id'] as String? ?? '';
        final name = rd['name'] as String? ?? '';
        if (id.isEmpty || name.isEmpty) continue;
        await progressDao.upsertDimension(ProgressDimensionsCompanion(
          id: Value(id),
          name: Value(name),
          weeklyTarget: Value((rd['weeklyTarget'] as num?)?.toDouble() ?? 0.0),
          unit: Value(rd['unit'] as String? ?? 'count'),
          isAutomatic: Value(rd['isAutomatic'] as bool? ?? false),
          colorHex: Value(rd['colorHex'] as String? ?? '#C6F52C'),
          sortOrder: Value((rd['sortOrder'] as num?)?.toInt() ?? 0),
        ));
      }
      final remoteVals = await incoming('progressValues');
      for (final rv in remoteVals) {
        final dimId = rv['dimensionId'] as String? ?? '';
        final dt = rv['dateIso'] != null
            ? DateTime.tryParse(rv['dateIso'] as String)
            : null;
        if (dimId.isEmpty || dt == null) continue;
        await progressDao.recordValue(
          dimId,
          dt,
          (rv['value'] as num?)?.toDouble() ?? 0.0,
        );
      }

      // 13. Apply Placements
      final placementDao = ref.read(placementDaoProvider);
      final remotePlacements = await incoming('placements');
      for (final rp in remotePlacements) {
        final id = rp['id'] as String? ?? '';
        final company = rp['company'] as String? ?? '';
        final role = rp['role'] as String? ?? '';
        if (id.isEmpty || company.isEmpty) continue;
        await placementDao.insertApplication(PlacementApplication(
          id: id,
          company: company,
          role: role,
          status: rp['status'] as String? ?? 'applied',
          appliedDate: rp['appliedDateIso'] != null
              ? (DateTime.tryParse(rp['appliedDateIso'] as String) ?? DateTime.now())
              : DateTime.now(),
          nextStep: rp['nextStep'] as String?,
          nextStepDate: rp['nextStepDateIso'] != null
              ? DateTime.tryParse(rp['nextStepDateIso'] as String)
              : null,
          notes: rp['notes'] as String?,
        ));
      }

      // Remember what was just applied, so it does not look like a local edit
      final after = _byId(await _exportRecords(db));
      for (final (name, id, ms) in applied) {
        final record = after[name]?[id];
        if (record != null) await ledger.remember(name, record, ms);
      }

      // 14. Apply newer Focus Guard & SmarterPhone preferences
      final remoteFg =
          workspace['focusGuard'] as Map<String, dynamic>? ?? const {};
      final remoteFgTs = (remoteFg['updatedAtMs'] as num?)?.toInt() ?? 0;
      if (remoteFgTs > fgUpdatedMs && remoteFg.isNotEmpty) {
        await ref.read(focusGuardProvider.notifier).applyCloudSnapshot(remoteFg);
        await prefs.setInt(_kFgUpdatedMs, remoteFgTs);
      }

      final remoteSp =
          workspace['smarterPhone'] as Map<String, dynamic>? ?? const {};
      final remoteSpTs = (remoteSp['updatedAtMs'] as num?)?.toInt() ?? 0;
      if (remoteSpTs > spUpdatedMs && remoteSp.isNotEmpty) {
        await ref.read(smarterPhoneProvider.notifier).applyCloudSnapshot(remoteSp);
        await prefs.setInt(_kSpUpdatedMs, remoteSpTs);
      }

      final remotePhoneMap =
          workspace['phoneStats'] as Map<String, dynamic>? ?? const {};
      final parsedPhoneStats = remotePhoneMap.isNotEmpty
          ? SyncedPhoneStats.fromJson(remotePhoneMap)
          : state.remotePhoneStats;

      final devices = (workspace['devices'] as List<dynamic>? ?? const [])
          .map((e) => SyncedDeviceInfo.fromJson(e as Map<String, dynamic>))
          .toList();

      // Invalidate reactive UI providers so Phone & Mac update immediately
      ref.invalidate(activeTasksProvider);
      ref.invalidate(topTasksProvider);
      ref.invalidate(tasksDueTodayProvider);
      ref.invalidate(completedTasksProvider);
      ref.invalidate(settingsProvider);
      ref.invalidate(journeyConfigProvider);
      ref.invalidate(streakDaysProvider);
      ref.invalidate(currentStreakProvider);
      ref.invalidate(progressDimensionsProvider);
      ref.invalidate(weeklyProgressProvider);
      ref.invalidate(placementProvider);

      state = state.copyWith(
        syncing: false,
        connected: true,
        storageBackend: storageType,
        lastSyncedAt: DateTime.now(),
        syncedTasksCount: remoteTasks.length,
        syncedJournalCount: remoteJournal.length,
        connectedDevices: devices,
        remotePhoneStats: parsedPhoneStats,
        clearError: true,
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        syncing: false,
        connected: false,
        lastError: e.toString(),
      );
      return false;
    }
  }

  Future<void> _applyRemoteApiConfig(
    SharedPreferences prefs,
    AppSetting current,
    Map<String, dynamic> remote,
  ) async {
    if (remote.isEmpty) return;

    final todoist = (remote['todoistApiToken'] as String? ?? '').trim();
    final gemini = (remote['geminiApiKey'] as String? ?? '').trim();
    final rawModel = (remote['geminiModel'] as String? ?? '').trim();
    final model =
        rawModel.isNotEmpty ? GeminiApi.normalizeModel(rawModel) : '';
    final city = (remote['weatherCity'] as String? ?? '').trim();
    final lat = (remote['weatherLat'] as num?)?.toDouble();
    final lon = (remote['weatherLon'] as num?)?.toDouble();
    final news = (remote['newsCategory'] as String? ?? '').trim();
    final label = (remote['independenceLabel'] as String? ?? '').trim();
    final indDate = remote['independenceDate'] != null
        ? DateTime.tryParse(remote['independenceDate'] as String)
        : null;
    final startDate = remote['independenceStartDate'] != null
        ? DateTime.tryParse(remote['independenceStartDate'] as String)
        : null;
    final distLimit = (remote['distractionLimitMinutes'] as num?)?.toInt();
    final userName = (remote['userName'] as String? ?? '').trim();
    final waEnabled = remote['whatsappDigestEnabled'] as bool?;

    final dao = ref.read(settingsDaoProvider);
    await dao.updateSettings(AppSettingsCompanion(
      todoistApiToken: todoist.isNotEmpty
          ? Value(todoist)
          : const Value.absent(),
      geminiApiKey:
          gemini.isNotEmpty ? Value(gemini) : const Value.absent(),
      geminiModel: model.isNotEmpty ? Value(model) : const Value.absent(),
      weatherCity: city.isNotEmpty ? Value(city) : const Value.absent(),
      weatherLat: lat != null ? Value(lat) : const Value.absent(),
      weatherLon: lon != null ? Value(lon) : const Value.absent(),
      newsCategory: news.isNotEmpty ? Value(news) : const Value.absent(),
      independenceLabel:
          label.isNotEmpty ? Value(label) : const Value.absent(),
      independenceDate:
          indDate != null ? Value(indDate) : const Value.absent(),
      independenceStartDate:
          startDate != null ? Value(startDate) : const Value.absent(),
      distractionLimitMinutes:
          distLimit != null ? Value(distLimit) : const Value.absent(),
      userName: userName.isNotEmpty ? Value(userName) : const Value.absent(),
      whatsappDigestEnabled:
          waEnabled != null ? Value(waEnabled) : const Value.absent(),
    ));

    // Sync AI / MCP / Update endpoints into SharedPreferences
    final ollamaUrl = (remote['ollamaUrl'] as String? ?? '').trim();
    final ollamaModel = (remote['ollamaModel'] as String? ?? '').trim();
    final aiMode = (remote['aiMode'] as String? ?? '').trim();
    final mcpUrl = (remote['mcpExternalUrl'] as String? ?? '').trim();
    final updUrl = (remote['appUpdateManifestUrl'] as String? ?? '').trim();

    if (ollamaUrl.isNotEmpty) {
      await prefs.setString(LocalAiService.ollamaUrlPrefsKey, ollamaUrl);
    }
    if (ollamaModel.isNotEmpty) {
      await prefs.setString(LocalAiService.ollamaModelPrefsKey, ollamaModel);
    }
    if (aiMode.isNotEmpty) {
      await prefs.setString(LocalAiService.modePrefsKey, aiMode);
    }
    if (mcpUrl.isNotEmpty) await prefs.setString('mcp_external_url', mcpUrl);
    if (updUrl.isNotEmpty) {
      await prefs.setString('app_update_manifest_url', updUrl);
    }

    if (label.isNotEmpty) await prefs.setString('anchor_goal_title', label);
    if (indDate != null) {
      await prefs.setString('anchor_target_date', indDate.toIso8601String());
    }
    if (startDate != null) {
      await prefs.setString('anchor_start_date', startDate.toIso8601String());
    }

    final remoteApiTs = (remote['updatedAtMs'] as num?)?.toInt() ?? 0;
    if (remoteApiTs > 0) {
      await prefs.setInt(_kApiUpdatedMs, remoteApiTs);
    }

    // Apply directly to live API singletons so MacBook & Phone start working at once
    if (todoist.isNotEmpty && todoist != (current.todoistApiToken ?? '')) {
      ref.read(todoistApiProvider).setToken(todoist);
      ref.read(syncServiceProvider).syncTasks();
    }
    if (gemini.isNotEmpty) {
      ref.read(geminiApiProvider).setApiKey(gemini);
    }
    if (model.isNotEmpty) {
      ref.read(geminiApiProvider).setModel(model);
    }
    await ref.read(localAiServiceProvider).reloadFromPrefs();
  }
}

final cloudSyncProvider =
    NotifierProvider<CloudSyncController, CloudSyncState>(
  CloudSyncController.new,
);
