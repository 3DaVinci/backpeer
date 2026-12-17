import 'package:control/src/errors.dart';

/// Разбор JSON-ответов `coordinator admin --json`.
///
/// Координатор уже проверяет данные; здесь только форма ответа. Ошибка формы
/// — [AdminProtocolException], чтобы интерфейс не показывал половину таблицы.

Map<String, Object?> _map(Object? value, String what) {
  if (value is Map<String, Object?>) return value;
  if (value is Map) return value.cast<String, Object?>();
  throw AdminProtocolException('$what: ожидался объект');
}

List<Object?> _list(Object? value, String what) {
  if (value is List<Object?>) return value;
  if (value is List) return value.cast<Object?>();
  throw AdminProtocolException('$what: ожидался массив');
}

String? _text(Object? value) => value is String ? value : null;

int _int(Object? value, {int fallback = 0}) => switch (value) {
  final int v => v,
  final num v => v.toInt(),
  _ => fallback,
};

double _double(Object? value, {double fallback = 0}) => switch (value) {
  final num v => v.toDouble(),
  _ => fallback,
};

DateTime? _date(Object? value) {
  final text = _text(value);
  if (text == null || text.isEmpty) return null;
  return DateTime.tryParse(text)?.toLocal();
}

Map<String, int> _counts(Object? value, String what) {
  final map = _map(value, what);
  return {for (final entry in map.entries) entry.key: _int(entry.value)};
}

/// Краткая запись учётной записи из `account find`.
final class AccountSummary {
  const new({
    required this.accountId,
    required this.login,
    required this.createdAt,
    required this.blockedAt,
    required this.matchedBy,
    this.keyCopy = false,
    this.objectBytes = 0,
    this.fragmentBytes = 0,
  });

  factory fromJson(Map<String, Object?> json) => AccountSummary(
    accountId: _text(json['accountId']) ?? '',
    login: _text(json['login']),
    createdAt: _date(json['createdAt']),
    blockedAt: _date(json['blockedAt']),
    matchedBy: _text(json['matchedBy']),
    keyCopy: json['keyCopy'] == true,
    objectBytes: _int(json['objectBytes']),
    fragmentBytes: _int(json['fragmentBytes']),
  );

  final String accountId;
  final String? login;
  final DateTime? createdAt;
  final DateTime? blockedAt;

  /// `login`, `account`, `device` или `node`.
  final String? matchedBy;
  final bool keyCopy;
  final int objectBytes;
  final int fragmentBytes;

  bool get blocked => blockedAt != null;
}

/// Страница списка учётных записей из `account list`.
final class AccountListPage {
  const new({
    required this.accounts,
    required this.total,
    required this.limit,
    required this.offset,
  });

  // ignore: unnecessary_type_name_in_constructor — языковая версия 3.13.
  factory AccountListPage.fromJson(Map<String, Object?> json) =>
      AccountListPage(
        accounts: [
          for (final item in _list(json['accounts'] ?? const [], 'accounts'))
            AccountSummary.fromJson(_map(item, 'account')),
        ],
        total: _int(json['total']),
        limit: _int(json['limit']),
        offset: _int(json['offset']),
      );

  final List<AccountSummary> accounts;
  final int total;
  final int limit;
  final int offset;

  bool get hasMore => offset + accounts.length < total;
}

/// Устройство учётной записи.
final class DeviceInfo {
  const new({
    required this.deviceId,
    required this.addedAt,
    required this.revokedAt,
    required this.revokedBy,
  });

  factory fromJson(Map<String, Object?> json) => DeviceInfo(
    deviceId: _text(json['deviceId']) ?? '',
    addedAt: _date(json['addedAt']),
    revokedAt: _date(json['revokedAt']),
    revokedBy: _text(json['revokedBy']),
  );

  final String deviceId;
  final DateTime? addedAt;
  final DateTime? revokedAt;

  /// `account`, `operator` или `null`.
  final String? revokedBy;

  bool get revoked => revokedAt != null;
}

/// Подробности учётной записи из `account show`.
final class AccountDetail {
  const new({
    required this.accountId,
    required this.login,
    required this.createdAt,
    required this.keyCopy,
    required this.blockedAt,
    required this.blockedReason,
    required this.objectBytes,
    required this.fragmentBytes,
    required this.lastActivityAt,
    required this.devices,
    required this.snapshots,
    required this.indexes,
    required this.segments,
    required this.nodes,
  });

