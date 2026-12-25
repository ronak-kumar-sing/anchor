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
        // An empty field left by the Settings screen counts as not set.
        todoistApiToken: Value(''),
        geminiApiKey: Value('saved-key'),
        weatherCity: Value('Delhi'),
      ),
    );

    // A .env with only some values set.
    Future<AppSetting> load() => loadSettingsWithEnv(
      dao,
      todoistToken: 'env-token',
      weatherCity: '',
    );
    await load();
    // Nothing left to fill the second time. What it returns is what startup uses.
    final settings = await load();

    expect(settings.todoistApiToken, 'env-token');
    expect(settings.geminiApiKey, 'saved-key');
    expect(settings.weatherCity, 'Delhi');
  });
}
