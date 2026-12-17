import 'package:coordinator/src/audits/audit_service.dart';
import 'package:coordinator/src/config.dart';
import 'package:coordinator/src/economy/economy_policy.dart';
import 'package:coordinator/src/nodes/node_channels.dart';
import 'package:coordinator/src/nodes/node_pairing.dart';
import 'package:coordinator/src/nodes/node_policy.dart';
import 'package:coordinator/src/nodes/rendezvous.dart';
import 'package:coordinator/src/placement/placement_policy.dart';
import 'package:coordinator/src/relay/relay_policy.dart';
import 'package:coordinator/src/repair/repair_service.dart';
import 'package:coordinator/src/segments/allocated_gc.dart';
import 'package:coordinator/src/stats/network_stats.dart';

/// Тип значения изменяемой без перезапуска настройки.
enum RuntimeSettingType { boolean, integer, decimal, string }

/// Описание одной настройки, которую координатор перечитывает из базы
/// (задача 8.10.1).
final class RuntimeSettingDefinition {
  const new({
    required this.key,
    required this.group,
    required this.type,
    this.min,
    this.max,
    this.unit,
  });

  final String key;
  final String group;
  final RuntimeSettingType type;
  final num? min;
  final num? max;
  final String? unit;

  /// Разбирает значение из CLI/JSON и проверяет тип и диапазон.
  Object normalize(Object? raw) {
    final Object value;
    switch (type) {
      case RuntimeSettingType.boolean:
        value = switch (raw) {
          final bool b => b,
          final String s when s.toLowerCase() == 'true' => true,
          final String s when s.toLowerCase() == 'false' => false,
          _ => throw RuntimeSettingsException(
            'настройка $key должна быть true или false',
          ),
        };
      case RuntimeSettingType.integer:
        final parsed = switch (raw) {
          final int i => i,
          final String s => int.tryParse(s),
          _ => null,
        };
        if (parsed == null) {
          throw RuntimeSettingsException('настройка $key должна быть целым');
        }
        value = parsed;
      case RuntimeSettingType.decimal:
        final parsed = switch (raw) {
          final num n => n.toDouble(),
          final String s => double.tryParse(s),
          _ => null,
        };
        if (parsed == null || !parsed.isFinite) {
          throw RuntimeSettingsException('настройка $key должна быть числом');
        }
        value = parsed;
      case RuntimeSettingType.string:
        if (raw is! String) {
          throw RuntimeSettingsException('настройка $key должна быть строкой');
        }
        if (raw.length > 4096 || raw.contains('\u0000')) {
          throw RuntimeSettingsException('настройка $key слишком длинная');
        }
        value = raw.trim();
    }
    if (value is num) {
      final n = value;
      if (min != null && n < min!) {
        throw RuntimeSettingsException('настройка $key меньше минимума $min');
      }
      if (max != null && n > max!) {
        throw RuntimeSettingsException('настройка $key больше максимума $max');
      }
    }
    return value;
  }
}

/// Ошибка разбора или проверки изменяемой настройки.
final class RuntimeSettingsException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Полный набор изменяемых настроек: базовые значения из конфигурации и
/// переопределения из таблицы `settings`.
final class RuntimeSettings {
  const new(this.values, {this.base});

  // ignore: unnecessary_type_name_in_constructor — языковая версия 3.13.
  factory RuntimeSettings.from(
    CoordinatorConfig config,
    Map<String, Object?> overrides,
  ) {
    final values = defaults(config);
    for (final entry in overrides.entries) {
      final definition = _byKey[entry.key];
      if (definition == null) {
        throw RuntimeSettingsException('неизвестная настройка ${entry.key}');
      }
      values[entry.key] = definition.normalize(entry.value);
    }
    final window = values['audits.window']! as int;
    if ((values['audits.exclude_failures']! as int) > window) {
      throw const RuntimeSettingsException(
        'audits.exclude_failures не больше audits.window',
      );
    }
    return RuntimeSettings(values, base: config);
  }

  final Map<String, Object?> values;

  /// Исходная конфигурация: из неё берутся поля, которые не меняются на
  /// ходу (адреса relay, сокет сводника, параметры запуска).
  final CoordinatorConfig? base;

  static RuntimeSettingDefinition _def({
    required String key,
    required String group,
    required RuntimeSettingType type,
    num? min,
    num? max,
    String? unit,
  }) => RuntimeSettingDefinition(
    key: key,
    group: group,
    type: type,
    min: min,
    max: max,
    unit: unit,
  );

