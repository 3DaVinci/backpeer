import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cli/cli.dart';
import 'package:core/core.dart';
import 'package:daemon_kit/daemon_kit.dart';
import 'package:logging/logging.dart';
import 'package:node/node.dart'
    show
        FragmentIndex,
        FragmentStorage,
        NodeConfigException,
        NodeDaemon,
        NodeIdentity,
        NodeIdentityException,
        SpeedRule,
        defaultNodeDataDir,
        diskAvailableBytes;

/// Как включена роль хранителя: `agent/keeper.json` (задача 5.5.1).
final class KeeperSettings {
  const new({
    required this.enabled,
    required this.storageDir,
    required this.quotaBytes,
    this.uploadBytesPerSecond = 0,
    this.downloadBytesPerSecond = 0,
    this.schedule = const [],
    this.enabledAt,
    this.lingerByAgent = false,
    this.leaving = false,
  });

  factory fromJson(Map<String, Object?> json) => KeeperSettings(
    enabled: json['enabled'] == true,
    storageDir: json['storageDir']! as String,
    quotaBytes: json['quotaBytes']! as int,
    uploadBytesPerSecond: json['uploadBytesPerSecond'] as int? ?? 0,
    downloadBytesPerSecond: json['downloadBytesPerSecond'] as int? ?? 0,
    schedule: [
      for (final r in json['schedule'] as List<Object?>? ?? const [])
        r! as String,
    ],
    enabledAt: switch (json['enabledAt']) {
      final String s => DateTime.parse(s),
      _ => null,
    },
    lingerByAgent: json['lingerByAgent'] == true,
    leaving: json['leaving'] == true,
  );

  /// Нет файла — роль не включалась; испорчен — тоже `null`, приложение
  /// предложит включить заново.
  static KeeperSettings? load(File file) {
    if (!file.existsSync()) return null;
    try {
      return KeeperSettings.fromJson(
        jsonDecode(file.readAsStringSync()) as Map<String, Object?>,
      );
    } on Object {
      return null;
    }
  }

  final bool enabled;

  /// Папка фрагментов (`storage.dir` узла), например на другом диске.
  final String storageDir;
  final int quotaBytes;

  /// 0 — без предела.
  final int uploadBytesPerSecond;
  final int downloadBytesPerSecond;

  /// Правила `limits.schedule` узла: `mon-fri 09:00-18:00 upload=1000000`.
  final List<String> schedule;
  final DateTime? enabledAt;

  /// Работу служб без входа (`loginctl enable-linger`, задача 5.6.4)
  /// включил агент: при выключении роли он же её и выключит.
  final bool lingerByAgent;

  /// Объявлен выход из роли (задача 4.4.1): координатор переносит фрагменты
  /// на другие узлы, после чего узел удаляет их и удаляется сам. Пока
  /// перенос идёт, роль нельзя менять или просто выключить — только
  /// отменить выход.
  final bool leaving;

  KeeperSettings copyWith({
    required bool enabled,
    bool? lingerByAgent,
    bool? leaving,
  }) => KeeperSettings(
    enabled: enabled,
    lingerByAgent: lingerByAgent ?? this.lingerByAgent,
    leaving: leaving ?? this.leaving,
    storageDir: storageDir,
    quotaBytes: quotaBytes,
    uploadBytesPerSecond: uploadBytesPerSecond,
    downloadBytesPerSecond: downloadBytesPerSecond,
    schedule: schedule,
    enabledAt: enabledAt,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'storageDir': storageDir,
    'quotaBytes': quotaBytes,
    'uploadBytesPerSecond': uploadBytesPerSecond,
    'downloadBytesPerSecond': downloadBytesPerSecond,
    'schedule': schedule,
    'enabledAt': enabledAt?.toUtc().toIso8601String(),
    'lingerByAgent': lingerByAgent,
    'leaving': leaving,
  };

  void save(File file) {
    file.parent.createSync(recursive: true);
    File('${file.path}.tmp-$pid')
      ..writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(toJson()),
        flush: true,
      )
      ..renameSync(file.path);
  }
}

/// Запуск демона `node` в фоне: службой ОС (`ServiceNodeLauncher`,
/// задачи 5.6.1, 5.6.4) или, если служб нет, отдельным процессом
/// ([ProcessNodeLauncher]).
abstract interface class NodeLauncher {
  /// Исполняемый файл `node`; `null` — не найден.
  String? get executable;

  /// Чем запускается: `process`, `systemd`, `launchd`, `task-scheduler`.
  String get kind;

  /// Запускает `node run --data [dataDir]` отдельно от агента; `false` —
  /// запускать нечем.
  Future<bool> start(String dataDir);

  /// Роль выключена: больше не запускать (служба удаляется). Сам демон
  /// останавливает [KeeperApi] через его локальный API.
  Future<void> disable();
}