  factory fromJson(Map<String, Object?> json) {
    final objects = _map(json['objects'] ?? const {}, 'objects');
    Map<String, int> kind(String name) {
      final value = objects[name];
      if (value == null) return const {'count': 0, 'bytes': 0};
      final map = _map(value, name);
      return {'count': _int(map['count']), 'bytes': _int(map['bytes'])};
    }

    return AccountDetail(
      accountId: _text(json['accountId']) ?? '',
      login: _text(json['login']),
      createdAt: _date(json['createdAt']),
      keyCopy: json['keyCopy'] == true,
      blockedAt: _date(json['blockedAt']),
      blockedReason: _text(json['blockedReason']),
      objectBytes: _int(json['objectBytes']),
      fragmentBytes: _int(json['fragmentBytes']),
      lastActivityAt: _date(json['lastActivityAt']),
      devices: [
        for (final item in _list(json['devices'] ?? const [], 'devices'))
          DeviceInfo.fromJson(_map(item, 'device')),
      ],
      snapshots: kind('snapshots'),
      indexes: kind('indexes'),
      segments: _counts(json['segments'] ?? const {}, 'segments'),
      nodes: [
        for (final item in _list(json['nodes'] ?? const [], 'nodes'))
          NodeInfo.fromJson(_map(item, 'node')),
      ],
    );
  }

  final String accountId;
  final String? login;
  final DateTime? createdAt;
  final bool keyCopy;
  final DateTime? blockedAt;
  final String? blockedReason;
  final int objectBytes;
  final int fragmentBytes;
  final DateTime? lastActivityAt;
  final List<DeviceInfo> devices;
  final Map<String, int> snapshots;
  final Map<String, int> indexes;
  final Map<String, int> segments;
  final List<NodeInfo> nodes;

  bool get blocked => blockedAt != null;
}

/// Узел-хранитель из `node list` и `node show`.
final class NodeInfo {
  const new({
    required this.nodeId,
    required this.ownerId,
    required this.ownerLogin,
    required this.subnet,
    required this.availability,
    required this.capacityBytes,
    required this.freeBytes,
    required this.online,
    required this.onProbation,
    required this.lastHeartbeatAt,
    required this.registeredAt,
    required this.removedAt,
    required this.excludedAt,
    required this.excludedReason,
    required this.endpoints,
    required this.software,
    required this.auditsPassed,
    required this.auditsFailed,
    required this.lastAuditAt,
    required this.auditWindowFailures,
    required this.auditLatencyMs,
    required this.reputation,
    required this.storedFragments,
    required this.storedBytes,
  });

  factory fromJson(Map<String, Object?> json) => NodeInfo(
    nodeId: _text(json['nodeId']) ?? '',
    ownerId: _text(json['ownerId']) ?? '',
    ownerLogin: _text(json['ownerLogin']),
    subnet: _text(json['subnet']),
    availability: _double(json['availability']),
    capacityBytes: _int(json['capacityBytes']),
    freeBytes: _int(json['freeBytes']),
    online: json['online'] == true,
    onProbation: json['onProbation'] == true,
    lastHeartbeatAt: _date(json['lastHeartbeatAt']),
    registeredAt: _date(json['registeredAt']),
    removedAt: _date(json['removedAt']),
    excludedAt: _date(json['excludedAt']),
    excludedReason: _text(json['excludedReason']),
    endpoints: [
      for (final item in _list(json['endpoints'] ?? const [], 'endpoints'))
        if (item is String) item,
    ],
    software: _text(json['software']) ?? '',
    auditsPassed: _int(json['auditsPassed']),
    auditsFailed: _int(json['auditsFailed']),
    lastAuditAt: _date(json['lastAuditAt']),
    auditWindowFailures: _int(json['auditWindowFailures']),
    auditLatencyMs: json['auditLatencyMs'] == null
        ? null
        : _int(json['auditLatencyMs']),
    reputation: _double(json['reputation']),
    storedFragments: _int(json['storedFragments']),
    storedBytes: _int(json['storedBytes']),
  );