  static final List<RuntimeSettingDefinition> definitions = [
    _def(
      key: 'repair.enabled',
      group: 'repair',
      type: RuntimeSettingType.boolean,
      unit: 'bool',
    ),
    _def(
      key: 'repair.offline_hours',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0.0002777777777777778,
      max: 8760,
      unit: 'hours',
    ),
    _def(
      key: 'repair.lazy_margin',
      group: 'repair',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 254,
      unit: 'count',
    ),
    _def(
      key: 'repair.lazy_hours',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 720,
      unit: 'hours',
    ),
    _def(
      key: 'repair.damaged_hours',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 8760,
      unit: 'hours',
    ),
    _def(
      key: 'repair.max_jobs',
      group: 'repair',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 100000,
      unit: 'count',
    ),
    _def(
      key: 'repair.max_bytes_per_hour',
      group: 'repair',
      type: RuntimeSettingType.integer,
      min: 1048576,
      max: 1152921504606846976,
      unit: 'bytes',
    ),
    _def(
      key: 'repair.retry_minutes',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 1440,
      unit: 'minutes',
    ),
    _def(
      key: 'repair.job_minutes',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 60,
      unit: 'minutes',
    ),
    _def(
      key: 'repair.executor_min_reputation',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 1,
      unit: 'reputation',
    ),
    _def(
      key: 'repair.verify_hours',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0.016666666666666666,
      max: 168,
      unit: 'hours',
    ),
    _def(
      key: 'repair.suspend_hours',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 8760,
      unit: 'hours',
    ),
    _def(
      key: 'repair.max_relocations',
      group: 'repair',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 100000,
      unit: 'count',
    ),
    _def(
      key: 'repair.relocations_per_node',
      group: 'repair',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 64,
      unit: 'count',
    ),
    _def(
      key: 'audits.enabled',
      group: 'audits',
      type: RuntimeSettingType.boolean,
      unit: 'bool',
    ),
    _def(
      key: 'audits.interval_minutes',
      group: 'audits',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 43200,
      unit: 'minutes',
    ),
    _def(
      key: 'audits.new_node_interval_minutes',
      group: 'audits',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 43200,
      unit: 'minutes',
    ),
    _def(
      key: 'audits.new_node_days',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 365,
      unit: 'days',
    ),
    _def(
      key: 'audits.suspect_interval_minutes',
      group: 'audits',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 1440,
      unit: 'minutes',
    ),
    _def(
      key: 'audits.recheck_minutes',
      group: 'audits',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 1440,
      unit: 'minutes',
    ),
    _def(
      key: 'audits.window',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 1000,
      unit: 'count',
    ),
    _def(
      key: 'audits.exclude_failures',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 1000,
      unit: 'count',
    ),
    _def(
      key: 'audits.max_per_second',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000,
      unit: 'count',
    ),
    _def(
      key: 'audits.max_concurrent',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000,
      unit: 'count',
    ),
    _def(
      key: 'audits.retention_days',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 3650,
      unit: 'days',
    ),
    _def(
      key: 'limits.ip_per_second',
      group: 'limits',
      type: RuntimeSettingType.decimal,
      min: 0.001,
      max: 1000000,
      unit: 'perSecond',
    ),
    _def(
      key: 'limits.ip_burst',
      group: 'limits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000000,
      unit: 'count',
    ),
    _def(
      key: 'limits.key_per_second',
      group: 'limits',
      type: RuntimeSettingType.decimal,
      min: 0.001,
      max: 1000000,
      unit: 'perSecond',
    ),
    _def(
      key: 'limits.key_burst',
      group: 'limits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000000,
      unit: 'count',
    ),
    _def(
      key: 'limits.login_per_minute',
      group: 'limits',
      type: RuntimeSettingType.decimal,
      min: 0.001,
      max: 60000000,
      unit: 'perMinute',
    ),
    _def(
      key: 'limits.login_burst',
      group: 'limits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000000,
      unit: 'count',
    ),
    _def(
      key: 'listen.trust_forwarded_for',
      group: 'listen',
      type: RuntimeSettingType.boolean,
      unit: 'bool',
    ),
    _def(
      key: 'accounts.max_devices',
      group: 'accounts',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 100,
      unit: 'count',
    ),
    _def(
      key: 'accounts.max_object_bytes',
      group: 'accounts',
      type: RuntimeSettingType.integer,
      min: 1048576,
      max: 1125899906842624,
      unit: 'bytes',
    ),
    _def(
      key: 'nodes.min_capacity_bytes',
      group: 'nodes',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 1152921504606846976,
      unit: 'bytes',
    ),
    _def(
      key: 'nodes.max_per_account',
      group: 'nodes',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 1000,
      unit: 'count',
    ),
    _def(
      key: 'nodes.heartbeat_seconds',
      group: 'nodes',
      type: RuntimeSettingType.decimal,
      min: 10,
      max: 3600,
      unit: 'seconds',
    ),
    _def(
      key: 'nodes.check_private_addresses',
      group: 'nodes',
      type: RuntimeSettingType.boolean,
      unit: 'bool',
    ),
    _def(
      key: 'nodes.reachability_timeout_ms',
      group: 'nodes',
      type: RuntimeSettingType.integer,
      min: 100,
      max: 60000,
      unit: 'milliseconds',
    ),
    _def(
      key: 'pairing.ttl_seconds',
      group: 'pairing',
      type: RuntimeSettingType.integer,
      min: 30,
      max: 3600,
      unit: 'seconds',
    ),
    _def(
      key: 'pairing.max_attempts',
      group: 'pairing',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 100,
      unit: 'count',
    ),
    _def(
      key: 'channels.max_connections',
      group: 'channels',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 1000000,
      unit: 'count',
    ),
    _def(
      key: 'channels.ping_seconds',
      group: 'channels',
      type: RuntimeSettingType.decimal,
      min: 5,
      max: 600,
      unit: 'seconds',
    ),
    _def(
      key: 'placement.min_availability',
      group: 'placement',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 1,
      unit: 'availability',
    ),
    _def(
      key: 'placement.probation_hours',
      group: 'placement',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 8760,
      unit: 'hours',
    ),
    _def(
      key: 'placement.max_probation_share',
      group: 'placement',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 1,
      unit: 'share',
    ),
    _def(
      key: 'placement.probation_max_bytes',
      group: 'placement',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 1152921504606846976,
      unit: 'bytes',
    ),
    _def(
      key: 'placement.min_reputation',
      group: 'placement',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 1,
      unit: 'reputation',
    ),
    _def(
      key: 'placement.ticket_minutes',
      group: 'placement',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 60,
      unit: 'minutes',
    ),
    _def(
      key: 'placement.distinct_subnets',
      group: 'placement',
      type: RuntimeSettingType.boolean,
      unit: 'bool',
    ),
    _def(
      key: 'placement.candidates_cache_ms',
      group: 'placement',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 60000,
      unit: 'milliseconds',
    ),
    _def(
      key: 'segments.allocated_enabled',
      group: 'segments',
      type: RuntimeSettingType.boolean,
      unit: 'bool',
    ),
    _def(
      key: 'segments.allocated_ttl_hours',
      group: 'segments',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 8760,
      unit: 'hours',
    ),
    _def(
      key: 'segments.allocated_tick_minutes',
      group: 'segments',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 1440,
      unit: 'minutes',
    ),
    _def(
      key: 'segments.allocated_batch',
      group: 'segments',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 1000,
      unit: 'count',
    ),
    _def(
      key: 'rendezvous.per_minute',
      group: 'rendezvous',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000,
      unit: 'perMinute',
    ),
    _def(
      key: 'relay.pass_minutes',
      group: 'relay',
      type: RuntimeSettingType.integer,
      min: 5,
      max: 120,
      unit: 'minutes',
    ),
    _def(
      key: 'relay.pass_bytes',
      group: 'relay',
      type: RuntimeSettingType.integer,
      min: 1048576,
      max: 1125899906842624,
      unit: 'bytes',
    ),
    _def(
      key: 'relay.account_bytes_per_day',
      group: 'relay',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 1125899906842624,
      unit: 'bytes',
    ),
    _def(
      key: 'relay.report_seconds',
      group: 'relay',
      type: RuntimeSettingType.integer,
      min: 5,
      max: 3600,
      unit: 'seconds',
    ),
    _def(
      key: 'relay.per_minute',
      group: 'relay',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000,
      unit: 'perMinute',
    ),
    _def(
      key: 'economy.data_credits_per_tb_month',
      group: 'economy',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 1073741824,
      unit: 'credits',
    ),
    _def(
      key: 'economy.store_credits_per_tb_month',
      group: 'economy',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 1073741824,
      unit: 'credits',
    ),
    _def(
      key: 'economy.barter_ratio',
      group: 'economy',
      type: RuntimeSettingType.decimal,
      min: 0.001,
      max: 1000000,
      unit: 'ratio',
    ),
    _def(
      key: 'economy.starter_credits',
      group: 'economy',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 1073741824,
      unit: 'credits',
    ),
    _def(
      key: 'economy.history_limit',
      group: 'economy',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 1000,
      unit: 'count',
    ),
    _def(
      key: 'stats.enabled',
      group: 'stats',
      type: RuntimeSettingType.boolean,
      unit: 'bool',
    ),
    _def(key: 'stats.origins', group: 'stats', type: RuntimeSettingType.string),
    _def(
      key: 'stats.per_minute',
      group: 'stats',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 100000,
      unit: 'perMinute',
    ),
    _def(
      key: 'stats.max_age_seconds',
      group: 'stats',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 3600,
      unit: 'seconds',
    ),
    _def(
      key: 'stats.min_city_hosts',
      group: 'stats',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 100000,
      unit: 'count',
    ),
  ];