/// Итог запуска демона: поднялся ли он и, если нет, почему.
///
/// [reason]:
/// - `node_not_found` — программы хранителя нет рядом с агентом
///   (`nodeExecutable` в `keeper.info` — `null`);
/// - `node_start_failed` — программа есть, но её локальный API не ответил:
///   демон не запустился (занят порт, ошибка настроек, нет прав) или его
///   остановила система. Почему — в [log], хвосте журнала демона.
final class NodeStart {
  const new({required this.started, this.reason, this.log});

  final bool started;
  final String? reason;

  /// Последние строки журнала демона (`<data>/logs/node.log`); `null` —
  /// журнала нет (демон не успел его открыть).
  final String? log;
}

/// [NodeLauncher] отдельным процессом: `FS_NODE_EXECUTABLE`, иначе `node`
/// рядом с агентом (один бандл), в соседнем бандле пакета приложения
/// (`daemons/node/bin/node`) или сборки (`build/bin/<ОС>-<арх>/node/
/// bundle/bin/node`).
///
/// По имени из `PATH` программу **не ищет**: глобально установленный Node.js
/// называется так же (`node`), и запускать его вместо демона нельзя — он
/// выходит с ошибкой разбора аргументов, а приложение показывало «служба не
/// запустилась». `selfExecutable` — для тестов: путь к агенту, рядом с
/// которым ищется бандл (по умолчанию — сам агент).
final class ProcessNodeLauncher implements NodeLauncher {
  new({Map<String, String>? environment})
    : executable = find(environment ?? Platform.environment);

  @override
  final String? executable;

  @override
  String get kind => 'process';

  static String? find(Map<String, String> env, {String? selfExecutable}) {
    if (env['FS_NODE_EXECUTABLE'] case final path? when path.isNotEmpty) {
      return File(path).existsSync() ? path : null;
    }
    final name = Platform.isWindows ? 'node.exe' : 'node';
    final self = File(selfExecutable ?? Platform.resolvedExecutable).parent;
    for (final candidate in [
      '${self.path}/$name',
      '${self.path}/../../node/bin/$name',
      '${self.path}/../../../node/bundle/bin/$name',
    ]) {
      if (File(candidate).existsSync()) {
        // Без `..`: путь попадёт в юнит службы.
        return File(candidate).resolveSymbolicLinksSync();
      }
    }
    return null;
  }

  @override
  Future<void> disable() async {}

  @override
  Future<bool> start(String dataDir) async {
    final exe = executable;
    if (exe == null) return false;
    await Process.start(exe, [
      'run',
      '--data',
      dataDir,
    ], mode: ProcessStartMode.detached);
    return true;
  }
}

/// Методы `keeper.*` локального API агента (задачи 5.5.1, 5.5.2): включить
/// роль хранителя из приложения — ключи узла, сертификат ключом учётной
/// записи, настройки `node.yaml`, запуск демона; выключить; выйти из роли с
/// переносом фрагментов (4.4.1). Ключи учётной записи есть только у агента,
/// поэтому сертификат выпускает он.
final class KeeperApi {
  new({
    required this.home,
    required this.file,
    required this.crypto,
    required this.withKeys,
    required this.launcher,
    required this.dataDir,
    this.linger,
    this.reportCrash,
    this.stopTimeout = const Duration(seconds: 45),
    this.startTimeout = const Duration(seconds: 15),
  });

  final AppHome home;

  /// `agent/keeper.json`.
  final File file;
  final CryptoProvider crypto;
  final Future<Map<String, Object?>> Function(
    Future<Map<String, Object?>> Function(AccountKeys) body,
  )
  withKeys;
  final NodeLauncher launcher;

  /// Папка данных узла: ключи, сертификат, `node.yaml`, сокет.
  final String dataDir;

  /// Хранитель без входа пользователя (Linux, задача 5.6.4); `null` —
  /// не нужно (нет служб systemd).
  final Linger? linger;

  /// Отчёт о сбое автоматического запуска хранителя (5.9.3). Пользователь
  /// запускает роль из приложения — там отчёт отправляет приложение; этот
  /// путь нужен, когда служба поднимается сама при входе.
  final void Function(
    String message, {
    required String source,
    String? details,
  })?
  reportCrash;
  final Duration stopTimeout;

  /// Сколько ждать локальный API демона после запуска: дольше — значит
  /// служба не поднялась (`reason: node_start_failed`). Для тестов меньше.
  final Duration startTimeout;

  static final _log = Logger('agent.keeper');

  /// Самая маленькая квота, которую предлагает приложение. Координатор
  /// может требовать больше (`nodes.min_capacity_bytes`, по умолчанию
  /// 10 ГБ) — тогда узел не зарегистрируется, и приложение покажет
  /// ошибку координатора из `status` узла.
  static const int minQuotaBytes = 1 << 30;

