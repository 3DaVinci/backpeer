import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';

/// Часы, в которые можно начинать бэкап и проверку по расписанию:
/// с [from] до [to] по местному времени (`to` не входит). `from > to` —
/// через полночь: 22–7 — с 22:00 до 7:00.
final class BackupHours {
  const new(this.from, this.to);

  factory fromJson(Object? json) {
    if (json case {'from': final int from, 'to': final int to}
        when from >= 0 && from <= 23 && to >= 0 && to <= 23 && from != to) {
      return BackupHours(from, to);
    }
    throw const ConfigException(
      key: 'hours',
      reason: 'нужно {"from": час, "to": час}, часы 0–23, не равны',
    );
  }

  final int from;
  final int to;

  /// Входит ли [hour] (0–23) в разрешённые часы.
  bool contains(int hour) =>
      from < to ? hour >= from && hour < to : hour >= from || hour < to;

  Map<String, Object?> toJson() => {'from': from, 'to': to};
}

/// Одна задача бэкапа (задача 5.3.6): свои папки и своё расписание.
/// Задач может быть сколько угодно; выключенная задача не запускается, но
/// её папки и историю можно посмотреть.
final class BackupTask {
  const new({
    required this.id,
    this.name = '',
    this.paths = const [],
    this.intervalMinutes = 60,
    this.hours,
    this.enabled = true,
  });

  /// Чтение с проверкой; ошибки — [ConfigException].
  factory fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const ConfigException(
        key: 'tasks',
        reason: 'каждая задача — объект',
      );
    }
    final id = json['id'];
    if (id is! String ||
        id.isEmpty ||
        id.length > 64 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id)) {
      throw const ConfigException(
        key: 'tasks',
        reason: 'id — от 1 до 64 символов: буквы, цифры, «-» и «_»',
      );
    }
    final name = json['name'] ?? '';
    if (name is! String || name.length > 100 || name.contains('\n')) {
      throw ConfigException(
        key: 'tasks.$id',
        reason: 'name — строка до 100 символов без переводов строк',
      );
    }
    final rawPaths = json['paths'] ?? const <Object?>[];
    if (rawPaths is! List<Object?> || rawPaths.any((p) => p is! String)) {
      throw ConfigException(key: 'tasks.$id.paths', reason: 'список строк');
    }
    final paths = rawPaths.cast<String>();
    for (final path in paths) {
      if (path.trim().isEmpty) {
        throw ConfigException(key: 'tasks.$id.paths', reason: 'пустой путь');
      }
      if (!Directory(path).isAbsolute) {
        throw ConfigException(
          key: 'tasks.$id.paths',
          reason: 'путь не абсолютный: $path',
        );
      }
    }
    final int? interval;
    if (!json.containsKey('intervalMinutes')) {
      interval = 60;
    } else {
      final raw = json['intervalMinutes'];
      if (raw == null) {
        interval = null;
      } else if (raw is int && raw >= 1) {
        interval = raw;
      } else {
        throw ConfigException(
          key: 'tasks.$id.intervalMinutes',
          reason: 'целое число минут ≥ 1 или null',
        );
      }
    }
    final hours = json['hours'] == null
        ? null
        : BackupHours.fromJson(json['hours']);
    final enabled = json['enabled'] ?? true;
    if (enabled is! bool) {
      throw ConfigException(key: 'tasks.$id.enabled', reason: 'true/false');
    }
    return BackupTask(
      id: id,
      name: name,
      paths: paths,
      intervalMinutes: interval,
      hours: hours,
      enabled: enabled,
    );
  }

  /// Постоянный идентификатор в настройках и истории.
  final String id;

  /// Название для интерфейса; пусто — приложение покажет «Задача N».
  final String name;

  /// Папки задачи (абсолютные пути).
  final List<String> paths;

  /// Как часто бэкапить задачу; `null` — только вручную.
  final int? intervalMinutes;

  /// В какие часы начинать бэкап этой задачи; `null` — в любые.
  final BackupHours? hours;

  /// Выключенная задача не запускается по расписанию.
  final bool enabled;

  static const _unset = Object();

  BackupTask copyWith({
    String? name,
    List<String>? paths,
    bool? enabled,
    Object? intervalMinutes = _unset,
    Object? hours = _unset,
  }) => BackupTask(
    id: id,
    name: name ?? this.name,
    paths: paths ?? this.paths,
    intervalMinutes: identical(intervalMinutes, _unset)
        ? this.intervalMinutes
        : intervalMinutes as int?,
    hours: identical(hours, _unset) ? this.hours : hours as BackupHours?,
    enabled: enabled ?? this.enabled,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'paths': paths,
    'intervalMinutes': intervalMinutes,
    'hours': hours?.toJson(),
    'enabled': enabled,
  };
}

