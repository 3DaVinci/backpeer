import 'dart:convert';

import 'package:backpeer_control/src/app.dart';
import 'package:backpeer_control/src/state/control_controller.dart';
import 'package:control/control.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final class _Runner implements RemoteCommandRunner {
  final List<AdminInvocation> calls = [];

  @override
  Future<AdminCommandResult> run(AdminInvocation invocation) async {
    calls.add(invocation);
    final body = switch (invocation.action) {
      AdminAction.stats => {
        'accounts': 1,
        'accountsBlocked': 0,
        'devicesActive': 1,
        'nodes': 1,
        'nodesOnline': 1,
        'nodesExcluded': 0,
        'nodesOnProbation': 0,
        'capacityBytes': 1000,
        'objectBytes': 100,
        'fragmentBytes': 200,
        'segments': {'stored': 1},
        'segmentsByStoredFragments': {'20': 1},
      },
      AdminAction.accountList => {
        'accounts': [
          {
            'accountId': 'a' * 64,
            'login': 'ivan',
            'createdAt': '2026-01-01T00:00:00Z',
            'blockedAt': null,
            'keyCopy': true,
            'objectBytes': 100,
            'fragmentBytes': 200,
          },
        ],
        'total': 1,
        'limit': 100,
        'offset': 0,
      },
      AdminAction.accountFind => [
        {
          'accountId': 'a' * 64,
          'login': 'ivan',
          'createdAt': '2026-01-01T00:00:00Z',
          'blockedAt': null,
          'matchedBy': 'login',
        },
      ],
      AdminAction.accountShow => {
        'accountId': 'a' * 64,
        'login': 'ivan',
        'createdAt': '2026-01-01T00:00:00Z',
        'keyCopy': false,
        'blockedAt': null,
        'blockedReason': null,
        'objectBytes': 100,
        'fragmentBytes': 200,
        'lastActivityAt': null,
        'devices': [
          {
            'deviceId': 'd' * 64,
            'addedAt': '2026-01-01T00:00:00Z',
            'revokedAt': null,
            'revokedBy': null,
          },
        ],
        'objects': {
          'snapshots': {'count': 1, 'bytes': 100},
          'indexes': {'count': 0, 'bytes': 0},
        },
        'segments': {'stored': 1},
        'nodes': <Object?>[],
      },
      AdminAction.nodeList => [
        {
          'nodeId': 'ab' * 32,
          'ownerId': 'a' * 64,
          'ownerLogin': 'ivan',
          'subnet': '10.0.0.0/24',
          'availability': 0.99,
          'capacityBytes': 1 << 40,
          'freeBytes': 1 << 39,
          'online': true,
          'onProbation': false,
          'lastHeartbeatAt': '2026-01-01T00:00:00Z',
          'registeredAt': '2026-01-01T00:00:00Z',
          'removedAt': null,
          'excludedAt': null,
          'excludedReason': null,
          'endpoints': <Object?>[],
          'software': 'node 0.0.12',
          'auditsPassed': 10,
          'auditsFailed': 0,
          'lastAuditAt': '2026-01-01T00:00:00Z',
          'auditWindowFailures': 0,
          'auditLatencyMs': 10,
          'reputation': 0.9,
        },
      ],
      AdminAction.nodeShow => {
        'nodeId': 'ab' * 32,
        'ownerId': 'a' * 64,
        'ownerLogin': 'ivan',
        'subnet': '10.0.0.0/24',
        'availability': 0.99,
        'capacityBytes': 1 << 40,
        'freeBytes': 1 << 39,
        'online': true,
        'onProbation': false,
        'lastHeartbeatAt': '2026-01-01T00:00:00Z',
        'registeredAt': '2026-01-01T00:00:00Z',
        'removedAt': null,
        'excludedAt': null,
        'excludedReason': null,
        'endpoints': ['tcp://10.0.0.1:9000'],
        'software': 'node 0.0.12',
        'auditsPassed': 10,
        'auditsFailed': 0,
        'lastAuditAt': '2026-01-01T00:00:00Z',
        'auditWindowFailures': 0,
        'auditLatencyMs': 10,
        'reputation': 0.9,
        'storedFragments': 4,
        'storedBytes': 1024,
      },
      AdminAction.relayStats => {
        'days': 7,
        'relays': <Object?>[],
        'nodesOnRelay': 0,
        'accountsUsingRelay': 0,
        'traffic': <String, Object?>{},
        'relayShare': null,
      },
      AdminAction.repairStats => {
        'hours': 24,
        'segments': 1,
        'storedDataBytes': 1024,
        'queue': {'segments': 0, 'byLive': <String, int>{}},
        'minLive': 20,
        'nodesLost': 0,
        'executorsSuspended': 0,
        'jobs': {'running': 0, 'verifying': 0, 'done': 0, 'failed': 0},
        'fragmentsRestored': 0,
        'fragmentsFailedAudit': 0,
        'traffic': {
          'plannedBytes': 0,
          'downloadedBytes': 0,
          'uploadedBytes': 0,
          'bytesPerTbPerDay': null,
          'modelBytesPerTbPerDay': 12000000000,
        },
        'relocations': {
          'nodesLeaving': 0,
          'running': 0,
          'done': 0,
          'failed': 0,
          'uploadedBytes': 0,
        },
      },
      AdminAction.audit => [
        {
          'id': 1,
          'at': '2026-01-01T00:00:00Z',
          'osUser': 'operator',
          'dbUser': 'fs_admin',
          'command': 'account block',
          'arguments': {'account': 'ivan'},
          'reason': 'проверка',
          'result': 'ok',
        },
      ],
      AdminAction.configGet => [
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
        {
          'key': 'repair.lazy_hours',
          'group': 'repair',
          'type': 'decimal',
          'unit': 'hours',
          'min': 0,
          'max': 720,
          'value': 12.0,
          'base': 12.0,
          'override': null,
          'overridden': false,
          'updatedAt': null,
          'updatedBy': null,
        },
        {
          'key': 'limits.ip_per_second',
          'group': 'limits',
          'type': 'decimal',
          'unit': 'perSecond',
          'min': 0.001,
          'max': 1000000,
          'value': 50.0,
          'base': 50.0,
          'override': null,
          'overridden': false,
          'updatedAt': null,
          'updatedBy': null,
        },
      ],
      AdminAction.configSet => {
        'key': 'repair.enabled',
        'old': true,
        'new': false,
        'changed': true,
        'auditId': 1,
      },
      AdminAction.configReset => {
        'key': 'repair.enabled',
        'old': false,
        'new': true,
        'changed': true,
        'auditId': 2,
      },
      AdminAction.accountDelete => {
        'accountId': 'a' * 64,
        'login': 'ivan',
        'changed': true,
        'devices': 1,
        'objects': 1,
        'segments': 0,
        'nodes': 0,
        'fragments': 0,
        'segmentsRepairing': 0,
        'loginAttempts': 0,
      },
      AdminAction.accountBlock => {
        'accountId': 'a' * 64,
        'blocked': true,
        'changed': true,
        'auditId': 1,
      },
      _ => throw StateError('неожиданная команда ${invocation.action}'),
    };
    return AdminCommandResult(
      invocation: invocation,
      command: 'coordinator admin',
      exitCode: 0,
      stdout: jsonEncode(body),
      stderr: '',
      duration: const Duration(milliseconds: 2),
    );
  }
}

