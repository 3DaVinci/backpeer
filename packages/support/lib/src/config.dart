import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:logging/logging.dart';
import 'package:yaml/yaml.dart';

/// Текст приветствия по умолчанию: бот отвечает на `/start` и на первое
/// сообщение нового обращения.
const defaultSupportWelcome = '''
Здравствуйте! Это поддержка Backpeer.

Опишите проблему одним сообщением: что вы делали, что произошло и когда. Если знаете логин учётной записи — укажите его, так оператор быстрее найдёт ваш случай.

Ответ придёт в этот чат. Команды: /help — подсказка, /close — закрыть обращение.

Не присылайте пароли, фразы восстановления и ключи: поддержка их не спрашивает.
''';

/// Подсказка по командам (`/help`).
const defaultSupportHelp = '''
Напишите сообщение с описанием проблемы — оно попадёт оператору поддержки, ответ придёт сюда же.

/close — закрыть обращение.
/start — начать заново.

Принимаю только текст. Не присылайте пароли, фразы восстановления и ключи.
''';

/// Ошибка в настройках службы поддержки: сообщение для оператора.
final class SupportConfigException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'SupportConfigException: $message';
}

/// Ошибка в файле секрета: сообщение для оператора.
final class SupportSecretException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'SupportSecretException: $message';
}

/// Настройки службы поддержки: YAML-файл и переменные окружения
/// `FS_SUPPORT_<РАЗДЕЛ>_<КЛЮЧ>` поверх него.
///
/// Токен бота и токен API панели в файле настроек не хранятся: заданы только
/// пути к файлам, которые читаются при запуске.
final class SupportConfig {
  const new({
    required this.telegramTokenFile,
    required this.apiTokenFile,
    this.telegramApiBase = 'https://api.telegram.org',
    this.pollTimeout = const Duration(seconds: 25),
    this.host = '127.0.0.1',
    this.port = 8093,
    this.databasePath = 'var/support.db',
    this.retention = const Duration(days: 365),
    this.messagesPerMinute = 10,
    this.messagesBurst = 5,
    this.maxMessageChars = 4000,
    this.maxReplyChars = 4000,
    this.maxBodyBytes = 16 * 1024,
    this.requestTimeout = const Duration(seconds: 10),
    this.welcome = defaultSupportWelcome,
    this.logLevel = Level.INFO,
  });

  /// Из YAML-текста [yaml] (может быть пустым) и окружения [environment].
  factory parse(String yaml, Map<String, String> environment) {
    final Object? doc;
    try {
      doc = loadYaml(yaml);
    } on YamlException catch (e) {
      throw SupportConfigException('YAML не разбирается: ${e.message}');
    }
    if (doc != null && doc is! YamlMap) {
      throw const SupportConfigException(
        'корень настроек должен быть словарём',
      );
    }
    final values = <String, Object?>{};
    void flatten(String prefix, YamlMap map) {
      for (final MapEntry(:key, :value) in map.entries) {
        final name = prefix.isEmpty ? '$key' : '$prefix.$key';
        if (value is YamlMap) {
          flatten(name, value);
        } else {
          values[name] = value;
        }
      }
    }

    if (doc is YamlMap) flatten('', doc);
    final unknown = values.keys.where((k) => !_keys.contains(k)).toList();
    if (unknown.isNotEmpty) {
      throw SupportConfigException(
        'неизвестные настройки: ${unknown.join(', ')}',
      );
    }
    for (final key in _keys) {
      final env = environment[envName(key)];
      if (env != null && env.isNotEmpty) values[key] = env;
    }
    return _Reader(values).build();
  }

  /// Из файла [path] (если задан) и окружения процесса.
  factory load(String? path) => SupportConfig.parse(
    path == null ? '' : File(path).readAsStringSync(),
    Platform.environment,
  );

  /// `api.port` → `FS_SUPPORT_API_PORT`.
  static String envName(String key) =>
      'FS_SUPPORT_${key.replaceAll('.', '_').toUpperCase()}';

  /// Файл с токеном бота BotFather.
  final String telegramTokenFile;

  /// Файл с токеном, которым панель оператора обращается к API поддержки.
  /// Тот же токен задаётся в настройках панели (`support.token_file`).
  final String apiTokenFile;

  /// Адрес Bot API; `https://api.telegram.org` или свой локальный сервер
  /// Bot API (стенд, `telegram.api_base`).
  final String telegramApiBase;

  /// Сколько секунд Telegram держит запрос `getUpdates`.
  final Duration pollTimeout;

  /// Адрес HTTP API поддержки. По умолчанию только локальный: снаружи
  /// доступна лишь панель оператора, а не эта служба.
  final String host;
  final int port;

  /// Файл базы обращений (SQLite).
  final String databasePath;

  /// Сколько суток хранить закрытые обращения.
  final Duration retention;

  /// Предел входящих сообщений одного пользователя: в минуту и запас.
  final int messagesPerMinute;
  final int messagesBurst;

  /// Предел длины сообщения клиента и ответа оператора (Telegram — 4096).
  final int maxMessageChars;
  final int maxReplyChars;

  /// Предел тела запроса к API панели.
  final int maxBodyBytes;

  /// Таймаут запроса к Telegram и API панели.
  final Duration requestTimeout;

  /// Приветствие бота на `/start`.
  final String welcome;

  final Level logLevel;

  /// Читает токен бота из [telegramTokenFile].
  String readTelegramToken() => readSupportSecretFile(
    telegramTokenFile,
    name: 'telegram.token_file',
    pattern: RegExp(r'^\d+:[A-Za-z0-9_-]{10,}$'),
    hint: 'токен BotFather вида 123456:AA…',
  );