/// Что и когда бэкапить (`agent/settings.json`; `docs/ops/agent.md`,
/// раздел «Настройки»). Меняется методом `settings` локального API;
/// исключения из `config.json` действуют вместе с [excludes] и наборами
/// [excludePresets]. Политика хранения снимков — в `config.json`, общая с
/// CLI (`AppConfig.retention`).
///
/// Папки и расписание задаются задачами ([tasks], задача 5.3.6). Для
/// совместимости со старым `settings.json` без `tasks` одна задача
/// собирается из полей `paths`, `intervalMinutes` и `hours`.
final class AgentSettings {
  new({
    List<BackupTask>? tasks,
    this.excludes = const [],
    this.excludePresets = ExcludePreset.defaults,
    this.retryMinutes = 10,
    BackupHours? hours,
    BackupHours? verifyHours,
    this.onlyOnAcPower = false,
    this.verifyIntervalHours = 24,
    // Старые вызовы и файлы без `tasks`: одна задача из этих полей.
    List<String> paths = const [],
    int? intervalMinutes = 60,
  }) : verifyHours = verifyHours ?? hours,
       tasks =
           tasks ??
           (paths.isEmpty
               ? const <BackupTask>[]
               : [
                   BackupTask(
                     id: 'default',
                     paths: paths,
                     intervalMinutes: intervalMinutes,
                     hours: hours,
                   ),
                 ]);

  /// Чтение с проверкой; ошибки — [ConfigException].
  factory fromJson(Map<String, Object?> json) {
    List<String> strings(String key) {
      final value = json[key];
      if (value == null) return const [];
      if (value is List<Object?> && value.every((e) => e is String)) {
        return value.cast<String>().toList();
      }
      throw ConfigException(key: key, reason: 'нужен список строк');
    }

    int? positive(String key, int? fallback, String unit) {
      if (!json.containsKey(key)) return fallback;
      final value = json[key];
      if (value == null) return null;
      if (value is int && value >= 1) return value;
      throw ConfigException(key: key, reason: 'целое число $unit ≥ 1');
    }

    final presets = json.containsKey('excludePresets')
        ? [
            for (final name in strings('excludePresets'))
              ExcludePreset.byName(name) ??
                  (throw ConfigException(
                    key: 'excludePresets',
                    reason:
                        'нет набора $name; есть '
                        '${ExcludePreset.values.map((p) => p.name).join(', ')}',
                  )),
          ]
        : ExcludePreset.defaults;
    final power = json['onlyOnAcPower'] ?? false;
    if (power is! bool) {
      throw const ConfigException(key: 'onlyOnAcPower', reason: 'true/false');
    }
    final legacyHours = json['hours'] == null
        ? null
        : BackupHours.fromJson(json['hours']);
    final verifyHours = json['verifyHours'] == null
        ? legacyHours
        : BackupHours.fromJson(json['verifyHours']);
    final List<BackupTask> tasks;
    if (json.containsKey('tasks')) {
      final raw = json['tasks'];
      if (raw is! List<Object?>) {
        throw const ConfigException(key: 'tasks', reason: 'нужен список');
      }
      final ids = <String>{};
      tasks = [];
      for (final item in raw) {
        final task = BackupTask.fromJson(item);
        if (!ids.add(task.id)) {
          throw ConfigException(
            key: 'tasks',
            reason: 'повторяется id ${task.id}',
          );
        }
        tasks.add(task);
      }
    } else {
      final paths = strings('paths');
      tasks = paths.isEmpty
          ? const []
          : [
              BackupTask(
                id: 'default',
                paths: paths,
                intervalMinutes: positive('intervalMinutes', 60, 'минут'),
                hours: legacyHours,
              ),
            ];
    }
    return AgentSettings(
      tasks: tasks,
      excludes: strings('excludes'),
      excludePresets: presets,
      retryMinutes: positive('retryMinutes', 10, 'минут') ?? 10,
      verifyHours: verifyHours,
      onlyOnAcPower: power,
      verifyIntervalHours: positive('verifyIntervalHours', 24, 'часов'),
    );
  }

  /// Из файла; файла нет — настройки по умолчанию (бэкапить нечего).
  factory load(File file) {
    final String text;
    try {
      text = file.readAsStringSync();
    } on PathNotFoundException {
      return AgentSettings();
    }
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException catch (e) {
      throw ConfigException(key: file.path, reason: e.message);
    }
    if (json is! Map<String, Object?>) {
      throw ConfigException(key: file.path, reason: 'нужен объект');
    }
    return AgentSettings.fromJson(json);
  }