  static final Map<String, RuntimeSettingDefinition> _byKey = {
    for (final definition in definitions) definition.key: definition,
  };

  static RuntimeSettingDefinition? definition(String key) => _byKey[key];

  /// Значения из конфигурации без переопределений из базы.
  static Map<String, Object?> defaults(CoordinatorConfig config) {
    final repair = config.repair;
    final audits = config.audits;
    final limits = config.limits;
    final nodes = config.nodes;
    final pairing = config.pairing;
    final channels = config.channels;
    final placement = config.placement;
    final allocated = config.segments;
    final relay = config.relay;
    final economy = config.economy;
    final stats = config.stats;
    final rendezvous = config.rendezvous;
    double hours(Duration d) => d.inMicroseconds / Duration.microsecondsPerHour;
    double minutes(Duration d) =>
        d.inMicroseconds / Duration.microsecondsPerMinute;
    double seconds(Duration d) =>
        d.inMicroseconds / Duration.microsecondsPerSecond;
    return {
      'repair.enabled': repair.enabled,
      'repair.offline_hours': hours(repair.offline),
      'repair.lazy_margin': repair.lazyMargin,
      'repair.lazy_hours': hours(repair.lazyDelay),
      'repair.damaged_hours': hours(repair.damagedDelay),
      'repair.max_jobs': repair.maxJobs,
      'repair.max_bytes_per_hour': repair.maxBytesPerHour,
      'repair.retry_minutes': minutes(repair.retryDelay),
      'repair.job_minutes': minutes(repair.jobTimeout),
      'repair.executor_min_reputation': repair.executorMinReputation,
      'repair.verify_hours': hours(repair.verifyTimeout),
      'repair.suspend_hours': hours(repair.suspend),
      'repair.max_relocations': repair.maxRelocations,
      'repair.relocations_per_node': repair.relocationsPerNode,
      'audits.enabled': audits.enabled,
      'audits.interval_minutes': minutes(audits.interval),
      'audits.new_node_interval_minutes': minutes(audits.newNodeInterval),
      'audits.new_node_days': audits.newNodeAge.inDays,
      'audits.suspect_interval_minutes': minutes(audits.suspectInterval),
      'audits.recheck_minutes': minutes(audits.recheckDelay),
      'audits.window': audits.window,
      'audits.exclude_failures': audits.excludeFailures,
      'audits.max_per_second': audits.maxPerSecond,
      'audits.max_concurrent': audits.maxConcurrent,
      'audits.retention_days': audits.retention.inDays,
      'limits.ip_per_second': limits.ipPerSecond,
      'limits.ip_burst': limits.ipBurst,
      'limits.key_per_second': limits.keyPerSecond,
      'limits.key_burst': limits.keyBurst,
      'limits.login_per_minute': limits.loginPerMinute,
      'limits.login_burst': limits.loginBurst,
      'listen.trust_forwarded_for': config.trustForwardedFor,
      'accounts.max_devices': config.maxDevicesPerAccount,
      'accounts.max_object_bytes': config.maxObjectBytesPerAccount,
      'nodes.min_capacity_bytes': nodes.minCapacityBytes,
      'nodes.max_per_account': nodes.maxPerAccount,
      'nodes.heartbeat_seconds': seconds(nodes.heartbeatInterval),
      'nodes.check_private_addresses': nodes.checkPrivateAddresses,
      'nodes.reachability_timeout_ms': nodes.reachabilityTimeout.inMilliseconds,
      'pairing.ttl_seconds': pairing.ttl.inSeconds,
      'pairing.max_attempts': pairing.maxAttempts,
      'channels.max_connections': channels.maxConnections,
      'channels.ping_seconds': seconds(channels.pingInterval),
      'placement.min_availability': placement.minAvailability,
      'placement.probation_hours': hours(placement.probation),
      'placement.max_probation_share': placement.maxProbationShare,
      'placement.probation_max_bytes': placement.probationMaxBytes,
      'placement.min_reputation': placement.minReputation,
      'placement.ticket_minutes': placement.ticketLifetime.inMinutes,
      'placement.distinct_subnets': placement.distinctSubnets,
      'placement.candidates_cache_ms': placement.candidatesCache.inMilliseconds,
      'segments.allocated_enabled': allocated.enabled,
      'segments.allocated_ttl_hours': hours(allocated.ttl),
      'segments.allocated_tick_minutes': minutes(allocated.tick),
      'segments.allocated_batch': allocated.batch,
      'rendezvous.per_minute': rendezvous.perMinute,
      'relay.pass_minutes': relay.passLifetime.inMinutes,
      'relay.pass_bytes': relay.passBytes,
      'relay.account_bytes_per_day': relay.accountBytesPerDay,
      'relay.report_seconds': relay.reportInterval.inSeconds,
      'relay.per_minute': relay.perMinute,
      'economy.data_credits_per_tb_month': economy.dataCreditsPerTbMonth,
      'economy.store_credits_per_tb_month': economy.storeCreditsPerTbMonth,
      'economy.barter_ratio': economy.barterRatio,
      'economy.starter_credits': economy.starterCredits,
      'economy.history_limit': economy.historyLimit,
      'stats.enabled': stats.enabled,
      'stats.origins': stats.allowedOrigins.join(','),
      'stats.per_minute': stats.perMinute,
      'stats.max_age_seconds': stats.maxAge.inSeconds,
      'stats.min_city_hosts': stats.minCityHosts,
    };
  }

