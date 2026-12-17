/// Одна команда `coordinator admin`, подготовленная к выполнению.
///
/// [arguments] — то, что идёт после слова `admin` (уже с `--json`).
/// Путь к программе и `--config` добавляет [buildRemoteCommand]: глобальный
/// `--config` обязан стоять перед `admin` (`docs/ops/coordinator-admin.md`).
final class AdminInvocation {
  const new({
    required this.action,
    required this.arguments,
    required this.title,
    this.mutating = false,
  });

  final AdminAction action;
  final List<String> arguments;
  final String title;
  final bool mutating;

  @override
  String toString() => '${action.name}: ${arguments.join(' ')}';
}

/// Команды, доступные оператору. Список совпадает с `coordinator admin
/// --help`; приложение не умеет выполнять ничего сверх него.
enum AdminAction {
  stats,
  accountList,
  accountFind,
  accountShow,
  accountBlock,
  accountUnblock,
  accountDelete,
  configGet,
  configSet,
  configReset,
  deviceRevoke,
  nodeList,
  nodeShow,
  nodeExclude,
  nodeInclude,
  relayStats,
  repairStats,
  audit,
}

extension AdminActionInfo on AdminAction {
  bool get mutating => switch (this) {
    AdminAction.accountBlock ||
    AdminAction.accountUnblock ||
    AdminAction.accountDelete ||
    AdminAction.configSet ||
    AdminAction.configReset ||
    AdminAction.deviceRevoke ||
    AdminAction.nodeExclude ||
    AdminAction.nodeInclude => true,
    _ => false,
  };

  String get title => switch (this) {
    AdminAction.stats => 'Сводка координатора',
    AdminAction.accountList => 'Список учётных записей',
    AdminAction.accountFind => 'Поиск учётной записи',
    AdminAction.accountShow => 'Учётная запись',
    AdminAction.accountBlock => 'Блокировка учётной записи',
    AdminAction.accountUnblock => 'Разблокировка учётной записи',
    AdminAction.accountDelete => 'Удаление учётной записи',
    AdminAction.configGet => 'Настройки координатора',
    AdminAction.configSet => 'Изменение настройки',
    AdminAction.configReset => 'Сброс настройки',
    AdminAction.deviceRevoke => 'Отзыв устройства',
    AdminAction.nodeList => 'Список хранителей',
    AdminAction.nodeShow => 'Хранитель',
    AdminAction.nodeExclude => 'Исключение узла',
    AdminAction.nodeInclude => 'Возврат узла',
    AdminAction.relayStats => 'Метрики relay',
    AdminAction.repairStats => 'Метрики ремонта',
    AdminAction.audit => 'Журнал администратора',
  };

  String get description => switch (this) {
    AdminAction.stats => 'Счётчики учётных записей, узлов и сегментов.',
    AdminAction.accountList => 'Учётные записи постранично, по имени.',
    AdminAction.accountFind => 'Поиск по имени входа или полному ключу.',
    AdminAction.accountShow => 'Устройства, узлы, сегменты и объёмы.',
    AdminAction.accountBlock => 'Запрет новых операций учётной записи.',
    AdminAction.accountUnblock => 'Снятие блокировки.',
    AdminAction.accountDelete => 'Удаление учётной записи, данных и узлов.',
    AdminAction.configGet => 'Изменяемые настройки и их значения.',
    AdminAction.configSet => 'Переопределение настройки без перезапуска.',
    AdminAction.configReset => 'Возврат настройки к значению конфигурации.',
    AdminAction.deviceRevoke => 'Отзыв устройства без подписи учётной записи.',
    AdminAction.nodeList => 'Узлы сети, при желании — одной учётной записи.',
    AdminAction.nodeShow => 'Ёмкость, аудиты и адреса узла.',
    AdminAction.nodeExclude => 'Узел перестаёт получать фрагменты.',
    AdminAction.nodeInclude => 'Узел снова участвует в размещении.',
    AdminAction.relayStats => 'Relay, трафик и доля relay за период.',
    AdminAction.repairStats => 'Очередь, задания и трафик ремонта.',
    AdminAction.audit => 'Последние изменяющие действия операторов.',
  };
}

