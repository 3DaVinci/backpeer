import 'dart:io';

import 'package:support/support.dart';
import 'package:test/test.dart';

String _yaml({String extra = ''}) => '''
telegram:
  token_file: /etc/backpeer-support/telegram.token
  poll_timeout_seconds: 20
api:
  host: 127.0.0.1
  port: 8094
  token_file: /etc/backpeer-support/api.token
database:
  path: /var/lib/backpeer-support/support.db
  retention_days: 30
limits:
  messages_per_minute: 5
  messages_burst: 2
  max_message_chars: 2000
  max_reply_chars: 3000
  max_body_bytes: 4096
  request_timeout_seconds: 7
log:
  level: warning
$extra''';

void main() {
  test('настройки разбираются, значения по умолчанию', () {
    final config = SupportConfig.parse(_yaml(), {});
    expect(config.telegramTokenFile, '/etc/backpeer-support/telegram.token');
    expect(config.apiTokenFile, '/etc/backpeer-support/api.token');
    expect(config.port, 8094);
    expect(config.pollTimeout, const Duration(seconds: 20));
    expect(config.retention, const Duration(days: 30));
    expect(config.messagesPerMinute, 5);
    expect(config.messagesBurst, 2);
    expect(config.maxMessageChars, 2000);
    expect(config.maxReplyChars, 3000);
    expect(config.maxBodyBytes, 4096);
    expect(config.requestTimeout, const Duration(seconds: 7));
  });

  test('пустой YAML — ошибка: нужны токены и база', () {
    expect(
      () => SupportConfig.parse('', {}),
      throwsA(isA<SupportConfigException>()),
    );
  });

  test('переменные окружения важнее файла, пустые пропускаются', () {
    final config = SupportConfig.parse(_yaml(), {
      'FS_SUPPORT_API_PORT': '9000',
      'FS_SUPPORT_LIMITS_MESSAGES_PER_MINUTE': '20',
      'FS_SUPPORT_TELEGRAM_TOKEN_FILE': '',
    });
    expect(config.port, 9000);
    expect(config.messagesPerMinute, 20);
    expect(config.telegramTokenFile, '/etc/backpeer-support/telegram.token');
  });

  test('неизвестная настройка — ошибка', () {
    expect(
      () => SupportConfig.parse('${_yaml()}bogus: 1\n', {}),
      throwsA(
        isA<SupportConfigException>().having(
          (e) => e.message,
          'message',
          contains('bogus'),
        ),
      ),
    );
  });

  test('пределы и адреса проверяются', () {
    for (final bad in [
      'telegram.api_base: ftp://x\n',
      'api.port: 0\n',
      'limits.max_message_chars: 5000\n',
      'limits.messages_per_minute: 0\n',
      'database.retention_days: 0\n',
      'bot.welcome: "   "\n',
    ]) {
      expect(
        () => SupportConfig.parse('${_yaml()}$bad', {}),
        throwsA(isA<SupportConfigException>()),
        reason: bad,
      );
    }
  });

  test('токены читаются из файлов, перевод строки допустим', () {
    final root = Directory.systemTemp.createTempSync('fs-support-config-');
    addTearDown(() => root.deleteSync(recursive: true));
    final telegram = File('${root.path}/telegram.token')
      ..writeAsStringSync('123456:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw\n');
    final api = File('${root.path}/api.token')
      ..writeAsStringSync('abcdefghijklmnopqrstuvwxyz0123456789ABCDE\n');
    final config = SupportConfig.parse('''
telegram:
  token_file: ${telegram.path}
api:
  token_file: ${api.path}
database:
  path: ${root.path}/support.db
''', {});
    expect(config.readTelegramToken(), startsWith('123456:'));
    expect(config.readApiToken(), startsWith('abcdefghijklmnopqrstuvwxyz'));
    expect(generateSupportApiToken().length, greaterThanOrEqualTo(32));
  });

  test('плохие токены отклоняются', () {
    final root = Directory.systemTemp.createTempSync('fs-support-config-');
    addTearDown(() => root.deleteSync(recursive: true));
    final bad = File('${root.path}/bad.token')..writeAsStringSync('нет токена');
    expect(
      () => readSupportSecretFile(
        bad.path,
        name: 'telegram.token_file',
        pattern: RegExp(r'^\d+:[A-Za-z0-9_-]{10,}$'),
        hint: 'токен',
      ),
      throwsA(isA<SupportSecretException>()),
    );
    expect(
      () => readSupportSecretFile(
        '${root.path}/missing.token',
        name: 'api.token_file',
        pattern: RegExp(r'^[A-Za-z0-9_-]{32,}$'),
        hint: 'токен',
      ),
      throwsA(isA<SupportSecretException>()),
    );
  });
}
