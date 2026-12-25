import 'dart:async';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anchor/app.dart';
import 'package:anchor/core/constants/env_config.dart';
import 'package:anchor/core/router/app_router.dart';
import 'package:anchor/data/local/database.dart';
import 'package:anchor/data/local/local_ai_service.dart';
import 'package:anchor/providers/api_provider.dart';
import 'package:anchor/providers/database_provider.dart';

/// Holds startup at the local AI step until the test lets it go.
class _SlowLocalAi extends LocalAiService {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> initialize() {
    if (!started.isCompleted) started.complete();
    return release.future;
  }
}

void main() {
  testWidgets('closing the app during startup does not throw', (tester) async {
    SharedPreferences.setMockInitialValues({
      'mcp_server_enabled': false,
      'anchor_auto_sync': false,
    });
    // The clock page does not touch the local AI, so only startup waits on it.
    tester.platformDispatcher.defaultRouteNameTestValue =
        Routes.independenceClock;
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    final db = AnchorDatabase.forTesting(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final localAi = _SlowLocalAi();

    // Startup reads the .env file first. That is real file work, which a widget
    // test cannot wait for, so it is loaded (and cached) ahead of time.
    await tester.runAsync(EnvConfig.load);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localAiServiceProvider.overrideWith((_) => localAi),
        ],
        child: const AnchorApp(),
      ),
    );
    for (var i = 0; i < 20 && !localAi.started.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(localAi.started.isCompleted, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    localAi.release.complete();
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
  });
}