  final String nodeId;
  final String ownerId;
  final String? ownerLogin;
  final String? subnet;
  final double availability;
  final int capacityBytes;
  final int freeBytes;
  final bool online;
  final bool onProbation;
  final DateTime? lastHeartbeatAt;
  final DateTime? registeredAt;
  final DateTime? removedAt;
  final DateTime? excludedAt;
  final String? excludedReason;
  final List<String> endpoints;
  final String software;
  final int auditsPassed;
  final int auditsFailed;
  final DateTime? lastAuditAt;
  final int auditWindowFailures;
  final int? auditLatencyMs;
  final double reputation;

  /// Только в `node show`.
  final int storedFragments;
  final int storedBytes;

  bool get excluded => excludedAt != null;
  bool get removed => removedAt != null;
}

/// Сводка `stats`.
final class AdminStats {
  const new({
    required this.accounts,
    required this.accountsBlocked,
    required this.devicesActive,
    required this.nodes,
    required this.nodesOnline,
    required this.nodesExcluded,
    required this.nodesOnProbation,
    required this.capacityBytes,
    required this.objectBytes,
    required this.fragmentBytes,
    required this.segments,
    required this.segmentsByStoredFragments,
  });

  factory fromJson(Map<String, Object?> json) => AdminStats(
    accounts: _int(json['accounts']),
    accountsBlocked: _int(json['accountsBlocked']),
    devicesActive: _int(json['devicesActive']),
    nodes: _int(json['nodes']),
    nodesOnline: _int(json['nodesOnline']),
    nodesExcluded: _int(json['nodesExcluded']),
    nodesOnProbation: _int(json['nodesOnProbation']),
    capacityBytes: _int(json['capacityBytes']),
    objectBytes: _int(json['objectBytes']),
    fragmentBytes: _int(json['fragmentBytes']),
    segments: _counts(json['segments'] ?? const {}, 'segments'),
    segmentsByStoredFragments: {
      for (final entry in _map(
        json['segmentsByStoredFragments'] ?? const {},
        'segmentsByStoredFragments',
      ).entries)
        entry.key: _int(entry.value),
    },
  );

  final int accounts;
  final int accountsBlocked;
  final int devicesActive;
  final int nodes;
  final int nodesOnline;
  final int nodesExcluded;
  final int nodesOnProbation;
  final int capacityBytes;
  final int objectBytes;
  final int fragmentBytes;
  final Map<String, int> segments;

  /// «Сколько сохранённых фрагментов у сегмента» → число сегментов.
  final Map<String, int> segmentsByStoredFragments;
}

/// Один relay в `relay stats`.
final class RelayInfo {
  const new({
    required this.relay,
    required this.lastReportAt,
    required this.listeners,
    required this.sessions,
    required this.sessionsOpened,
    required this.bytes,
    required this.nodesAssigned,
  });

  factory fromJson(Map<String, Object?> json) => RelayInfo(
    relay: _text(json['relay']) ?? '',
    lastReportAt: _date(json['lastReportAt']),
    listeners: _int(json['listeners']),
    sessions: _int(json['sessions']),
    sessionsOpened: _int(json['sessionsOpened']),
    bytes: _int(json['bytes']),
    nodesAssigned: _int(json['nodesAssigned']),
  );

  final String relay;
  final DateTime? lastReportAt;
  final int listeners;
  final int sessions;
  final int sessionsOpened;
  final int bytes;
  final int nodesAssigned;
}

/// Трафик по способу подключения.
final class TrafficInfo {
  const new({
    required this.bytes,
    required this.connections,
    required this.accounts,
  });

  factory fromJson(Map<String, Object?> json) => TrafficInfo(
    bytes: _int(json['bytes']),
    connections: _int(json['connections']),
    accounts: _int(json['accounts']),
  );

  final int bytes;
  final int connections;
  final int accounts;
}

/// Ответ `relay stats`.
final class RelayStats {
  const new({
    required this.days,
    required this.relays,
    required this.nodesOnRelay,
    required this.accountsUsingRelay,
    required this.traffic,
    required this.relayShare,
  });