  bool _bool(String key) => values[key]! as bool;
  int _int(String key) => values[key]! as int;
  double _double(String key) => (values[key]! as num).toDouble();
  String _string(String key) => values[key]! as String;

  Duration _hours(String key) => Duration(
    microseconds: (_double(key) * Duration.microsecondsPerHour).round(),
  );
  Duration _minutes(String key) => Duration(
    microseconds: (_double(key) * Duration.microsecondsPerMinute).round(),
  );
  Duration _seconds(String key) => Duration(
    microseconds: (_double(key) * Duration.microsecondsPerSecond).round(),
  );
  Duration _days(String key) => Duration(days: _int(key));

  RepairPolicy get repair => RepairPolicy(
    enabled: _bool('repair.enabled'),
    offline: _hours('repair.offline_hours'),
    lazyMargin: _int('repair.lazy_margin'),
    lazyDelay: _hours('repair.lazy_hours'),
    damagedDelay: _hours('repair.damaged_hours'),
    maxJobs: _int('repair.max_jobs'),
    maxBytesPerHour: _int('repair.max_bytes_per_hour'),
    retryDelay: _minutes('repair.retry_minutes'),
    jobTimeout: _minutes('repair.job_minutes'),
    executorMinReputation: _double('repair.executor_min_reputation'),
    verifyTimeout: _hours('repair.verify_hours'),
    suspend: _hours('repair.suspend_hours'),
    maxRelocations: _int('repair.max_relocations'),
    relocationsPerNode: _int('repair.relocations_per_node'),
  );

