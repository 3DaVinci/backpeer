// Задачи бэкапа (5.3.6): несколько задач со своими папками и расписанием,
// запуск одной задачи и всех, история и состояние по задачам.

import 'dart:io';

import 'package:agent/agent.dart';
import 'package:cli/cli.dart';
import 'package:core/core.dart';
import 'package:daemon_kit/daemon_kit.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late CryptoProvider crypto;
  late Directory dir;
  late AppHome home;
  late BackupAgent agent;
  late ControlClient client;

  setUpAll(() async => crypto = await SodiumCryptoProvider.load());

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('fs-agent-tasks-');
    home = AppHome(Directory('${dir.path}/home'));
    await initHome(home.dir.path);
    agent = await BackupAgent.start(
      home: home,
      crypto: crypto,
      secrets: MemorySecretStore(),
      argon2: const Argon2Params(memoryKiB: 1024, iterations: 1),
      handleSignals: false,
    );
    client = await ControlClient.connect(AgentPaths(home).endpoint());
    await client.subscribe();
    await client.call('unlock', {
      'password': testPassword,
    }, const Duration(minutes: 1));
  });

  tearDown(() async {
    await client.close();
    await agent.stop();
    dir.deleteSync(recursive: true);
  });

  Future<Map<String, Object?>> finished() => client.events
      .firstWhere((e) => e.name == 'job_finished' && e.data['kind'] == 'backup')
      .then((e) => e.data)
      .timeout(const Duration(minutes: 2));

  Map<String, Object?> task(Map<String, Object?> status, String id) =>
      (status['tasks']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .firstWhere((t) => t['id'] == id);

  test('две задачи: свои папки, оценка, запуск одной и всех', () async {
    final docs = sampleData('${dir.path}/docs');
    final photo = Directory('${dir.path}/photo')..createSync();
    for (var i = 0; i < 3; i++) {
      File('${photo.path}/$i.jpg').writeAsStringSync('фото $i' * 100);
    }
    final tasks = [
      {
        'id': 'docs',
        'name': 'Документы',
        'paths': [docs.path],
        'intervalMinutes': null,
        'enabled': true,
      },
      {
        'id': 'photo',
        'name': 'Фото',
        'paths': [photo.path],
        'intervalMinutes': null,
        'enabled': true,
      },
    ];
    final saved = await client.call('settings', {'tasks': tasks});
    expect(saved['tasks'], hasLength(2));
    expect(
      (saved['tasks']! as List<Object?>).first,
      containsPair('id', 'docs'),
    );

    var status = await client.call('status');
    expect(status['tasks'], hasLength(2));
    expect(task(status, 'docs')['paths'], [docs.path]);
    expect(task(status, 'docs')['lastBackup'], isNull);

    // Оценка — по папкам выбранной задачи.
    final estimate = await client.call('estimate', {'taskId': 'photo'});
    expect(estimate['files'], 3);

    // Запуск только «Документов»: снимок только из них.
    final done = finished();
    expect((await client.call('backup', {'taskId': 'docs'}))['started'], true);
    final result = (await done)['result']! as Map<String, Object?>;
    expect(result['taskId'], 'docs');
    expect(result['taskName'], 'Документы');
    expect(result['taskIds'], ['docs']);
    expect(result['files'], 2);
    status = await client.call('status');
    expect(task(status, 'docs')['lastBackup'], isNotNull);
    expect(task(status, 'photo')['lastBackup'], isNull);
    final history = (await client.call('history'))['jobs']! as List<Object?>;
    expect(
      (history.first! as Map<String, Object?>)['result'],
      containsPair('taskId', 'docs'),
    );

    // Запуск всех задач: обновляются обе.
    final allDone = finished();
    expect((await client.call('backup'))['started'], true);
    final all = (await allDone)['result']! as Map<String, Object?>;
    expect(all['taskIds'], ['docs', 'photo']);
    expect(all['files'], 5);
    status = await client.call('status');
    expect(task(status, 'docs')['lastBackup'], isNotNull);
    expect(task(status, 'photo')['lastBackup'], isNotNull);
  });

  test(
    'неизвестная задача и задача без папок — ошибки, а не задание',
    () async {
      await expectLater(
        client.call('backup', {'taskId': 'nope'}),
        throwsA(
          isA<ControlException>().having((e) => e.code, 'code', 'not_found'),
        ),
      );
      await client.call('settings', {
        'tasks': [
          {
            'id': 'empty',
            'name': 'Пустая',
            'paths': <Object?>[],
            'intervalMinutes': 60,
            'enabled': true,
          },
        ],
      });
      await expectLater(
        client.call('backup', {'taskId': 'empty'}),
        throwsA(
          isA<ControlException>().having((e) => e.code, 'code', 'bad_request'),
        ),
      );
    },
  );

  test('по расписанию запускается задача с ближайшим временем', () async {
    final first = sampleData('${dir.path}/first');
    final second = sampleData('${dir.path}/second');
    await client.call('settings', {
      'tasks': [
        {
          'id': 'first',
          'name': 'Первая',
          'paths': [first.path],
          'intervalMinutes': 60,
          'enabled': true,
        },
        {
          'id': 'second',
          'name': 'Вторая',
          'paths': [second.path],
          'intervalMinutes': 1440,
          'enabled': true,
        },
      ],
    });
    // Обе новые: первая в списке запускается сразу.
    final done = finished();
    final job = await done;
    expect(job['trigger'], 'schedule');
    final result = job['result']! as Map<String, Object?>;
    expect(result['taskId'], 'first');
    final status = await client.call('status');
    expect(
      DateTime.parse(task(status, 'first')['nextBackupAt']! as String),
      isNotNull,
    );
    expect(task(status, 'second')['nextBackupAt'], isNotNull);
  });
}