  bool _busy = false;

  /// Перенос при выходе из роли идёт в фоне: приложение можно закрыть, а
  /// агент следит за ходом и доводит выход до конца (4.4.1).
  Timer? _monitor;

  /// Последний ответ демона о ходе переноса (`keeper.info` → `leave`).
  Map<String, Object?>? _leaveProgress;
  bool _finalizing = false;
  bool _disposed = false;

  /// Когда в следующий раз пытаться поднять демон для продолжения переноса:
  /// он мог не запуститься (нет программы, занята папка) — не долбить его
  /// каждые пять секунд.
  DateTime? _nextStartAttempt;

  /// Папка данных узла по умолчанию — та же, где её ищет приложение.
  static String defaultDataDir([Map<String, String>? environment]) {
    final env = environment ?? Platform.environment;
    return env['FS_NODE_DATA_DIR'] ?? defaultNodeDataDir(env);
  }

  KeeperSettings? get settings => KeeperSettings.load(file);

  ControlEndpoint get _endpoint =>
      ControlEndpoint.forDataDir(dataDir, process: 'хранитель');

  Future<Map<String, Object?>> handle(
    String method,
    Map<String, Object?> params,
  ) async {
    if (_busy && method != 'keeper.info' && method != 'keeper.disk') {
      throw const ControlException('busy', 'роль хранителя уже меняется');
    }
    try {
      return switch (method) {
        'keeper.info' => await _info(),
        'keeper.disk' => _disk(params),
        'keeper.enable' => await _exclusive(() => _enable(params)),
        'keeper.disable' => await _exclusive(_disable),
        'keeper.leave' => await _exclusive(() => _leave(params)),
        _ => throw ControlException(
          'unknown_method',
          'неизвестный метод $method',
        ),
      };
    } on NodeIdentityException catch (e) {
      throw ControlException('failed', e.message);
    } on FileSystemException catch (e) {
      throw ControlException(
        'failed',
        '${e.message}${e.path == null ? '' : ' (${e.path})'}',
      );
    }
  }

  Future<Map<String, Object?>> _exclusive(
    Future<Map<String, Object?>> Function() body,
  ) async {
    _busy = true;
    try {
      return await body();
    } finally {
      _busy = false;
    }
  }

  /// Останавливает слежение за выходом из роли (остановка агента). Само
  /// состояние выхода остаётся в `keeper.json` и в индексе узла: после
  /// запуска агент продолжит следить с места остановки.
  void dispose() {
    _disposed = true;
    _stopMonitor();
  }

  Future<Map<String, Object?>> _info() async {
    // Выход закончился, пока агент не смотрел (приложение закрыли, агент
    // перезапустили): довести дело до конца — убрать службу, освободить
    // место, отметить роль выключенной.
    final before = settings;
    if (before != null &&
        before.enabled &&
        !before.leaving &&
        !_finalizing &&
        !await _running() &&
        await _leftAt()) {
      try {
        await _finalizeLeave();
      } on ControlException catch (e) {
        _log.warning(
          LogEvent('keeper_leave_finalize_failed', {'reason': e.message}),
        );
      }
    }
    final s = settings;
    return {
      'enabled': s?.enabled ?? false,
      'settings': s?.toJson(),
      'leaving': s?.leaving ?? false,
      'leave': _leaveProgress,
      'dataDir': dataDir,
      'defaultStorageDir': dataDir,
      'hasKeys': File('$dataDir/${NodeIdentity.keyFile}').existsSync(),
      'hasCertificate': File('$dataDir/${NodeIdentity.certificateFile}')
          .existsSync(),
      'nodeExecutable': launcher.executable,
      'launcher': launcher.kind,
      'linger': _lingerJson(),
      'minQuotaBytes': minQuotaBytes,
    };
  }

  /// `null` — не применимо (не Linux, не служба systemd).
  Map<String, Object?>? _lingerJson([String? problem]) {
    final l = linger;
    if (l == null) return null;
    return {
      'enabled': l.enabled,
      'problem': ?problem,
      if (!l.enabled) 'command': l.manualCommand,
    };
  }

  /// Свободное место для папки [params] `path` (папки может ещё не быть —
  /// считается по ближайшей существующей).
  Map<String, Object?> _disk(Map<String, Object?> params) {
    final path = params['path'] ?? dataDir;
    if (path is! String || !Directory(path).isAbsolute) {
      throw const ControlException('bad_request', 'path — абсолютный путь');
    }
    var existing = Directory(path).absolute;
    while (!existing.existsSync() && existing.parent.path != existing.path) {
      existing = existing.parent;
    }
    return {'path': path, 'availableBytes': diskAvailableBytes(existing.path)};
  }