/// Экранирует один аргумент для удалённой POSIX-оболочки.
///
/// `ssh` передаёт строку оболочке на сервере, поэтому каждый аргумент
/// заключается в одинарные кавычки, а встречающаяся одинарная кавычка
/// заменяется на `'\''`. Проверка входа не заменяет экранирование: причина
/// блокировки и имя учётной записи — свободный текст.
String shellQuote(String value) {
  if (value.contains('\u0000')) {
    throw const AdminInputException('аргумент содержит нулевой байт');
  }
  return "'${value.replaceAll("'", r"'\''")}'";
}

/// Собирает полную строку для `SSHClient.execute`.
String buildRemoteCommand({
  required String executable,
  required List<String> arguments,
  String? configPath,
  String? dockerContainer,
  String dockerExecutable = 'docker',
  String? operator,
}) {
  final program = executable.trim();
  if (program.isEmpty) {
    throw const AdminInputException('не задан путь к coordinator');
  }
  if (program.contains('\u0000') || program.contains('\n')) {
    throw const AdminInputException(
      'путь к coordinator содержит перевод строки',
    );
  }
  final config = configPath?.trim() ?? '';
  if (config.contains('\u0000') || config.contains('\n')) {
    throw const AdminInputException(
      'путь к admin.yaml содержит перевод строки',
    );
  }
  final container = dockerContainer?.trim() ?? '';
  final docker = dockerExecutable.trim();
  final actor = operator?.trim() ?? '';
  if (actor.isNotEmpty) AdminInput.username(actor);
  if (container.isEmpty && dockerContainer != null) {
    throw const AdminInputException('имя контейнера пустое');
  }
  if (container.isNotEmpty) {
    AdminInput.dockerContainer(container);
    if (docker.isEmpty || docker.contains('\n') || docker.contains('\u0000')) {
      throw const AdminInputException('не задана программа docker');
    }
  }
  final tokens = <String>[
    if (container.isNotEmpty) ...[
      docker,
      'exec',
      if (actor.isNotEmpty) ...['-e', 'USER=$actor', '-e', 'LOGNAME=$actor'],
      container,
    ],
    if (container.isEmpty && actor.isNotEmpty) ...[
      'env',
      'USER=$actor',
      'LOGNAME=$actor',
    ],
    program,
    if (config.isNotEmpty) ...['--config', config],
    'admin',
    ...arguments,
  ];
  return tokens.map(shellQuote).join(' ');
}

/// Неверный ввод в форме приложения.
final class AdminInputException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Проверки полей формы. Сообщения — для оператора, по-русски.
abstract final class AdminInput {
  static String accountQuery(String value) {
    final v = value.trim();
    if (v.isEmpty) {
      throw const AdminInputException('укажите имя учётной записи или ключ');
    }
    if (v.length > 256) {
      throw const AdminInputException('запрос длиннее 256 символов');
    }
    _noControl(v, 'запрос');
    return v;
  }