  AuditPolicy get audits => AuditPolicy(
    enabled: _bool('audits.enabled'),
    interval: _minutes('audits.interval_minutes'),
    newNodeInterval: _minutes('audits.new_node_interval_minutes'),
    newNodeAge: _days('audits.new_node_days'),
    suspectInterval: _minutes('audits.suspect_interval_minutes'),
    recheckDelay: _minutes('audits.recheck_minutes'),
    window: _int('audits.window'),
    excludeFailures: _int('audits.exclude_failures'),
    maxPerSecond: _int('audits.max_per_second'),
    maxConcurrent: _int('audits.max_concurrent'),
    retention: _days('audits.retention_days'),
  );

  RateLimits get limits => RateLimits(
    ipPerSecond: _double('limits.ip_per_second'),
    ipBurst: _int('limits.ip_burst'),
    keyPerSecond: _double('limits.key_per_second'),
    keyBurst: _int('limits.key_burst'),
    loginPerMinute: _double('limits.login_per_minute'),
    loginBurst: _int('limits.login_burst'),
  );

  NodePolicy get nodes {
    final b = base?.nodes ?? const NodePolicy();
    return NodePolicy(
      minCapacityBytes: _int('nodes.min_capacity_bytes'),
      maxPerAccount: _int('nodes.max_per_account'),
      heartbeatInterval: _seconds('nodes.heartbeat_seconds'),
      checkPrivateAddresses: _bool('nodes.check_private_addresses'),
      reachabilityTimeout: Duration(
        milliseconds: _int('nodes.reachability_timeout_ms'),
      ),
      maxReachabilityChecks: b.maxReachabilityChecks,
    );
  }