  /// Читает токен API панели из [apiTokenFile].
  String readApiToken() => readSupportSecretFile(
    apiTokenFile,
    name: 'api.token_file',
    pattern: RegExp(r'^[A-Za-z0-9_-]{32,128}$'),
    hint: 'токен из `support token` (32–128 символов base64url)',
  );

  static const _keys = {
    'telegram.token_file',
    'telegram.api_base',
    'telegram.poll_timeout_seconds',
    'api.host',
    'api.port',
    'api.token_file',
    'database.path',
    'database.retention_days',
    'limits.messages_per_minute',
    'limits.messages_burst',
    'limits.max_message_chars',
    'limits.max_reply_chars',
    'limits.max_body_bytes',
    'limits.request_timeout_seconds',
    'bot.welcome',
    'log.level',
  };
}

/// Читает секрет из файла. Секрет не должен содержать пробелов и переводов
/// строк: хвостовой перевод строки от редактора отбрасывается.
String readSupportSecretFile(
  String path, {
  required String name,
  required RegExp pattern,
  required String hint,
  int maxBytes = 4096,
}) {
  final file = File(path);
  final String raw;
  try {
    if (file.lengthSync() > maxBytes) {
      throw SupportSecretException('$name: файл больше $maxBytes байт');
    }
    raw = file.readAsStringSync();
  } on FileSystemException catch (e) {
    throw SupportSecretException('$name не читается: ${e.message}');
  }
  final value = raw.trim();
  if (value.isEmpty) {
    throw SupportSecretException('$name: пустой файл');
  }
  if (RegExp(r'\s').hasMatch(value)) {
    throw SupportSecretException('$name: пробелы и переводы строк недопустимы');
  }
  if (!pattern.hasMatch(value)) {
    throw SupportSecretException('$name: нужен $hint');
  }
  return value;
}

/// Случайный токен API панели: 32 байта в base64url без выравнивания.
String generateSupportApiToken([Random? random]) {
  final source = random ?? Random.secure();
  final bytes = List<int>.generate(32, (_) => source.nextInt(256));
  return base64UrlEncode(bytes).replaceAll('=', '');
}

final class _Reader {
  new(this._values);

  final Map<String, Object?> _values;

  SupportConfig build() {
    final apiBase = _url('telegram.api_base') ?? 'https://api.telegram.org';
    final host = _string('api.host') ?? '127.0.0.1';
    if (host.isEmpty || host.length > 255 || host.contains(RegExp(r'\s'))) {
      throw const SupportConfigException('api.host: недопустимый адрес');
    }
    final welcome = _string('bot.welcome') ?? defaultSupportWelcome;
    if (welcome.trim().isEmpty) {
      throw const SupportConfigException('bot.welcome: пустое приветствие');
    }
    return SupportConfig(
      telegramTokenFile: _required('telegram.token_file'),
      apiTokenFile: _required('api.token_file'),
      telegramApiBase: apiBase,
      pollTimeout: Duration(
        seconds: _int('telegram.poll_timeout_seconds', 1, 50) ?? 25,
      ),
      host: host,
      port: _int('api.port', 1, 65535) ?? 8093,
      databasePath: _required('database.path'),
      retention: Duration(
        days: _int('database.retention_days', 1, 3650) ?? 365,
      ),
      messagesPerMinute: _int('limits.messages_per_minute', 1, 600) ?? 10,
      messagesBurst: _int('limits.messages_burst', 1, 100) ?? 5,
      maxMessageChars: _int('limits.max_message_chars', 100, 4000) ?? 4000,
      maxReplyChars: _int('limits.max_reply_chars', 100, 4000) ?? 4000,
      maxBodyBytes: _int('limits.max_body_bytes', 1024, 1 << 20) ?? 16 * 1024,
      requestTimeout: Duration(
        seconds: _int('limits.request_timeout_seconds', 1, 120) ?? 10,
      ),
      welcome: welcome,
      logLevel:
          _enum('log.level', {
            'fine': Level.FINE,
            'info': Level.INFO,
            'warning': Level.WARNING,
            'severe': Level.SEVERE,
          }) ??
          Level.INFO,
    );
  }

  String _required(String key) {
    final value = _string(key);
    if (value == null || value.isEmpty) {
      throw SupportConfigException('$key: обязательная настройка');
    }
    if (value.length > 4096) {
      throw SupportConfigException('$key: слишком длинный путь');
    }
    return value;
  }

  String? _string(String key) {
    final value = _values[key];
    if (value == null) return null;
    if (value is String) return value;
    throw SupportConfigException('$key: ожидается строка');
  }

  String? _url(String key) {
    final value = _string(key);
    if (value == null) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw SupportConfigException(
        '$key: нужен адрес вида https://api.telegram.org',
      );
    }
    return value.replaceFirst(RegExp(r'/+$'), '');
  }

  int? _int(String key, int min, int max) {
    final value = _values[key];
    if (value == null) return null;
    final parsed = value is int ? value : int.tryParse('$value');
    if (parsed == null || parsed < min || parsed > max) {
      throw SupportConfigException('$key: число от $min до $max');
    }
    return parsed;
  }

  T? _enum<T>(String key, Map<String, T> options) {
    final value = _string(key);
    if (value == null) return null;
    final found = options[value];
    if (found == null) {
      throw SupportConfigException('$key: одно из ${options.keys.join(', ')}');
    }
    return found;
  }
}