  static String deviceId(String value) {
    final v = value.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{8,64}$').hasMatch(v)) {
      throw const AdminInputException(
        'устройство — не меньше 8 hex-символов ключа',
      );
    }
    return v;
  }

  static String nodeId(String value) {
    final v = value.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{8,64}$').hasMatch(v)) {
      throw const AdminInputException(
        'узел — не меньше 8 hex-символов node_id',
      );
    }
    return v;
  }

  /// Причина изменения: обязательна, не короче 3 символов, без переводов
  /// строк (журнал координатора — одна строка на событие).
  static String reason(String value) {
    var v = value.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
    v = v.replaceAll(RegExp(' {2,}'), ' ');
    if (v.length < 3) {
      throw const AdminInputException('причина — не короче 3 символов');
    }
    if (v.length > 500) {
      throw const AdminInputException('причина длиннее 500 символов');
    }
    _noControl(v, 'причина');
    return v;
  }

  static int days(String value) => _range(value, 1, 90, 'дней');

  static int hours(String value) => _range(value, 1, 2160, 'часов');

  static int limit(String value) => _range(value, 1, 10000, 'записей');

  static int port(String value) => _range(value, 1, 65535, 'порт');

  static int timeoutSeconds(String value) =>
      _range(value, 5, 600, 'таймаут, секунд');

  static String host(String value) {
    final v = value.trim();
    if (v.isEmpty) throw const AdminInputException('укажите адрес сервера');
    if (v.length > 255) {
      throw const AdminInputException('адрес сервера длиннее 255 символов');
    }
    if (v.contains(RegExp(r'[\s/]'))) {
      throw const AdminInputException(
        'адрес сервера — имя или IP без пробелов и пути',
      );
    }
    _noControl(v, 'адрес');
    return v;
  }

  static String username(String value) {
    final v = value.trim();
    if (v.isEmpty) throw const AdminInputException('укажите пользователя SSH');
    if (v.length > 128) {
      throw const AdminInputException('имя пользователя длиннее 128 символов');
    }
    if (v.contains(RegExp(r'[\s@]'))) {
      // `user@host` разбирается отдельно; здесь только имя.
      throw const AdminInputException('имя пользователя без @ и пробелов');
    }
    _noControl(v, 'имя пользователя');
    return v;
  }

  /// Ключ настройки координатора: `repair.enabled`.
  static String settingKey(String value) {
    final v = value.trim();
    if (v.isEmpty) throw const AdminInputException('укажите ключ настройки');
    if (v.length > 128 ||
        !RegExp(r'^[a-z][a-z0-9_]*\.[a-z0-9_]+$').hasMatch(v)) {
      throw const AdminInputException('ключ настройки — вида repair.enabled');
    }
    return v;
  }

  /// Значение настройки для CLI: bool, число или строка (origins).
  static String settingValue(Object value) {
    final String text;
    switch (value) {
      case final bool b:
        text = '$b';
      case final num n when n.isFinite:
        text = '$n';
      case final String s:
        if (s.length > 4096 || s.contains('\u0000') || s.contains('\n')) {
          throw const AdminInputException('значение настройки слишком велико');
        }
        text = s;
      default:
        throw const AdminInputException(
          'значение настройки — число, строка или да/нет',
        );
    }
    if (text.length > 4096) {
      throw const AdminInputException('значение настройки слишком велико');
    }
    return text;
  }

  static String executable(String value) {
    final v = value.trim();
    if (v.isEmpty) {
      throw const AdminInputException('укажите путь к программе coordinator');
    }
    if (v.contains('\u0000') || v.contains('\n')) {
      throw const AdminInputException(
        'путь к coordinator содержит перевод строки',
      );
    }
    return v;
  }

  /// Имя или идентификатор контейнера Docker. Допустимы буквы, цифры,
  /// `_`, `.` и `-`; начинаться имя должно с буквы или цифры.
  static String dockerContainer(String value) {
    final v = value.trim();
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$').hasMatch(v)) {
      throw const AdminInputException(
        'имя контейнера — буквы, цифры, «_», «.», «-», до 128 символов',
      );
    }
    return v;
  }

  static String optionalPath(String value) {
    final v = value.trim();
    if (v.contains('\u0000') || v.contains('\n')) {
      throw const AdminInputException('путь содержит перевод строки');
    }
    return v;
  }

  static String fingerprint(String value) {
    final v = value.trim();
    if (v.isEmpty) return '';
    if (!v.startsWith('SHA256:')) {
      throw const AdminInputException(
        'отпечаток в формате SHA256:… (как печатает ssh -l)',
      );
    }
    return v;
  }

  static int _range(String value, int min, int max, String what) {
    final n = int.tryParse(value.trim());
    if (n == null) {
      throw AdminInputException('$what — целое число');
    }
    if (n < min || n > max) {
      throw AdminInputException('$what — от $min до $max');
    }
    return n;
  }

  static void _noControl(String value, String what) {
    for (final code in value.codeUnits) {
      if (code < 32 || code == 127) {
        throw AdminInputException('$what содержит управляющий символ');
      }
    }
  }
}