  Future<Map<String, Object?>> _enable(Map<String, Object?> params) async {
    if (settings?.leaving == true) {
      throw const ControlException(
        'busy',
        'идёт выход из роли: дождитесь конца переноса или отмените выход',
      );
    }
    final config = _appConfig();
    final coordinator = config.coordinator;
    if (coordinator == null) {
      throw const ControlException(
        'no_coordinator',
        'учётная запись без координатора: хранителю некуда '
            'регистрироваться',
      );
    }
    final next = _parse(params);
    final keysParam = params['coordinatorKeys'];
    if (keysParam != null &&
        (keysParam is! List<Object?> ||
            keysParam.any(
              (k) => k is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(k),
            ))) {
      throw const ControlException(
        'bad_request',
        'coordinatorKeys — ключи по 64 hex-символа',
      );
    }
    final available =
        _disk({'path': next.storageDir})['availableBytes'] as int?;
    final used = await _usedBytes();
    if (available != null && next.quotaBytes > available + used) {
      throw ControlException(
        'no_space',
        'на диске свободно ${available + used} байт, меньше квоты',
      );
    }

    final dir = Directory(dataDir);
    // Прошлый узел вышел из сети (координатор его удалил), а папку убрать
    // не успели (агент остановили): новая роль начинается с новыми ключами
    // и сертификатом — вышедший узел повторно не запускается.
    if (!await _running() && await _leftAt()) {
      await _resetNodeData();
    }
    await NodeIdentity.ensureKeys(dir, crypto);
    final certified = await _certify(dir);

    _writeNodeConfig(
      next,
      coordinator: coordinator,
      ca: config.coordinatorCa,
      keys: (keysParam as List<Object?>?)?.cast<String>(),
    );
    final lingerProblem = await _enableLinger();
    next.copyWith(enabled: true, lingerByAgent: _lingerByAgent).save(file);
    _log.info(
      LogEvent('keeper_enabled', {
        'quotaBytes': next.quotaBytes,
        'storageDir': next.storageDir,
        'certificateIssued': certified,
      }),
    );
    final restarted = await _stopNode();
    final start = await _startNode();
    if (!start.started) _logStartFailure(start);
    final identity = await NodeIdentity.load(dir, crypto);
    try {
      return {
        'nodeId': bytesToHex(identity.nodeId),
        'certificateIssued': certified,
        'restarted': restarted,
        'started': start.started,
        if (!start.started) 'reason': start.reason,
        'nodeExecutable': launcher.executable,
        'nodeLog': ?start.log,
        'launcher': launcher.kind,
        'linger': _lingerJson(lingerProblem),
        'settings': next.toJson(),
      };
    } finally {
      identity.dispose();
    }
  }

  /// Переключить уже включённого хранителя на адрес координатора из
  /// `config.json` (задача 8.1): остановить демон, переписать
  /// `coordinator.url`/`ca` в `node.yaml`, запустить снова. Список ключей
  /// подписанта прежнего координатора стирается — новый узел получает из
  /// ответа на регистрацию. Фрагменты на диске остаются.
  Future<Map<String, Object?>> retarget() async {
    final s = settings;
    if (s == null || !s.enabled) {
      return const {'enabled': false, 'changed': false};
    }
    if (s.leaving) {
      throw const ControlException(
        'busy',
        'идёт выход из роли: дождитесь конца переноса или отмените выход',
      );
    }
    if (_busy) {
      throw const ControlException('busy', 'роль хранителя уже меняется');
    }
    _busy = true;
    try {
      final config = _appConfig();
      final coordinator = config.coordinator;
      if (coordinator == null) {
        throw const ControlException(
          'no_coordinator',
          'учётная запись без координатора',
        );
      }
      final stopped = await _stopNode();
      _writeNodeConfig(
        s,
        coordinator: coordinator,
        ca: config.coordinatorCa,
        keys: const [],
      );
      final start = await _startNode();
      if (!start.started) _logStartFailure(start);
      _log.info(
        LogEvent('keeper_retargeted', {
          'restarted': stopped,
          'started': start.started,
        }),
      );
      return {
        'enabled': true,
        'changed': true,
        'restarted': stopped,
        'started': start.started,
        if (!start.started) 'reason': start.reason,
        'nodeLog': ?start.log,
      };
    } finally {
      _busy = false;
    }
  }