  factory fromJson(Map<String, Object?> json) {
    final traffic = _map(json['traffic'] ?? const {}, 'traffic');
    return RelayStats(
      days: _int(json['days']),
      relays: [
        for (final item in _list(json['relays'] ?? const [], 'relays'))
          RelayInfo.fromJson(_map(item, 'relay')),
      ],
      nodesOnRelay: _int(json['nodesOnRelay']),
      accountsUsingRelay: _int(json['accountsUsingRelay']),
      traffic: {
        for (final entry in traffic.entries)
          entry.key: TrafficInfo.fromJson(_map(entry.value, entry.key)),
      },
      relayShare: json['relayShare'] == null
          ? null
          : _double(json['relayShare']),
    );
  }

  final int days;
  final List<RelayInfo> relays;
  final int nodesOnRelay;
  final int accountsUsingRelay;
  final Map<String, TrafficInfo> traffic;

  /// Доля relay в трафике фрагментов, 0…1; `null` — трафика не было.
  final double? relayShare;
}

/// Очередь ремонта по числу живых фрагментов.
final class RepairQueue {
  const new({required this.segments, required this.byLive});

  factory fromJson(Map<String, Object?> json) => RepairQueue(
    segments: _int(json['segments']),
    byLive: _counts(json['byLive'] ?? const {}, 'byLive'),
  );

  final int segments;
  final Map<String, int> byLive;
}

/// Задания ремонта.
final class RepairJobs {
  const new({
    required this.running,
    required this.verifying,
    required this.done,
    required this.failed,
  });

  factory fromJson(Map<String, Object?> json) => RepairJobs(
    running: _int(json['running']),
    verifying: _int(json['verifying']),
    done: _int(json['done']),
    failed: _int(json['failed']),
  );

  final int running;
  final int verifying;
  final int done;
  final int failed;
}

/// Трафик ремонта.
final class RepairTraffic {
  const new({
    required this.plannedBytes,
    required this.downloadedBytes,
    required this.uploadedBytes,
    required this.bytesPerTbPerDay,
    required this.modelBytesPerTbPerDay,
  });

  factory fromJson(Map<String, Object?> json) => RepairTraffic(
    plannedBytes: _int(json['plannedBytes']),
    downloadedBytes: _int(json['downloadedBytes']),
    uploadedBytes: _int(json['uploadedBytes']),
    bytesPerTbPerDay: json['bytesPerTbPerDay'] == null
        ? null
        : _int(json['bytesPerTbPerDay']),
    modelBytesPerTbPerDay: _int(json['modelBytesPerTbPerDay']),
  );

  final int plannedBytes;
  final int downloadedBytes;
  final int uploadedBytes;
  final int? bytesPerTbPerDay;
  final int modelBytesPerTbPerDay;
}

/// Перенос фрагментов при выходе узла.
final class RepairRelocations {
  const new({
    required this.nodesLeaving,
    required this.running,
    required this.done,
    required this.failed,
    required this.uploadedBytes,
  });

  factory fromJson(Map<String, Object?> json) => RepairRelocations(
    nodesLeaving: _int(json['nodesLeaving']),
    running: _int(json['running']),
    done: _int(json['done']),
    failed: _int(json['failed']),
    uploadedBytes: _int(json['uploadedBytes']),
  );

  final int nodesLeaving;
  final int running;
  final int done;
  final int failed;
  final int uploadedBytes;
}

/// Ответ `repair stats`.
final class RepairStats {
  const new({
    required this.hours,
    required this.segments,
    required this.storedDataBytes,
    required this.queue,
    required this.minLive,
    required this.nodesLost,
    required this.executorsSuspended,
    required this.jobs,
    required this.fragmentsRestored,
    required this.fragmentsFailedAudit,
    required this.traffic,
    required this.relocations,
  });

  factory fromJson(Map<String, Object?> json) => RepairStats(
    hours: _int(json['hours']),
    segments: _int(json['segments']),
    storedDataBytes: _int(json['storedDataBytes']),
    queue: RepairQueue.fromJson(_map(json['queue'] ?? const {}, 'queue')),
    minLive: json['minLive'] == null ? null : _int(json['minLive']),
    nodesLost: _int(json['nodesLost']),
    executorsSuspended: _int(json['executorsSuspended']),
    jobs: RepairJobs.fromJson(_map(json['jobs'] ?? const {}, 'jobs')),
    fragmentsRestored: _int(json['fragmentsRestored']),
    fragmentsFailedAudit: _int(json['fragmentsFailedAudit']),
    traffic: RepairTraffic.fromJson(
      _map(json['traffic'] ?? const {}, 'traffic'),
    ),
    relocations: RepairRelocations.fromJson(
      _map(json['relocations'] ?? const {}, 'relocations'),
    ),
  );

