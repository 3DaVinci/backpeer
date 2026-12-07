// Роль хранителя: отметка выхода из роли (задача 5.5.2) должна переживать
// перезапись `agent/keeper.json` — иначе после перезапуска агента узел
// запустился бы как обычная роль посреди переноса фрагментов.

import 'dart:io';

import 'package:agent/agent.dart';
import 'package:test/test.dart';

void main() {
  test('отметка выхода переживает запись и чтение keeper.json', () {
    final dir = Directory.systemTemp.createTempSync('fs-keeper-settings-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/keeper.json');

    KeeperSettings(
      enabled: true,
      storageDir: dir.path,
      quotaBytes: 1 << 30,
      leaving: true,
    ).save(file);

    final loaded = KeeperSettings.load(file)!;
    expect(loaded.enabled, isTrue);
    expect(loaded.leaving, isTrue);

    // Выключение и смена настроек отметку не теряют, пока выход не отменён.
    loaded.copyWith(enabled: true).save(file);
    expect(KeeperSettings.load(file)!.leaving, isTrue);

    loaded.copyWith(enabled: false, leaving: false).save(file);
    expect(KeeperSettings.load(file)!.leaving, isFalse);
  });
}
