import 'dart:convert';

import 'package:control/control.dart';
import 'package:test/test.dart';

/// Подменяет SSH: запоминает вызовы и отдаёт заранее заданный ответ.
final class FakeRunner implements RemoteCommandRunner {
  new(this.respond);

  final AdminCommandResult Function(AdminInvocation invocation) respond;
  final List<AdminInvocation> calls = [];

  @override
  Future<AdminCommandResult> run(AdminInvocation invocation) async {
    calls.add(invocation);
    return respond(invocation);
  }
}

AdminCommandResult _ok(
  AdminInvocation invocation,
  Object? json, {
  String stderr = '',
}) => AdminCommandResult(
  invocation: invocation,
  command: 'coordinator admin ...',
  exitCode: 0,
  stdout: json is String ? json : jsonEncode(json),
  stderr: stderr,
  duration: const Duration(milliseconds: 12),
);

AdminCommandResult _fail(
  AdminInvocation invocation,
  int code, {
  String stderr = '',
}) => AdminCommandResult(
  invocation: invocation,
  command: 'coordinator admin ...',
  exitCode: code,
  stdout: '',
  stderr: stderr,
  duration: const Duration(milliseconds: 5),
);

void main() {
  group('AdminApi', () {
    test('stats разбирает ответ и передаёт --json', () async {
      final runner = FakeRunner(
        (invocation) => _ok(invocation, {
          'accounts': 4,
          'accountsBlocked': 1,
          'devicesActive': 7,
          'nodes': 3,
          'nodesOnline': 2,
          'nodesExcluded': 0,
          'nodesOnProbation': 1,
          'capacityBytes': 1000,
          'objectBytes': 200,
          'fragmentBytes': 300,
          'segments': {'allocated': 1, 'stored': 2, 'needsRepair': 0},
          'segmentsByStoredFragments': {'10': 1, '20': 1},
        }),
      );
      final api = AdminApi(runner);
      final stats = await api.stats();
      expect(stats.accounts, 4);
      expect(stats.accountsBlocked, 1);
      expect(stats.segments['stored'], 2);
      expect(stats.segmentsByStoredFragments['20'], 1);
      expect(runner.calls.single.arguments, ['--json', 'stats']);
    });

    test('список учётных записей передаёт limit и offset', () async {
      final runner = FakeRunner(
        (invocation) => _ok(invocation, {
          'accounts': [
            {
              'accountId': 'a' * 64,
              'login': 'ivan',
              'createdAt': '2026-01-01T00:00:00Z',
              'blockedAt': null,
              'keyCopy': true,
              'objectBytes': 10,
              'fragmentBytes': 20,
            },
          ],
          'total': 1,
          'limit': 100,
          'offset': 0,
        }),
      );
      final page = await AdminApi(runner).listAccounts();
      expect(page.total, 1);
      expect(page.accounts.single.objectBytes, 10);
      expect(page.hasMore, isFalse);
      expect(runner.calls.single.arguments, [
        '--json',
        'account',
        'list',
        '--limit',
        '100',
      ]);
    });

    test('смещение передаётся только когда нужно', () async {
      final runner = FakeRunner(
        (invocation) => _ok(invocation, {
          'accounts': <Object?>[],
          'total': 0,
          'limit': 100,
          'offset': 200,
        }),
      );
      await AdminApi(runner).listAccounts(offset: 200);
      expect(runner.calls.single.arguments, [
        '--json',
        'account',
        'list',
        '--limit',
        '100',
        '--offset',
        '200',
      ]);
    });

    test('блокировка добавляет причину и --yes', () async {
      final runner = FakeRunner(
        (invocation) => _ok(invocation, {
          'accountId': 'a' * 64,
          'blocked': true,
          'changed': true,
          'auditId': 9,
        }),
      );
      final api = AdminApi(runner);
      final outcome = await api.blockAccount(
        ' Ivan ',
        reason: 'подозрение на взлом',
      );
      expect(outcome.changed, isTrue);
      expect(runner.calls.single.arguments, [
        '--json',
        'account',
        'block',
        'Ivan',
        '--reason',
        'подозрение на взлом',
        '--yes',
      ]);
    });

    test('удаление учётной записи добавляет причину и --yes', () async {
      final runner = FakeRunner(
        (invocation) => _ok(invocation, {
          'accountId': 'a' * 64,
          'login': 'ivan',
          'changed': true,
          'devices': 1,
          'objects': 2,
          'segments': 3,
          'nodes': 4,
          'fragments': 5,
          'segmentsRepairing': 1,
          'loginAttempts': 0,
        }),
      );
      final result = await AdminApi(runner)
          .deleteAccount('ivan', reason: 'запрос пользователя');
      expect(result.changed, isTrue);
      expect(result.segmentsRepairing, 1);
      expect(runner.calls.single.arguments, [
        '--json',
        'account',
        'delete',
        'ivan',
        '--reason',
        'запрос пользователя',
        '--yes',
      ]);
    });

    test('config get читает изменяемые настройки', () async {
      final runner = FakeRunner(
        (invocation) => _ok(invocation, [
          {
            'key': 'repair.enabled',
            'group': 'repair',
            'type': 'boolean',
            'unit': 'bool',
            'min': null,
            'max': null,
            'value': true,
            'base': true,
            'override': null,
            'overridden': false,
            'updatedAt': null,
            'updatedBy': null,
          },
        ]),
      );
      final settings = await AdminApi(runner).configGet();
      expect(settings.single.key, 'repair.enabled');
      expect(settings.single.value, isTrue);
      expect(runner.calls.single.arguments, ['--json', 'config', 'get']);
    });

    test('config set передаёт значение, причину и --yes', () async {
      final runner = FakeRunner(
        (invocation) => _ok(invocation, {
          'key': 'repair.enabled',
          'old': true,
          'new': false,
          'changed': true,
          'auditId': 3,
        }),
      );
      final result = await AdminApi(runner)
          .configSet('repair.enabled', false, reason: 'остановить ремонт');
      expect(result.changed, isTrue);
      expect(runner.calls.single.arguments, [
        '--json',
        'config',
        'set',
        'repair.enabled',
        'false',
        '--reason',
        'остановить ремонт',
        '--yes',
      ]);
    });

    test('config reset снимает переопределение с причиной', () async {
      final runner = FakeRunner(
        (invocation) => _ok(invocation, {
          'key': 'repair.enabled',
          'old': false,
          'new': true,
          'changed': true,
          'auditId': 4,
        }),
      );
      await AdminApi(runner).configReset('repair.enabled', reason: 'вернуть');
      expect(runner.calls.single.arguments, [
        '--json',
        'config',
        'reset',
        'repair.enabled',
        '--reason',
        'вернуть',
        '--yes',
      ]);
    });

    test('отзыв устройства проверяет hex до отправки', () async {
      final runner = FakeRunner(
        (invocation) => _ok(invocation, {'changed': true}),
      );
      final api = AdminApi(runner);
      await expectLater(
        api.revokeDevice('nope', reason: 'утерян'),
        throwsA(isA<AdminInputException>()),
      );
      expect(runner.calls, isEmpty);
    });

    test('код 77 объясняет права', () async {
      final runner = FakeRunner(
        (invocation) => _fail(
          invocation,
          77,
          stderr: 'Нет прав: роль не выдана\nиспользуйте migrate',
        ),
      );
      final api = AdminApi(runner);
      await expectLater(
        api.stats(),
        throwsA(
          isA<AdminCommandException>()
              .having((e) => e.failure, 'failure', AdminFailure.noPermission)
              .having((e) => e.exitCode, 'exitCode', 77)
              .having((e) => e.message, 'message', contains('роль fs_admin')),
        ),
      );
    });

    test('не JSON — ошибка протокола', () async {
      final runner = FakeRunner((invocation) => _ok(invocation, 'не json'));
      final api = AdminApi(runner);
      await expectLater(api.stats(), throwsA(isA<AdminProtocolException>()));
    });

    test('onResult получает удачную и неудачную команды', () async {
      final seen = <int>[];
      final runner = FakeRunner((invocation) {
        if (invocation.action == AdminAction.stats) {
          return _ok(invocation, {
            'accounts': 0,
            'accountsBlocked': 0,
            'devicesActive': 0,
            'nodes': 0,
            'nodesOnline': 0,
            'nodesExcluded': 0,
            'nodesOnProbation': 0,
            'capacityBytes': 0,
            'objectBytes': 0,
            'fragmentBytes': 0,
            'segments': <String, int>{},
            'segmentsByStoredFragments': <String, int>{},
          });
        }
        return _fail(invocation, 1, stderr: 'Ошибка: нет такой записи');
      });
      final api = AdminApi(
        runner,
        onResult: (result) {
          seen.add(result.exitCode);
        },
      );
      await api.stats();
      await expectLater(api.showAccount('нет'), throwsA(anything));
      expect(seen, [0, 1]);
    });

    test('список узлов передаёт --account', () async {
      final runner = FakeRunner((invocation) => _ok(invocation, []));
      final api = AdminApi(runner);
      await api.listNodes(account: 'ivan');
      expect(runner.calls.single.arguments, [
        '--json',
        'node',
        'list',
        '--account',
        'ivan',
      ]);
    });

    test('периоды relay и ремонта проверяются', () async {
      final runner = FakeRunner(
        (invocation) => _ok(invocation, {
          'days': 7,
          'relays': <Object?>[],
          'nodesOnRelay': 0,
          'accountsUsingRelay': 0,
          'traffic': <String, Object?>{},
          'relayShare': null,
        }),
      );
      final api = AdminApi(runner);
      await api.relayStats();
      expect(runner.calls.single.arguments, [
        '--json',
        'relay',
        'stats',
        '--days',
        '7',
      ]);
      await expectLater(
        api.relayStats(days: 0),
        throwsA(isA<AdminInputException>()),
      );
    });
  });
}