  final int hours;
  final int segments;
  final int storedDataBytes;
  final RepairQueue queue;
  final int? minLive;
  final int nodesLost;
  final int executorsSuspended;
  final RepairJobs jobs;
  final int fragmentsRestored;
  final int fragmentsFailedAudit;
  final RepairTraffic traffic;
  final RepairRelocations relocations;
}

/// Запись `admin_audit`.
final class AuditEntry {
  const new({
    required this.id,
    required this.at,
    required this.osUser,
    required this.dbUser,
    required this.command,
    required this.arguments,
    required this.reason,
    required this.result,
  });

  factory fromJson(Map<String, Object?> json) => AuditEntry(
    id: _int(json['id']),
    at: _date(json['at']),
    osUser: _text(json['osUser']) ?? '',
    dbUser: _text(json['dbUser']) ?? '',
    command: _text(json['command']) ?? '',
    arguments: json['arguments'],
    reason: _text(json['reason']),
    result: _text(json['result']) ?? '',
  );

  final int id;
  final DateTime? at;
  final String osUser;
  final String dbUser;
  final String command;
  final Object? arguments;
  final String? reason;
  final String result;

  bool get ok => result == 'ok' || result == 'unchanged';
}

/// Результат изменяющей команды: `changed` и исходный JSON.
final class MutationOutcome {
  const new({required this.changed, required this.raw});

  factory fromJson(Map<String, Object?> json) =>
      MutationOutcome(changed: json['changed'] == true, raw: json);

  final bool changed;
  final Map<String, Object?> raw;
}

/// Итог `account delete`.
final class AccountDeletionResult {
  const new({
    required this.accountId,
    required this.login,
    required this.changed,
    required this.devices,
    required this.objects,
    required this.segments,
    required this.nodes,
    required this.fragments,
    required this.segmentsRepairing,
    required this.loginAttempts,
  });

  // ignore: unnecessary_type_name_in_constructor — языковая версия 3.13.
  factory AccountDeletionResult.fromJson(Map<String, Object?> json) =>
      AccountDeletionResult(
        accountId: _text(json['accountId']) ?? '',
        login: _text(json['login']),
        changed: json['changed'] == true,
        devices: _int(json['devices']),
        objects: _int(json['objects']),
        segments: _int(json['segments']),
        nodes: _int(json['nodes']),
        fragments: _int(json['fragments']),
        segmentsRepairing: _int(json['segmentsRepairing']),
        loginAttempts: _int(json['loginAttempts']),
      );

  final String accountId;
  final String? login;
  final bool changed;
  final int devices;
  final int objects;
  final int segments;
  final int nodes;
  final int fragments;
  final int segmentsRepairing;
  final int loginAttempts;
}

/// Одна изменяемая настройка координатора (`config get`).
final class RuntimeSettingEntry {
  const new({
    required this.key,
    required this.group,
    required this.type,
    required this.unit,
    required this.value,
    required this.base,
    required this.override,
    required this.overridden,
    required this.min,
    required this.max,
    required this.updatedAt,
    required this.updatedBy,
  });

  // ignore: unnecessary_type_name_in_constructor — языковая версия 3.13.
  factory RuntimeSettingEntry.fromJson(Map<String, Object?> json) {
    num? number(Object? v) => v is num ? v : null;
    return RuntimeSettingEntry(
      key: _text(json['key']) ?? '',
      group: _text(json['group']) ?? '',
      type: _text(json['type']) ?? '',
      unit: _text(json['unit']),
      value: json['value'],
      base: json['base'],
      override: json['override'],
      overridden: json['overridden'] == true,
      min: number(json['min']),
      max: number(json['max']),
      updatedAt: _date(json['updatedAt']),
      updatedBy: _text(json['updatedBy']),
    );
  }

  final String key;
  final String group;
  final String type;
  final String? unit;
  final Object? value;
  final Object? base;
  final Object? override;
  final bool overridden;
  final num? min;
  final num? max;
  final DateTime? updatedAt;
  final String? updatedBy;
}
