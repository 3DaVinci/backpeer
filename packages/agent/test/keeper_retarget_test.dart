// Переключение уже включённого хранителя на другой координатор (задача
// 8.1): адрес и УЦ из config.json попадают в node.yaml, ключи подписанта
// прежнего координатора стираются, демон перезапускается.

import 'dart:io';

import 'package:agent/agent.dart';
import 'package:cli/cli.dart';
import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  late CryptoProvider crypto;
  setUpAll(() async => crypto = await SodiumCryptoProvider.load());

  test(
    'retarget переписывает адрес и стирает прежние ключи подписанта',
    () async {
      final dir = Directory.systemTemp.createTempSync('fs-keeper-retarget-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final home = AppHome(Directory('${dir.path}/home'))
        ..dir.createSync(recursive: true);
      File(home.keysFile.path).writeAsBytesSync(const [1, 2, 3]);
      AppConfig(
        nodes: '${dir.path}/nodes',
        nodeCount: 20,
        objects: '${dir.path}/objects',
        durability: DurabilityParameters(),
        deviceId: crypto.randomBytes(32),
        coordinator: 'https://new.example',
        coordinatorCa: 'CA PEM',
        fragments: FragmentsMode.network,
      ).save(home);

      final dataDir = '${dir.path}/node';
      Directory(dataDir).createSync();
      File('$dataDir/node.yaml').writeAsStringSync('''
{
  "coordinator": {
    "url": "https://old.example",
    "keys": ["${'aa' * 32}"]
  }
}
''');

      final keeperFile = File('${home.dir.path}/keeper.json');
      KeeperSettings(
        enabled: true,
        storageDir: dataDir,
        quotaBytes: 1 << 30,
      ).save(keeperFile);
      final launcher = _FakeLauncher();
      final keeper = KeeperApi(
        home: home,
        file: keeperFile,
        crypto: crypto,
        withKeys: (_) async => const {},
        launcher: launcher,
        dataDir: dataDir,
        startTimeout: const Duration(milliseconds: 100),
      );

      final result = await keeper.retarget();
      expect(result['enabled'], isTrue);
      expect(result['changed'], isTrue);
      expect(result['started'], isFalse);
      expect(launcher.started, isTrue);

      final yaml = File('$dataDir/node.yaml').readAsStringSync();
      expect(yaml, contains('https://new.example'));
      expect(yaml, contains('CA PEM'));
      expect(yaml, isNot(contains('old.example')));
      expect(yaml, isNot(contains('"keys"')));
    },
  );

  test('выключенный хранитель не переключается', () async {
    final dir = Directory.systemTemp.createTempSync('fs-keeper-off-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final home = AppHome(Directory('${dir.path}/home'))
      ..dir.createSync(recursive: true);
    final keeper = KeeperApi(
      home: home,
      file: File('${home.dir.path}/keeper.json'),
      crypto: crypto,
      withKeys: (_) async => const {},
      launcher: _FakeLauncher(),
      dataDir: '${dir.path}/node',
    );
    expect(await keeper.retarget(), {'enabled': false, 'changed': false});
  });
}

final class _FakeLauncher implements NodeLauncher {
  bool started = false;

  @override
  String? get executable => null;

  @override
  String get kind => 'process';

  @override
  Future<void> disable() async {}

  @override
  Future<bool> start(String dataDir) async {
    started = true;
    return false;
  }
}
