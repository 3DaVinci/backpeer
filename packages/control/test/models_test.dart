import 'package:control/control.dart';
import 'package:test/test.dart';

void main() {
  test('AccountDetail разбирает устройства, узлы и сегменты', () {
    final detail = AccountDetail.fromJson({
      'accountId': 'a' * 64,
      'login': 'ivan',
      'createdAt': '2026-01-01T00:00:00Z',
      'keyCopy': true,
      'blockedAt': null,
      'blockedReason': null,
      'objectBytes': 100,
      'fragmentBytes': 200,
      'lastActivityAt': '2026-01-02T00:00:00Z',
      'devices': [
        {
          'deviceId': 'd' * 64,
          'addedAt': '2026-01-01T00:00:00Z',
          'revokedAt': null,
          'revokedBy': null,
        },
      ],
      'objects': {
        'snapshots': {'count': 2, 'bytes': 80},
        'indexes': {'count': 1, 'bytes': 20},
      },
      'segments': {'allocated': 1, 'stored': 2, 'needsRepair': 0},
      'nodes': [
        {
          'nodeId': 'n' * 64,
          'ownerId': 'a' * 64,
          'ownerLogin': 'ivan',
          'capacityBytes': 1000,
          'freeBytes': 500,
          'online': true,
          'reputation': 0.7,
          'endpoints': ['tcp://1.2.3.4:9000'],
        },
      ],
    });
    expect(detail.login, 'ivan');
    expect(detail.devices.single.deviceId, 'd' * 64);
    expect(detail.snapshots['count'], 2);
    expect(detail.segments['stored'], 2);
    expect(detail.nodes.single.online, isTrue);
    expect(detail.nodes.single.reputation, 0.7);
  });

  test('NodeInfo терпит необязательные поля', () {
    final node = NodeInfo.fromJson({'nodeId': 'n' * 64, 'ownerId': 'o'});
    expect(node.endpoints, isEmpty);
    expect(node.reputation, 0);
    expect(node.excluded, isFalse);
  });

  test('RelayStats и RepairStats разбираются', () {
    final relay = RelayStats.fromJson({
      'days': 7,
      'relays': [
        {
          'relay': 'relay.example:8443',
          'lastReportAt': '2026-01-01T00:00:00Z',
          'listeners': 2,
          'sessions': 3,
          'sessionsOpened': 4,
          'bytes': 500,
          'nodesAssigned': 6,
        },
      ],
      'nodesOnRelay': 6,
      'accountsUsingRelay': 2,
      'traffic': {
        'relay': {'bytes': 500, 'connections': 3, 'accounts': 2},
      },
      'relayShare': 0.5,
    });
    expect(relay.relays.single.nodesAssigned, 6);
    expect(relay.traffic['relay']!.bytes, 500);
    expect(relay.relayShare, 0.5);

    final repair = RepairStats.fromJson({
      'hours': 24,
      'segments': 10,
      'storedDataBytes': 1000,
      'queue': {
        'segments': 2,
        'byLive': {'15': 1, '16': 1},
      },
      'minLive': 15,
      'nodesLost': 1,
      'executorsSuspended': 0,
      'jobs': {'running': 1, 'verifying': 2, 'done': 3, 'failed': 0},
      'fragmentsRestored': 4,
      'fragmentsFailedAudit': 0,
      'traffic': {
        'plannedBytes': 10,
        'downloadedBytes': 20,
        'uploadedBytes': 30,
        'bytesPerTbPerDay': 40,
        'modelBytesPerTbPerDay': 12000000000,
      },
      'relocations': {
        'nodesLeaving': 1,
        'running': 0,
        'done': 2,
        'failed': 0,
        'uploadedBytes': 50,
      },
    });
    expect(repair.queue.byLive['15'], 1);
    expect(repair.jobs.done, 3);
    expect(repair.traffic.bytesPerTbPerDay, 40);
    expect(repair.relocations.done, 2);
  });

  test('AuditEntry отличает успех от ошибки', () {
    final ok = AuditEntry.fromJson({
      'id': 1,
      'at': '2026-01-01T00:00:00Z',
      'osUser': 'operator',
      'dbUser': 'fs_admin',
      'command': 'account block',
      'arguments': {'account': 'ivan'},
      'reason': 'подозрение',
      'result': 'ok',
    });
    expect(ok.ok, isTrue);
    final failed = AuditEntry.fromJson({
      ...ok.toJsonForTest(),
      'result': 'error: нет',
    });
    expect(failed.ok, isFalse);
  });

  test('форма ответа проверяется', () {
    expect(() => AdminStats.fromJson({'accounts': 'много'}), returnsNormally);
    expect(
      () => AccountDetail.fromJson({'devices': 'нет'}),
      throwsA(isA<AdminProtocolException>()),
    );
  });
}

extension on AuditEntry {
  Map<String, Object?> toJsonForTest() => {
    'id': id,
    'at': at?.toUtc().toIso8601String(),
    'osUser': osUser,
    'dbUser': dbUser,
    'command': command,
    'arguments': arguments,
    'reason': reason,
    'result': result,
  };
}