  /// Выключить роль: демон останавливается, фрагменты и ключи узла
  /// остаются. Выход с переносом фрагментов на другие узлы — `keeper.leave`
  /// (4.4.1): пока перенос идёт, роль не выключается, иначе узел продолжил
  /// бы выход при следующем включении.
  Future<Map<String, Object?>> _disable() async {
    final s = settings;
    if (s?.leaving == true) {
      throw const ControlException(
        'busy',
        'идёт выход из роли: дождитесь конца переноса или отмените выход',
      );
    }
    final stopped = await _stopNode();
    await launcher.disable();
    if (s != null && s.lingerByAgent && linger != null) {
      final problem = await linger!.disable();
      _log.info(LogEvent('linger_disabled', {'problem': ?problem}));
    }
    s?.copyWith(enabled: false, lingerByAgent: false).save(file);
    _log.info(LogEvent('keeper_disabled', {'stopped': stopped}));
    return {'enabled': false, 'stopped': stopped};
  }

  /// Выйти из роли (задача 4.4.1): координатор перестаёт размещать на узле
  /// фрагменты и переносит их на другие, после чего узел удаляет их и
  /// останавливается. Перенос идёт в фоне и переживает закрытие приложения:
  /// ход — [leaveProgress], конец — [_finalizeLeave]. `cancel: true`
  /// отменяет выход; уже перенесённое остаётся на новых узлах.
  Future<Map<String, Object?>> _leave(Map<String, Object?> params) async {
    final s = settings;
    if (s == null || !s.enabled) {
      throw const ControlException('not_enabled', 'роль хранителя не включена');
    }
    final cancel = params['cancel'] == true;
    if (cancel) {
      // Слежение не должно объявить выход заново, пока мы его отменяем.
      _stopMonitor();
      final Map<String, Object?> progress;
      try {
        progress = await _exitNode(cancel: true);
      } on ControlException catch (e) {
        if (_nodeGone(e)) {
          await _stopNode();
          await _finalizeLeave();
          return const {'enabled': false, 'leaving': false, 'done': true};
        }
        if (settings?.leaving == true) _startMonitor();
        rethrow;
      }
      s.copyWith(enabled: true, leaving: false).save(file);
      _leaveProgress = progress;
      _log.info(const LogEvent('keeper_leave_cancelled'));
      return {'enabled': true, 'leaving': false, ...progress};
    }
    if (!await _running() && await _leftAt()) {
      // Выход уже закончился, пока агент не смотрел.
      await _finalizeLeave();
      return const {'enabled': false, 'leaving': false, 'done': true};
    }
    // Отметку выхода сохраняем до запроса к координатору: если агент
    // перезапустят посреди переноса, он продолжит следить, а не станет
    // запускать узел как обычную роль.
    if (settings?.leaving != true) {
      s.copyWith(enabled: true, leaving: true).save(file);
    }
    _startMonitor();
    // Демон поднимает этот вызов; слежение не должно запускать второй.
    _nextStartAttempt = DateTime.now().add(const Duration(seconds: 30));
    if (!await _running()) {
      final start = await _startNode();
      if (!start.started) {
        _logStartFailure(start);
        s.copyWith(enabled: true, leaving: false).save(file);
        _stopMonitor();
        throw ControlException('node_start_failed', switch (start.reason) {
          'node_not_found' =>
            'программа хранителя не найдена рядом с приложением',
          _ => 'хранитель не запустился',
        });
      }
    }
    final Map<String, Object?> progress;
    try {
      progress = await _exitNode(cancel: false);
    } on ControlException catch (e) {
      // Координатор не знает этот узел (уже удалён): выходить некуда —
      // останавливаем демон и убираем за собой.
      if (_nodeGone(e)) {
        await _stopNode();
        await _finalizeLeave();
        return const {'enabled': false, 'leaving': false, 'done': true};
      }
      rethrow;
    }
    _leaveProgress = progress;
    if (progress['done'] == true) {
      await _finalizeLeave();
      return {'enabled': false, 'leaving': false, ...progress};
    }
    _log.info(
      LogEvent('keeper_leaving', {
        'remaining_fragments': progress['remainingFragments'],
        'remaining_bytes': progress['remainingBytes'],
      }),
    );
    return {'enabled': true, 'leaving': true, ...progress};
  }

  /// Ход выхода для `keeper.info`; `null` — выход не начинался.
  Map<String, Object?>? get leaveProgress => _leaveProgress;

  /// Координатор не знает узел (`NOT_FOUND`): он уже удалён, выходить
  /// некуда — роль можно только убрать.
  static bool _nodeGone(ControlException e) =>
      e.code == 'coordinator' && e.message.contains('ERROR_CODE_NOT_FOUND');

  /// `exit` локального API демона: объявить выход или отменить его.
  Future<Map<String, Object?>> _exitNode({required bool cancel}) async {
    final ControlClient client;
    try {
      client = await ControlClient.connect(_endpoint);
    } on ControlException {
      throw const ControlException('unavailable', 'хранитель не отвечает');
    }
    try {
      return await client.call('exit', {'cancel': cancel});
    } finally {
      await client.close();
    }
  }

