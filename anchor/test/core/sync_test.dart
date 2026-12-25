import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anchor/core/services/cloud_sync_service.dart';
import 'package:anchor/core/services/sync_ledger.dart';
import 'package:anchor/data/local/database.dart';
import 'package:anchor/data/local/local_ai_service.dart';
import 'package:anchor/providers/api_provider.dart';
import 'package:anchor/providers/database_provider.dart';

class _NoLocalAi extends LocalAiService {
  @override
  Future<void> initialize() async {}

  @override
  Future<void> reloadFromPrefs() async {}
}

/// One installation of the app, syncing with the shared workspace.
class _Device {
  _Device._(this.db, this._container);

  final AnchorDatabase db;
  final ProviderContainer _container;

  static Future<_Device> create(String url, String key) async {
    final db = AnchorDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localAiServiceProvider.overrideWith((_) => _NoLocalAi()),
      ],
    );
    final device = _Device._(db, container);
    await device.controller.updateConfig(
      backendUrl: url,
      syncKey: key,
      autoSyncEnabled: false,
    );
    return device;
  }

  CloudSyncController get controller =>
      _container.read(cloudSyncProvider.notifier);

  Future<void> sync() async {
    final ok = await controller.syncNow();
    expect(ok, isTrue, reason: _container.read(cloudSyncProvider).lastError);
  }

  Future<Map<String, Task>> tasks() async => {
    for (final t in await db.select(db.tasks).get()) t.id: t,
  };

  Future<void> addTask(String id, String title) =>
      db.into(db.tasks).insert(TasksCompanion.insert(id: id, title: title));

  Future<void> retitle(String id, String title) => (db.update(
    db.tasks,
  )..where((t) => t.id.equals(id))).write(TasksCompanion(title: Value(title)));

  Future<void> close() async {
    _container.dispose();
    await db.close();
  }
}

/// Runs the real backend handler with in-memory storage.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Process backend;
  late String url;

  setUpAll(() async {
    backend = await Process.start(
      'node',
      ['test/serve.js'],
      workingDirectory: '../backend',
      environment: {
        for (final name in [
          'KV_REST_API_URL',
          'UPSTASH_REDIS_REST_URL',
          'BLOB_READ_WRITE_TOKEN',
          'BLOB_STORE_ID',
        ])
          name: '',
      },
    );
    final port = await backend.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 20));
    url = 'http://127.0.0.1:$port';
  });

  tearDownAll(() => backend.kill());

  late _Device mac;
  late _Device phone;
  var workspace = 0;

  setUp(() async {
    // The test binding replaces HttpClient with a stub; use the real one.
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final key = 'test-workspace-key-${workspace++}';
    mac = await _Device.create(url, key);
    phone = await _Device.create(url, key);
  });

  tearDown(() async {
    await mac.close();
    await phone.close();
  });

  /// Both devices hold the same two tasks.
  Future<void> shareTwoTasks() async {
    await mac.addTask('a', 'Write resume');
    await mac.addTask('b', 'Revise DBMS');
    await mac.sync();
    await phone.sync();
    expect((await phone.tasks()).keys, {'a', 'b'});
  }

  test('a deleted task stays deleted on both devices', () async {
    await shareTwoTasks();

    await mac.db.delete(mac.db.tasks).delete((await mac.tasks())['a']!);
    await mac.sync();
    expect((await mac.tasks()).keys, {'b'}, reason: 'came back on the Mac');

    await phone.sync();
    expect((await phone.tasks()).keys, {'b'}, reason: 'still on the phone');
    await mac.sync();
    expect((await mac.tasks()).keys, {'b'});
  });

  test('an edit is not undone by the other device', () async {
    await shareTwoTasks();

    await mac.retitle('a', 'Write one-page resume');
    await mac.sync();
    await phone.sync();
    await mac.sync();

    expect((await phone.tasks())['a']!.title, 'Write one-page resume');
    expect((await mac.tasks())['a']!.title, 'Write one-page resume');
  });

  test('reopening a completed task reaches the other device', () async {
    await shareTwoTasks();
    Future<void> setDone(_Device device, bool done) =>
        (device.db.update(
          device.db.tasks,
        )..where((t) => t.id.equals('a'))).write(
          TasksCompanion(
            isCompleted: Value(done),
            completedAt: Value(done ? DateTime.now() : null),
          ),
        );

    await setDone(mac, true);
    await mac.sync();
    await phone.sync();
    expect((await phone.tasks())['a']!.isCompleted, isTrue);

    await setDone(phone, false);
    await phone.sync();
    await mac.sync();
    expect((await mac.tasks())['a']!.isCompleted, isFalse);
    expect((await phone.tasks())['a']!.isCompleted, isFalse);
  });

  test('local AI settings reach the other device', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('anchor_ai_mode', 'ollama');
    await prefs.setString('anchor_ollama_model', 'qwen3:4b');
    await mac.sync();

    // The other device has its own, empty preferences.
    SharedPreferences.setMockInitialValues({});
    await phone.sync();

    final received = await SharedPreferences.getInstance();
    expect(received.getString('anchor_ai_mode'), 'ollama');
    expect(received.getString('anchor_ollama_model'), 'qwen3:4b');
  });

  test('changing the sync key does not delete anything', () async {
    await shareTwoTasks();

    await mac.controller.updateConfig(syncKey: 'a-different-sync-key');
    await mac.sync();

    expect((await mac.tasks()).keys, {'a', 'b'});
  });

  test('a sync that ends after a key change leaves no deletions', () async {
    await shareTwoTasks();
    const newKey = 'a-different-sync-key';
    await phone.controller.updateConfig(syncKey: newKey);
    await phone.sync();

    await mac.db.delete(mac.db.tasks).delete((await mac.tasks())['a']!);
    await mac.controller.updateConfig(syncKey: newKey);
    // What a sync still running on the old key writes after the change.
    await SyncLedger(mac.db).rememberDeleted(
      'tasks',
      'a',
      DateTime.now().millisecondsSinceEpoch + 1000,
    );
    await mac.sync();
    await phone.sync();

    expect((await phone.tasks()).keys, {'a', 'b'});
  });

  test(
    'nothing is uploaded in the background until sync is turned on',
    () async {
      await mac.addTask('a', 'Private task');

      expect(await mac.controller.syncNow(silent: true), isFalse);
      await phone.sync();
      expect(await phone.tasks(), isEmpty);
    },
  );
}
