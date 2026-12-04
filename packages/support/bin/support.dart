import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:core/core.dart' show appVersion, writePrivateFileAtomic;
import 'package:support/support.dart';

const _usage = '''
Telegram-бот поддержки Backpeer (docs/ops/support.md).

  support serve  [--config <файл>]   запустить бота и API панели
  support check  [--config <файл>]   проверить токены, базу и Bot API
  support health [--config <файл>]   проверить, что служба отвечает
  support token  [--file <файл>]     создать токен API для панели
  support version                    версия продукта

Настройки — YAML-файл и переменные FS_SUPPORT_*.
Коды выхода: 0 — успех, 1 — ошибка, 64 — неверный вызов, 78 — настройки.
''';

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('config', abbr: 'c', help: 'YAML-файл настроек')
    ..addFlag('help', abbr: 'h', negatable: false)
    ..addCommand('serve', ArgParser()..addOption('config', abbr: 'c'))
    ..addCommand('check', ArgParser()..addOption('config', abbr: 'c'))
    ..addCommand('health', ArgParser()..addOption('config', abbr: 'c'))
    ..addCommand('token', ArgParser()..addOption('file', abbr: 'f'))
    ..addCommand('version');
  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln('${e.message}\n\n$_usage');
    exit(64);
  }
  if (args.flag('help') || args.command == null) {
    stdout.write(_usage);
    exit(args.command == null && !args.flag('help') ? 64 : 0);
  }
  final command = args.command!.name;
  if (command == 'version') {
    stdout.writeln('support $appVersion');
    return;
  }
  if (command == 'token') {
    exitCode = _token(args.command!.option('file'));
    return;
  }
  final configPath = args.command!.option('config') ?? args.option('config');
  final SupportConfig config;
  try {
    config = SupportConfig.load(configPath);
  } on Object catch (e) {
    stderr.writeln('Настройки: $e');
    exit(78);
  }
  switch (command) {
    case 'check':
      exitCode = await _check(config);
    case 'health':
      exitCode = await _health(config);
    case 'serve':
      try {
        final service = await SupportService.start(config);
        stdout.writeln(
          jsonEncode({
            'event': 'listening',
            'port': service.port,
            'version': appVersion,
          }),
        );
        await _untilSignal();
        await service.close();
      } on SupportConfigException catch (e) {
        stderr.writeln('Настройки: ${e.message}');
        exitCode = 78;
      } on SupportSecretException catch (e) {
        stderr.writeln('Секрет: ${e.message}');
        exitCode = 78;
      } on TelegramException catch (e) {
        stderr.writeln('Telegram: ${e.message}');
        exitCode = e.isUnauthorized ? 78 : 1;
      } on Object catch (e) {
        stderr.writeln('Ошибка: $e');
        exitCode = 1;
      }
  }
}

int _token(String? path) {
  final token = generateSupportApiToken();
  if (path == null || path.isEmpty) {
    stdout.writeln(token);
    stderr.writeln(
      'Сохраните токен в файл с правами 0600 и укажите его в api.token_file '
      'и support.token_file панели (docs/ops/support.md).',
    );
    return 0;
  }
  try {
    writePrivateFileAtomic(File(path), utf8.encode('$token\n'));
  } on Object catch (e) {
    stderr.writeln('Не удалось записать $path: $e');
    return 1;
  }
  stdout.writeln('Токен записан: $path');
  stderr.writeln(
    'Тот же файл читают служба поддержки (api.token_file) и панель '
    '(support.token_file).',
  );
  return 0;
}

Future<int> _check(SupportConfig config) async {
  late final String telegramToken;
  late final String apiToken;
  try {
    telegramToken = config.readTelegramToken();
    apiToken = config.readApiToken();
  } on SupportSecretException catch (e) {
    stderr.writeln('Секрет: ${e.message}');
    return 78;
  }
  final SupportStore store;
  try {
    store = SupportStore.open(config.databasePath);
  } on Object catch (e) {
    stderr.writeln('База: $e');
    return 1;
  }
  final telegram = TelegramClient(
    token: telegramToken,
    apiBase: Uri.parse(config.telegramApiBase),
    timeout: config.requestTimeout,
  );
  try {
    final info = await telegram.getMe();
    final summary = store.summary();
    stdout
      ..writeln('Служба поддержки: support $appVersion')
      ..writeln(
        'Бот: ${info.username == null ? 'без @username' : '@${info.username}'} '
        '(id ${info.id})',
      )
      ..writeln('База: ${config.databasePath}')
      ..writeln(
        'Обращения: открытых ${summary.openDialogs}, непрочитанных '
        '${summary.unreadMessages}, закрыто за сутки ${summary.closed24h}',
      )
      ..writeln(
        'API панели: ${config.host}:${config.port}, токен '
        '${apiToken.length} символов',
      )
      ..writeln(
        'Хранение закрытых обращений: ${config.retention.inDays} суток',
      );
    return 0;
  } on TelegramException catch (e) {
    stderr.writeln('Telegram: ${e.message}');
    return e.isUnauthorized ? 78 : 1;
  } on Object catch (e) {
    stderr.writeln('Проверка не прошла: $e');
    return 1;
  } finally {
    telegram.close(force: true);
    store.close();
  }
}

Future<int> _health(SupportConfig config) async {
  var host = config.host;
  if (host == '0.0.0.0') host = '127.0.0.1';
  if (host == '::' || host == '[::]') host = '::1';
  if (host.contains(':') && !host.startsWith('[')) host = '[$host]';
  final client = HttpClient()..connectionTimeout = config.requestTimeout;
  try {
    final request = await client
        .getUrl(Uri.parse('http://$host:${config.port}/health'))
        .timeout(config.requestTimeout);
    final response = await request.close().timeout(config.requestTimeout);
    final body = await utf8.decoder.bind(response).join();
    if (response.statusCode != 200) {
      stderr.writeln('Ответ ${response.statusCode}: $body');
      return 1;
    }
    stdout.writeln(body);
    return 0;
  } on Object catch (e) {
    stderr.writeln('Служба не отвечает: $e');
    return 1;
  } finally {
    client.close(force: true);
  }
}

Future<void> _untilSignal() async {
  final stop = Completer<void>();
  final subscriptions = [
    for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm])
      signal.watch().listen((_) {
        if (!stop.isCompleted) stop.complete();
      }),
  ];
  await stop.future;
  for (final s in subscriptions) {
    await s.cancel();
  }
}
