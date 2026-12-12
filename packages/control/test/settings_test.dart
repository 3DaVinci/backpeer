import 'dart:io';

import 'package:control/control.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('control_settings_');
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });

  group('ControlSettings', () {
    test('JSON без секретов', () {
      const settings = ControlSettings(
        host: 'coordinator.example',
        port: 2222,
        username: 'operator',
        privateKeyPath: '/home/operator/.ssh/id_ed25519',
        hostKeyFingerprint: 'SHA256:abc',
        executable: '/usr/local/bin/coordinator',
        timeoutSeconds: 45,
        dockerContainer: 'backpeer-coordinator-1',
      );
      final json = settings.toJson();
      expect(json['host'], 'coordinator.example');
      expect(json['authMode'], 'key');
      expect(json.containsKey('password'), isFalse);
      expect(json.containsKey('passphrase'), isFalse);
      expect(json.values.whereType<String>(), isNot(contains('secret')));
      final restored = ControlSettings.fromJson(json);
      expect(restored.host, 'coordinator.example');
      expect(restored.port, 2222);
      expect(restored.timeoutSeconds, 45);
      expect(restored.dockerContainer, 'backpeer-coordinator-1');
    });

    test('неизвестный способ входа — ошибка', () {
      expect(
        () => ControlSettings.fromJson({'authMode': 'agent'}),
        throwsA(isA<ControlStoreException>()),
      );
    });

    test('обязательные поля проверяются', () {
      expect(const ControlSettings().validate(), isNotNull);
      expect(
        const ControlSettings(host: 'h', username: 'u').validate(),
        contains('ключ'),
      );
      expect(
        const ControlSettings(
          host: 'h',
          username: 'u',
          authMode: SshAuthMode.password,
        ).validate(),
        isNull,
      );
    });
  });

  group('ControlSettingsStore', () {
    test('сохраняет и читает настройки', () {
      final store = ControlSettingsStore(File('${temp.path}/settings.json'));
      expect(store.load().host, isEmpty);
      store.save(
        const ControlSettings(
          host: 'h',
          username: 'u',
          authMode: SshAuthMode.password,
        ),
      );
      expect(store.load().host, 'h');
      expect(store.load().authMode, SshAuthMode.password);
    });

    test('битый файл не подменяется умолчаниями', () {
      final file = File('${temp.path}/settings.json')
        ..writeAsStringSync('{не json');
      final store = ControlSettingsStore(file);
      expect(store.load, throwsA(isA<ControlStoreException>()));
    });
  });

  group('CommandHistoryStore', () {
    test('хранит последние записи и не сохраняет вывод', () {
      final store = CommandHistoryStore(
        File('${temp.path}/history.json'),
        limit: 2,
      );
      CommandHistoryEntry entry(int i) => CommandHistoryEntry(
        at: DateTime.utc(2026, 1, 1, 0, 0, i),
        action: AdminAction.accountBlock,
        title: 'Блокировка',
        arguments: ['--json', 'account', 'block', 'ivan'],
        exitCode: 0,
        duration: const Duration(milliseconds: 5),
        error: null,
      );
      store
        ..append(entry(1))
        ..append(entry(2))
        ..append(entry(3));
      final loaded = store.load();
      expect(loaded, hasLength(2));
      expect(loaded.first.at, DateTime.utc(2026, 1, 1, 0, 0, 3).toLocal());
      expect(loaded.first.arguments, contains('ivan'));
      expect(
        File('${temp.path}/history.json').readAsStringSync(),
        isNot(contains('stdout')),
      );
    });

    test('неизвестное действие в старой записи пропускается', () {
      final file = File('${temp.path}/history.json')
        ..writeAsStringSync(
          '[{"at":"2026-01-01T00:00:00Z","action":"future","title":"x"}]',
        );
      expect(CommandHistoryStore(file).load(), isEmpty);
    });
  });

  test('SshCredentials.keyFromFile раскрывает домашний каталог', () async {
    final dir = await Directory.systemTemp.createTemp('control_key_');
    addTearDown(() => dir.delete(recursive: true));
    File('${dir.path}/id_ed25519').writeAsStringSync('PEM');
    final credentials = await SshCredentials.keyFromFile(
      '~/id_ed25519',
      environment: {'HOME': dir.path},
    );
    expect(credentials.privateKeyPem, 'PEM');
  });
}