  PairingPolicy get pairing {
    final b = base?.pairing ?? const PairingPolicy();
    return PairingPolicy(
      ttl: Duration(seconds: _int('pairing.ttl_seconds')),
      maxAttempts: _int('pairing.max_attempts'),
      codeLength: b.codeLength,
    );
  }

  ChannelPolicy get channels {
    final b = base?.channels ?? const ChannelPolicy();
    return ChannelPolicy(
      maxConnections: _int('channels.max_connections'),
      pingInterval: _seconds('channels.ping_seconds'),
      commandTimeout: b.commandTimeout,
    );
  }

  PlacementPolicy get placement => PlacementPolicy(
    minAvailability: _double('placement.min_availability'),
    probation: _hours('placement.probation_hours'),
    maxProbationShare: _double('placement.max_probation_share'),
    probationMaxBytes: _int('placement.probation_max_bytes'),
    minReputation: _double('placement.min_reputation'),
    ticketLifetime: Duration(minutes: _int('placement.ticket_minutes')),
    distinctSubnets: _bool('placement.distinct_subnets'),
    candidatesCache: Duration(
      milliseconds: _int('placement.candidates_cache_ms'),
    ),
  );

  AllocatedSegmentPolicy get allocated => AllocatedSegmentPolicy(
    enabled: _bool('segments.allocated_enabled'),
    ttl: _hours('segments.allocated_ttl_hours'),
    tick: _minutes('segments.allocated_tick_minutes'),
    batch: _int('segments.allocated_batch'),
  );

  RendezvousPolicy get rendezvous {
    final b = base?.rendezvous ?? const RendezvousPolicy();
    return RendezvousPolicy(
      publicHost: b.publicHost,
      host: b.host,
      port: b.port,
      perMinute: _int('rendezvous.per_minute'),
      burst: b.burst,
      ipPerSecond: b.ipPerSecond,
      ipBurst: b.ipBurst,
      tokenLifetime: b.tokenLifetime,
    );
  }

  RelayPolicy get relay {
    final b = base?.relay ?? const RelayPolicy();
    return RelayPolicy(
      servers: b.servers,
      passKeyFile: b.passKeyFile,
      passLifetime: Duration(minutes: _int('relay.pass_minutes')),
      passBytes: _int('relay.pass_bytes'),
      accountBytesPerDay: _int('relay.account_bytes_per_day'),
      reportInterval: Duration(seconds: _int('relay.report_seconds')),
      perMinute: _int('relay.per_minute'),
      burst: b.burst,
    );
  }

  EconomyPolicy get economy {
    final b = base?.economy ?? const EconomyPolicy();
    return EconomyPolicy(
      dataCreditsPerTbMonth: _int('economy.data_credits_per_tb_month'),
      storeCreditsPerTbMonth: _int('economy.store_credits_per_tb_month'),
      barterRatio: _double('economy.barter_ratio'),
      starterCredits: _int('economy.starter_credits'),
      historyLimit: _int('economy.history_limit'),
      graceDays: b.graceDays,
      repairWindowDays: b.repairWindowDays,
    );
  }

  StatsPolicy get stats => StatsPolicy(
    enabled: _bool('stats.enabled'),
    allowedOrigins: [
      for (final origin in _string('stats.origins').split(','))
        if (origin.trim().isNotEmpty) origin.trim(),
    ],
    perMinute: _int('stats.per_minute'),
    maxAge: Duration(seconds: _int('stats.max_age_seconds')),
    minCityHosts: _int('stats.min_city_hosts'),
  );

  /// Максимум устройств и объектов — отдельные поля сервисов, не политики.
  bool get trustForwardedFor => _bool('listen.trust_forwarded_for');
  int get maxDevices => _int('accounts.max_devices');
  int get maxObjectBytes => _int('accounts.max_object_bytes');
}