  /// Задачи бэкапа: свои папки и своё расписание.
  final List<BackupTask> tasks;

  /// Правила исключения (как `.gitignore`), общие для всех задач.
  final List<String> excludes;

  /// Готовые наборы исключений: временные файлы, кеши и т. п.
  final List<ExcludePreset> excludePresets;

  /// Через сколько повторить неудачный бэкап (не позже интервала задачи).
  final int retryMinutes;

  /// В какие часы начинать проверку по расписанию; у задач свои
  /// [BackupTask.hours].
  final BackupHours? verifyHours;

  /// Старое имя общих часов: в файле без `tasks` они были и часами
  /// проверки, и часами единственной задачи.
  BackupHours? get hours => verifyHours;

  /// Старое имя: папки всех включённых задач.
  List<String> get paths => activePaths;

  /// Старое имя: интервал первой задачи; 60, если задач нет.
  int? get intervalMinutes => tasks.isEmpty ? 60 : tasks.first.intervalMinutes;

  /// Бэкап и проверка по расписанию — только при питании от сети; при
  /// переходе на батарею бэкап по расписанию останавливается с
  /// продолжением.
  final bool onlyOnAcPower;

  /// Как часто проверять бэкап (быстрая проверка: есть ли фрагменты на
  /// узлах) после бэкапа по расписанию; `null` — только вручную.
  final int? verifyIntervalHours;

  /// Включённые задачи с папками — их папки входят в ручной бэкап «все».
  List<BackupTask> get activeTasks => [
    for (final t in tasks)
      if (t.enabled && t.paths.isNotEmpty) t,
  ];

  /// Папки всех включённых задач без повторов.
  List<String> get activePaths {
    final out = <String>[];
    for (final task in activeTasks) {
      for (final path in task.paths) {
        if (!out.contains(path)) out.add(path);
      }
    }
    return out;
  }

  /// Папки всех задач, включая выключенные (для проверки `paths`).
  Set<String> get knownPaths => {for (final t in tasks) ...t.paths};

  /// Есть ли задача, которая запускается по расписанию.
  bool get hasScheduledBackup => tasks.any(
    (t) => t.enabled && t.paths.isNotEmpty && t.intervalMinutes != null,
  );

  /// Правила исключения наборов и свои; правила из `config.json`
  /// добавляются к ним при бэкапе.
  List<String> get excludeRulesList => [
    for (final p in excludePresets) ...p.rules,
    ...excludes,
  ];

  /// Новые настройки: поля [patch] заменяют свои (`intervalMinutes: null`
  /// — только вручную). Старые ключи `paths`, `intervalMinutes` и `hours`
  /// без `tasks` правят первую задачу — так работают старые клиенты.
  AgentSettings merge(Map<String, Object?> patch) {
    final json = {...toJson(), ...patch};
    if (!patch.containsKey('tasks')) {
      final legacy =
          patch.containsKey('paths') ||
          patch.containsKey('intervalMinutes') ||
          patch.containsKey('hours');
      if (legacy) {
        final base = tasks.isEmpty ? null : tasks.first;
        final task = BackupTask.fromJson({
          'id': base?.id ?? 'default',
          'name': base?.name ?? '',
          'paths': patch.containsKey('paths')
              ? patch['paths']
              : (base?.paths ?? const <String>[]),
          'intervalMinutes': patch.containsKey('intervalMinutes')
              ? patch['intervalMinutes']
              : (base?.intervalMinutes ?? 60),
          'hours': patch.containsKey('hours')
              ? patch['hours']
              : (base?.hours ?? verifyHours)?.toJson(),
          'enabled': base?.enabled ?? true,
        });
        final next = [...tasks];
        if (next.isEmpty) {
          next.add(task);
        } else {
          next[0] = task;
        }
        json
          ..['tasks'] = [for (final t in next) t.toJson()]
          ..remove('paths')
          ..remove('intervalMinutes');
        if (patch.containsKey('hours')) {
          // Старый клиент менял общие часы — они же часы проверки.
          json['verifyHours'] = patch['hours'];
          json.remove('hours');
        }
      }
    }
    return AgentSettings.fromJson(json);
  }

  Map<String, Object?> toJson() => {
    'tasks': [for (final t in tasks) t.toJson()],
    'excludes': excludes,
    'excludePresets': [for (final p in excludePresets) p.name],
    'retryMinutes': retryMinutes,
    'verifyHours': verifyHours?.toJson(),
    'onlyOnAcPower': onlyOnAcPower,
    'verifyIntervalHours': verifyIntervalHours,
  };

  void save(File file) => writePrivateFileAtomic(
    file,
    utf8.encode('${const JsonEncoder.withIndent('  ').convert(toJson())}\n'),
  );
}
