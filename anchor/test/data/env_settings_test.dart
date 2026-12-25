import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anchor/app.dart';
import 'package:anchor/data/local/daos/settings_dao.dart';
import 'package:anchor/data/local/database.dart';

void main() {
  test('.env fills empty settings and never replaces saved ones', () async {
    final db = AnchorDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = SettingsDao(db);
    await dao.getSettings();
    await dao.updateSettings(
      const AppSettingsCompanion(
        geminiApiKey: Value('saved-key'),
        weatherCity: Value('Delhi'),
      ),
    );

    // A .env with only some values set.
    Future<void> load() async => dao.updateSettings(
      settingsFromEnv(
        await dao.getSettings(),
        todoistToken: 'env-token',
        weatherCity: '',
      ),
    );
    await load();
    await load(); // Nothing left to fill the second time.

    final settings = await dao.getSettings();
    expect(settings.todoistApiToken, 'env-token');
    expect(settings.geminiApiKey, 'saved-key');
    expect(settings.weatherCity, 'Delhi');
  });
}