  void _startMonitor() {
    if (_monitor != null || _disposed) return;
    _monitor = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_monitorTick()),
    );
  }

  void _stopMonitor() {
    _monitor?.cancel();
    _monitor = null;
  }

  /// Следит за переносом: демон сам продолжает выход после перезапуска,
  /// агент только узнаёт ход и доводит выход до конца.
  Future<void> _monitorTick() async {
    if (_disposed || _busy || settings?.leaving != true) {
      if (!_busy) _stopMonitor();
      return;
    }
    try {
      if (!await _running()) {
        if (await _leftAt()) {
          await _finalizeLeave();
          return;
        }
        final now = DateTime.now();
        if (_nextStartAttempt case final at? when now.isBefore(at)) return;
        _nextStartAttempt = now.add(const Duration(seconds: 30));
        final start = await _startNode();
        if (!start.started) {
          _logStartFailure(start);
          return;
        }
      }
      final progress = await _exitNode(cancel: false);
      _leaveProgress = progress;
      if (progress['done'] == true) await _finalizeLeave();
    } on ControlException catch (e) {
      _log.warning(
        LogEvent('keeper_leave_check_failed', {'reason': e.message}),
      );
    } on Object catch (e, st) {
      _log.warning(LogEvent('keeper_leave_failed', {'reason': '$e'}), null, st);
    }
  }

  /// Перенос закончен: демон удалил фрагменты и остановился. Убрать службу,
  /// выключить linger, отметить роль выключенной и удалить папку данных
  /// узла — вышедший узел повторно не запускается, для новой роли нужны
  /// новые ключи и сертификат.
  Future<void> _finalizeLeave() async {
    if (_finalizing) return;
    _finalizing = true;
    try {
      _stopMonitor();
      final s = settings;
      await _waitStopped();
      await launcher.disable();
      if (s != null && s.lingerByAgent && linger != null) {
        final problem = await linger!.disable();
        _log.info(LogEvent('linger_disabled', {'problem': ?problem}));
      }
      s
          ?.copyWith(enabled: false, leaving: false, lingerByAgent: false)
          .save(file);
      await _resetNodeData();
      _leaveProgress = const {
        'remainingFragments': 0,
        'remainingBytes': 0,
        'done': true,
      };
      _log.info(const LogEvent('keeper_left'));
    } finally {
      _finalizing = false;
    }
  }

  /// Ждёт, пока демон освободит папку данных: после `done` он сам удаляет
  /// фрагменты и останавливается. Папку под работающим демоном не трогаем.
  Future<void> _waitStopped() async {
    if (!await _running() && !_locked()) return;
    final deadline = DateTime.now().add(stopTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!await _running() && !_locked()) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    throw const ControlException(
      'failed',
      'хранитель не остановился после выхода из сети',
    );
  }

  /// `left_at` в индексе узла: координатор удалил узел, фрагменты удалены.
  /// Читается, только когда демон не запущен (иначе его база занята).
  Future<bool> _leftAt() async {
    if (await _running() || _locked()) return false;
    final index = File('$dataDir/${FragmentStorage.indexFile}');
    if (!index.existsSync()) return false;
    final db = FragmentIndex.open(index.path);
    try {
      return db.syncValue(NodeDaemon.leftAtKey) != null;
    } finally {
      db.close();
    }
  }

  /// Убирает папку данных вышедшего узла: ключи, сертификат, `node.yaml`,
  /// индекс. Фрагменты к этому времени удалил сам демон.
  Future<void> _resetNodeData() async {
    final dir = Directory(dataDir).absolute;
    if (dir.path == home.dir.absolute.path) return;
    if (!dir.existsSync()) return;
    await dir.delete(recursive: true);
    _log.info(LogEvent('keeper_data_removed', {'path': dir.path}));
  }

  bool _lingerByAgent = false;

  /// Хранитель без входа пользователя: `loginctl enable-linger`. Уже
  /// включено (администратором или прежним включением роли) — не трогает;
  /// политика polkit не разрешает — причина для приложения, роль всё
  /// равно включается: узел работает, пока пользователь в системе.
  Future<String?> _enableLinger() async {
    _lingerByAgent = settings?.lingerByAgent ?? false;
    final l = linger;
    if (l == null || l.enabled) return null;
    final problem = await l.enable();
    if (problem == null) _lingerByAgent = true;
    _log.info(LogEvent('linger_enabled', {'problem': ?problem}));
    return problem;
  }

  /// Роль включена, а демон не запущен — запустить (старт агента). Идёт
  /// выход из роли — только следить за переносом: демон продолжит его сам.
  Future<void> ensureRunning() async {
    final s = settings;
    if (s == null || !s.enabled) return;
    if (s.leaving) {
      _startMonitor();
      return;
    }
    if (await _running()) return;
    if (await _leftAt()) {
      // Выход закончился, пока агент был остановлен: довести до конца.
      try {
        await _finalizeLeave();
      } on ControlException catch (e) {
        _log.warning(
          LogEvent('keeper_leave_finalize_failed', {'reason': e.message}),
        );
      }
      return;
    }
    final start = await _startNode();
    if (!start.started) {
      _logStartFailure(start);
      _reportStartFailure(start);
    } else {
      _log.info(const LogEvent('keeper_started', {'started': true}));
    }
  }

  /// Отчёт о том, что хранитель не поднялся при автозапуске: причина,
  /// способ запуска и хвост журнала демона.
  void _reportStartFailure(NodeStart start) {
    final lines = <String>[
      'launcher: ${launcher.kind}',
      'executable: ${launcher.executable ?? 'не найдена'}',
    ];
    if (start.log case final log? when log.trim().isNotEmpty) {
      lines
        ..add('журнал хранителя:')
        ..add(log);
    }
    reportCrash?.call(
      'Хранитель не запустился при автозапуске '
      '(${start.reason ?? 'причина неизвестна'})',
      source: 'node',
      details: lines.join('\n'),
    );
  }

  /// Почему демон не поднялся — в журнал агента: в приложении это видно
  /// как «служба не запущена», а причину без журнала не найти.
  void _logStartFailure(NodeStart start) {
    _log.warning(
      LogEvent('keeper_start_failed', {
        'reason': start.reason,
        'executable': launcher.executable,
        'launcher': launcher.kind,
        'log': ?start.log,
      }),
    );
  }

  KeeperSettings _parse(Map<String, Object?> params) {
    final storageDir = params['storageDir'] ?? dataDir;
    final quota = params['quotaBytes'];
    final up = params['uploadBytesPerSecond'] ?? 0;
    final down = params['downloadBytesPerSecond'] ?? 0;
    final schedule = params['schedule'] ?? const <Object?>[];
    if (storageDir is! String || !Directory(storageDir).isAbsolute) {
      throw const ControlException(
        'bad_request',
        'storageDir — абсолютный путь',
      );
    }
    if (quota is! int || quota < minQuotaBytes) {
      throw const ControlException(
        'bad_request',
        'quotaBytes — не меньше $minQuotaBytes',
      );
    }
    if (up is! int || down is! int || up < 0 || down < 0) {
      throw const ControlException(
        'bad_request',
        'пределы скорости — байт в секунду, 0 — без предела',
      );
    }
    if (schedule is! List<Object?> || schedule.any((r) => r is! String)) {
      throw const ControlException('bad_request', 'schedule — список правил');
    }
    for (final rule in schedule.cast<String>()) {
      try {
        SpeedRule.parse(rule);
      } on NodeConfigException catch (e) {
        throw ControlException('bad_request', 'schedule: ${e.message}');
      }
    }
    return KeeperSettings(
      enabled: true,
      storageDir: Directory(storageDir).absolute.path,
      quotaBytes: quota,
      uploadBytesPerSecond: up,
      downloadBytesPerSecond: down,
      schedule: schedule.cast<String>(),
      enabledAt: settings?.enabledAt ?? DateTime.now(),
    );
  }

  AppConfig _appConfig() {
    if (!home.initialized) {
      throw const ControlException(
        'not_configured',
        'нет учётной записи на этом устройстве',
      );
    }
    try {
      return AppConfig.load(home);
    } on ConfigException catch (e) {
      throw ControlException('failed', e.message);
    }
  }

  /// Сертификат узла от учётной записи этого устройства; уже есть свой —
  /// не выпускает. Возвращает `true`, если выпустил.
  Future<bool> _certify(Directory dir) async {
    final identity = await NodeIdentity.load(dir, crypto);
    try {
      var issued = false;
      await withKeys((keys) async {
        final owner = identity.owner;
        if (owner != null && constantTimeEquals(owner, keys.accountId)) {
          return const {};
        }
        final signed = await NodeCertificates.issue(
          crypto,
          keys,
          nodeId: identity.nodeId,
          nodeDh: identity.nodeDh,
          issuedAt: DateTime.now(),
        );
        await NodeIdentity.importCertificate(
          dir,
          crypto,
          signed.writeToBuffer(),
        );
        issued = true;
        return const {};
      });
      return issued;
    } finally {
      identity.dispose();
    }
  }

  /// `node.yaml` в папке данных узла. YAML — надмножество JSON, поэтому
  /// пишется JSON: строки и пути не нужно экранировать по правилам YAML.
  void _writeNodeConfig(
    KeeperSettings s, {
    required String coordinator,
    String? ca,
    List<String>? keys,
  }) {
    final yaml = File('$dataDir/node.yaml');
    final previous = _previousKeys(yaml);
    final config = {
      'storage': {'dir': s.storageDir, 'quota_bytes': s.quotaBytes},
      'limits': {
        'upload_bytes_per_second': s.uploadBytesPerSecond,
        'download_bytes_per_second': s.downloadBytesPerSecond,
        if (s.schedule.isNotEmpty) 'schedule': s.schedule,
      },
      'coordinator': {
        'url': coordinator,
        'ca': ?ca,
        if (keys ?? previous case final k? when k.isNotEmpty) 'keys': k,
      },
    };
    File('${yaml.path}.tmp-$pid')
      ..writeAsStringSync(
        '# Создано агентом бэкапа при включении роли хранителя из '
        'приложения.\n'
        '# Изменение роли в приложении перезапишет файл.\n'
        '${const JsonEncoder.withIndent('  ').convert(config)}\n',
        flush: true,
      )
      ..renameSync(yaml.path);
  }

  /// Ключи координатора из прежнего `node.yaml` агента: при изменении
  /// квоты приложение их не передаёт.
  static List<String>? _previousKeys(File yaml) {
    if (!yaml.existsSync()) return null;
    try {
      final text = yaml.readAsStringSync();
      final json = jsonDecode(text.substring(text.indexOf('{')));
      final keys = (json as Map<String, Object?>)['coordinator'];
      return ((keys as Map<String, Object?>?)?['keys'] as List<Object?>?)
          ?.cast<String>();
    } on Object {
      return null;
    }
  }

  Future<bool> _running() async {
    try {
      final client = await ControlClient.connect(_endpoint);
      await client.close();
      return true;
    } on ControlException {
      return false;
    }
  }

  Future<int> _usedBytes() async {
    try {
      final client = await ControlClient.connect(_endpoint);
      try {
        final status = await client.call('status');
        return status['usedBytes'] as int? ?? 0;
      } finally {
        await client.close();
      }
    } on ControlException {
      return 0;
    }
  }

  /// Останавливает запущенный демон и ждёт, пока он освободит папку;
  /// `true` — был запущен.
  Future<bool> _stopNode() async {
    final ControlClient client;
    try {
      client = await ControlClient.connect(_endpoint);
    } on ControlException {
      return false;
    }
    try {
      await client.call('stop');
    } on ControlException {
      // Уже останавливается.
    } finally {
      await client.close();
    }
    final deadline = DateTime.now().add(stopTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!await _running() && !_locked()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    throw const ControlException('failed', 'хранитель не остановился');
  }

  /// Папка данных ещё занята демоном (`node.lock`).
  bool _locked() {
    final lock = File('$dataDir/node.lock');
    if (!lock.existsSync()) return false;
    try {
      DirLock.acquire(lock, busy: '').release();
      return false;
    } on FileSystemException {
      return true;
    }
  }

  /// Запускает демон и ждёт его локальный API. `node_not_found` — программы
  /// нет рядом с агентом (это не «программа не запустилась»: службу даже не
  /// ставили); `node_start_failed` — программа есть, но демон не ответил, и
  /// в [NodeStart.log] — что он сам об этом написал.
  Future<NodeStart> _startNode() async {
    if (!await launcher.start(dataDir)) {
      return const NodeStart(started: false, reason: 'node_not_found');
    }
    final deadline = DateTime.now().add(startTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await _running()) return const NodeStart(started: true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    return NodeStart(
      started: false,
      reason: 'node_start_failed',
      log: _nodeLogTail(),
    );
  }

  /// Последние строки журнала демона (`<папка данных>/logs/node.log`):
  /// почему он не запустился. Читается хвост файла, а не весь журнал: он
  /// бывает в мегабайты. Первая строка обрезанного хвоста отбрасывается —
  /// она может быть неполной.
  String? _nodeLogTail({int lines = 12}) {
    const bytes = 16 * 1024;
    final file = File('$dataDir/logs/node.log');
    if (!file.existsSync()) return null;
    try {
      final handle = file.openSync();
      try {
        final length = handle.lengthSync();
        final from = length > bytes ? length - bytes : 0;
        handle.setPositionSync(from);
        final text = utf8.decode(
          handle.readSync(length - from),
          allowMalformed: true,
        );
        final tail = text
            .split('\n')
            .map((line) => line.trimRight())
            .where((line) => line.trim().isNotEmpty)
            .toList();
        // Хвост начат с середины строки — она неполная.
        if (from > 0 && tail.isNotEmpty) tail.removeAt(0);
        if (tail.isEmpty) return null;
        final start = tail.length > lines ? tail.length - lines : 0;
        final picked = tail.skip(start).join('\n');
        return picked.trim().isEmpty ? null : picked;
      } finally {
        handle.closeSync();
      }
    } on FileSystemException {
      return null;
    }
  }
}
