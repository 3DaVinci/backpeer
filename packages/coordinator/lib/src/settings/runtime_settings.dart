import 'package:coordinator/src/audits/audit_service.dart';
import 'package:coordinator/src/config.dart';
import 'package:coordinator/src/repair/repair_service.dart';

/// Тип значения изменяемой без перезапуска настройки.
enum RuntimeSettingType { boolean, integer, decimal }

/// Описание одной настройки, которую координатор перечитывает из базы
/// (задача 8.10.1).
///
/// Ключ совпадает с ключом YAML, но значение хранится в базе отдельно от
/// файла и окружения: сервер обновляет `base_value` при запуске, а
/// `coordinator admin config set` пишет `override_value`. Так администратор
/// видит фактическое значение и может изменить его без перезапуска.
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
  const new(this.values);

  /// Собирает настройки из базы и конфигурации. Неизвестные ключи и
  /// недопустимые значения — ошибка: координатор не должен молча жить с
  /// половиной применённых настроек.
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
    return RuntimeSettings(values);
  }

  final Map<String, Object?> values;

  static const definitions = <RuntimeSettingDefinition>[
    RuntimeSettingDefinition(
      key: 'repair.enabled',
      group: 'repair',
      type: RuntimeSettingType.boolean,
      unit: 'bool',
    ),
    RuntimeSettingDefinition(
      key: 'repair.offline_hours',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0.0002777777777777778,
      max: 8760,
      unit: 'hours',
    ),
    RuntimeSettingDefinition(
      key: 'repair.lazy_margin',
      group: 'repair',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 254,
      unit: 'count',
    ),
    RuntimeSettingDefinition(
      key: 'repair.lazy_hours',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 720,
      unit: 'hours',
    ),
    RuntimeSettingDefinition(
      key: 'repair.damaged_hours',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 8760,
      unit: 'hours',
    ),
    RuntimeSettingDefinition(
      key: 'repair.max_jobs',
      group: 'repair',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 100000,
      unit: 'count',
    ),
    RuntimeSettingDefinition(
      key: 'repair.max_bytes_per_hour',
      group: 'repair',
      type: RuntimeSettingType.integer,
      min: 1048576,
      max: 1152921504606846976,
      unit: 'bytes',
    ),
    RuntimeSettingDefinition(
      key: 'repair.retry_minutes',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 1440,
      unit: 'minutes',
    ),
    RuntimeSettingDefinition(
      key: 'repair.job_minutes',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 60,
      unit: 'minutes',
    ),
    RuntimeSettingDefinition(
      key: 'repair.executor_min_reputation',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 1,
      unit: 'reputation',
    ),
    RuntimeSettingDefinition(
      key: 'repair.verify_hours',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0.016666666666666666,
      max: 168,
      unit: 'hours',
    ),
    RuntimeSettingDefinition(
      key: 'repair.suspend_hours',
      group: 'repair',
      type: RuntimeSettingType.decimal,
      min: 0,
      max: 8760,
      unit: 'hours',
    ),
    RuntimeSettingDefinition(
      key: 'repair.max_relocations',
      group: 'repair',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 100000,
      unit: 'count',
    ),
    RuntimeSettingDefinition(
      key: 'repair.relocations_per_node',
      group: 'repair',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 64,
      unit: 'count',
    ),
    RuntimeSettingDefinition(
      key: 'audits.enabled',
      group: 'audits',
      type: RuntimeSettingType.boolean,
      unit: 'bool',
    ),
    RuntimeSettingDefinition(
      key: 'audits.interval_minutes',
      group: 'audits',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 43200,
      unit: 'minutes',
    ),
    RuntimeSettingDefinition(
      key: 'audits.new_node_interval_minutes',
      group: 'audits',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 43200,
      unit: 'minutes',
    ),
    RuntimeSettingDefinition(
      key: 'audits.new_node_days',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 0,
      max: 365,
      unit: 'days',
    ),
    RuntimeSettingDefinition(
      key: 'audits.suspect_interval_minutes',
      group: 'audits',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 1440,
      unit: 'minutes',
    ),
    RuntimeSettingDefinition(
      key: 'audits.recheck_minutes',
      group: 'audits',
      type: RuntimeSettingType.decimal,
      min: 1,
      max: 1440,
      unit: 'minutes',
    ),
    RuntimeSettingDefinition(
      key: 'audits.window',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 1000,
      unit: 'count',
    ),
    RuntimeSettingDefinition(
      key: 'audits.exclude_failures',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 1000,
      unit: 'count',
    ),
    RuntimeSettingDefinition(
      key: 'audits.max_per_second',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000,
      unit: 'count',
    ),
    RuntimeSettingDefinition(
      key: 'audits.max_concurrent',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000,
      unit: 'count',
    ),
    RuntimeSettingDefinition(
      key: 'audits.retention_days',
      group: 'audits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 3650,
      unit: 'days',
    ),
    RuntimeSettingDefinition(
      key: 'limits.ip_per_second',
      group: 'limits',
      type: RuntimeSettingType.decimal,
      min: 0.001,
      max: 1000000,
      unit: 'perSecond',
    ),
    RuntimeSettingDefinition(
      key: 'limits.ip_burst',
      group: 'limits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000000,
      unit: 'count',
    ),
    RuntimeSettingDefinition(
      key: 'limits.key_per_second',
      group: 'limits',
      type: RuntimeSettingType.decimal,
      min: 0.001,
      max: 1000000,
      unit: 'perSecond',
    ),
    RuntimeSettingDefinition(
      key: 'limits.key_burst',
      group: 'limits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000000,
      unit: 'count',
    ),
    RuntimeSettingDefinition(
      key: 'limits.login_per_minute',
      group: 'limits',
      type: RuntimeSettingType.decimal,
      min: 0.001,
      max: 60000000,
      unit: 'perMinute',
    ),
    RuntimeSettingDefinition(
      key: 'limits.login_burst',
      group: 'limits',
      type: RuntimeSettingType.integer,
      min: 1,
      max: 10000000,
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
    double hours(Duration d) => d.inMicroseconds / Duration.microsecondsPerHour;
    double minutes(Duration d) =>
        d.inMicroseconds / Duration.microsecondsPerMinute;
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
    };
  }

  bool _bool(String key) => values[key]! as bool;
  int _int(String key) => values[key]! as int;
  double _double(String key) => (values[key]! as num).toDouble();

  Duration _hours(String key) => Duration(
    microseconds: (_double(key) * Duration.microsecondsPerHour).round(),
  );
  Duration _minutes(String key) => Duration(
    microseconds: (_double(key) * Duration.microsecondsPerMinute).round(),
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
}