void main() {
  testWidgets('обзор загружается и открывает учётную запись', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final runner = _Runner();
    final controller = ControlController(
      settings: const ControlSettings(
        host: 'coordinator.example',
        username: 'operator',
        privateKeyPath: '/tmp/key',
      ),
      api: AdminApi(runner),
    );
    await tester.pumpWidget(ControlApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Обзор'), findsWidgets);
    expect(find.text('Учётные записи'), findsOneWidget);
    expect(find.text('1'), findsWidgets);

    await tester.tap(find.text('Пользователи'));
    await tester.pumpAndSettle();
    expect(find.text('Учётные записи (1)'), findsOneWidget);
    expect(find.text('ivan'), findsWidgets);

    await tester.enterText(find.byType(TextField).first, 'ivan');
    await tester.tap(find.text('Найти'));
    await tester.pumpAndSettle();
    expect(find.text('ivan'), findsWidgets);
    expect(find.text('Устройства (1)'), findsOneWidget);

    await tester.tap(find.text('Заблокировать'));
    await tester.pumpAndSettle();
    expect(find.text('Заблокировать учётную запись'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'подозрение на взлом');
    await tester.tap(find.text('Заблокировать').last);
    await tester.pumpAndSettle();

    expect(
      runner.calls.map((call) => call.action),
      contains(AdminAction.accountBlock),
    );
    expect(
      runner.calls
          .firstWhere((call) => call.action == AdminAction.accountBlock)
          .arguments,
      containsAllInOrder(['--reason', 'подозрение на взлом', '--yes']),
    );

    await tester.tap(find.text('Удалить учётную запись'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'запрос пользователя');
    await tester.tap(find.text('Удалить навсегда'));
    await tester.pumpAndSettle();
    expect(
      runner.calls.map((call) => call.action),
      contains(AdminAction.accountDelete),
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('Удалено:'), findsOneWidget);
  });

  testWidgets('настройки координатора применяются', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final runner = _Runner();
    final controller = ControlController(
      settings: const ControlSettings(
        host: 'coordinator.example',
        username: 'operator',
        privateKeyPath: '/tmp/key',
      ),
      api: AdminApi(runner),
    );
    await tester.pumpWidget(ControlApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Настройки').first);
    await tester.pumpAndSettle();
    expect(find.text('Ремонт'), findsOneWidget);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Применить'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'выключить ремонт');
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Применить'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      runner.calls.map((call) => call.action),
      contains(AdminAction.configSet),
    );
  });

  testWidgets('обзор помещается в окно 1024×780', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = ControlController(
      settings: const ControlSettings(
        host: 'coordinator.example',
        username: 'operator',
        privateKeyPath: '/tmp/key',
      ),
      api: AdminApi(_Runner()),
    );
    await tester.pumpWidget(ControlApp(controller: controller));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Обзор'), findsWidgets);
  });

  testWidgets('список хранителей помещается в окно 870×752', (tester) async {
    await tester.binding.setSurfaceSize(const Size(870, 752));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = ControlController(
      settings: const ControlSettings(
        host: 'coordinator.example',
        username: 'operator',
        privateKeyPath: '/tmp/key',
      ),
      api: AdminApi(_Runner()),
    );
    await tester.pumpWidget(ControlApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Хранители'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Узлы (1)'), findsOneWidget);
    expect(find.text('Показать'), findsOneWidget);
  });

  testWidgets('список пользователей помещается в окно 870×752', (tester) async {
    await tester.binding.setSurfaceSize(const Size(870, 752));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = ControlController(
      settings: const ControlSettings(
        host: 'coordinator.example',
        username: 'operator',
        privateKeyPath: '/tmp/key',
      ),
      api: AdminApi(_Runner()),
    );
    await tester.pumpWidget(ControlApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Пользователи'));
    await tester.pumpAndSettle();
    expect(find.text('Учётные записи (1)'), findsOneWidget);
    expect(find.text('ivan'), findsWidgets);
    await tester.enterText(find.byType(TextField).first, 'ivan');
    await tester.tap(find.text('Найти'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('ivan'), findsWidgets);
  });

  testWidgets('все разделы без overflow при 870×752', (tester) async {
    await tester.binding.setSurfaceSize(const Size(870, 752));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = ControlController(
      settings: const ControlSettings(
        host: 'coordinator.example',
        username: 'operator',
        privateKeyPath: '/tmp/key',
      ),
      api: AdminApi(_Runner()),
    );
    await tester.pumpWidget(ControlApp(controller: controller));
    await tester.pumpAndSettle();

    Future<void> open(String label) async {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
    }

    await open('Хранители');
    await tester.ensureVisible(find.text('ababababab…ababab'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ababababab…ababab'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'карточка узла');
    expect(find.text('Исключить'), findsOneWidget);

    await open('Сеть и данные');
    await tester.tap(find.text('Ремонт'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'ремонт');

    await open('Настройки');
    await open('Журнал');
    await open('Система');
    await open('Обзор');
  });

  testWidgets('все разделы без overflow при 760×700', (tester) async {
    await tester.binding.setSurfaceSize(const Size(760, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = ControlController(
      settings: const ControlSettings(
        host: 'coordinator.example',
        username: 'operator',
        privateKeyPath: '/tmp/key',
      ),
      api: AdminApi(_Runner()),
    );
    await tester.pumpWidget(ControlApp(controller: controller));
    await tester.pumpAndSettle();

    Future<void> open(String label) async {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
    }

    await open('Хранители');

    await open('Сеть и данные');
    await tester.tap(find.text('Ремонт'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'ремонт');

    await open('Настройки');
    await open('Журнал');
    await open('Система');
    await open('Обзор');
  });
}
