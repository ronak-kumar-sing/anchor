import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anchor/app.dart';
import 'package:anchor/core/router/app_router.dart';
import 'package:anchor/data/local/database.dart';
import 'package:anchor/data/local/local_ai_service.dart';
import 'package:anchor/providers/api_provider.dart';
import 'package:anchor/providers/database_provider.dart';

class _NoLocalAi extends LocalAiService {
  @override
  Future<void> initialize() async {}
}

void main() {
  testWidgets('opens the page named in the launch URL', (tester) async {
    SharedPreferences.setMockInitialValues({
      'mcp_server_enabled': false,
      'anchor_auto_sync': false,
    });
    tester.platformDispatcher.defaultRouteNameTestValue = Routes.settings;
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    final db = AnchorDatabase.forTesting(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          localAiServiceProvider.overrideWith((_) => _NoLocalAi()),
        ],
        child: const AnchorApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      appRouter.routerDelegate.currentConfiguration.uri.path,
      Routes.settings,
    );

    // Dispose the providers inside the test so their timers are cancelled.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
