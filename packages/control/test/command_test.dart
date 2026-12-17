import 'package:control/control.dart';
import 'package:test/test.dart';

void main() {
  group('shellQuote', () {
    test('заключает аргумент в одинарные кавычки', () {
      expect(shellQuote('stats'), "'stats'");
      expect(shellQuote('a b'), "'a b'");
    });

    test('экранирует одинарную кавычку', () {
      expect(shellQuote("it's"), r"'it'\''s'");
    });

    test('не даёт оболочке выполнить подстановку', () {
      const value = r'$(rm -rf /) `id` "x"';
      expect(shellQuote(value), "'$value'");
    });

    test('нулевой байт запрещён', () {
      expect(() => shellQuote('a\u0000b'), throwsA(isA<AdminInputException>()));
    });
  });

  group('buildRemoteCommand', () {
    test('--config стоит перед admin', () {
      expect(
        buildRemoteCommand(
          executable: 'coordinator',
          configPath: '/etc/fs-coordinator/admin.yaml',
          arguments: const ['--json', 'stats'],
        ),
        "'coordinator' '--config' '/etc/fs-coordinator/admin.yaml' 'admin' "
        "'--json' 'stats'",
      );
    });

    test('без configPath флаг не добавляется', () {
      expect(
        buildRemoteCommand(
          executable: '/opt/bin/coordinator',
          arguments: const ['--json', 'node', 'list'],
        ),
        "'/opt/bin/coordinator' 'admin' '--json' 'node' 'list'",
      );
    });

    test('перевод строки в пути запрещён', () {
      expect(
        () => buildRemoteCommand(
          executable: 'coordinator',
          arguments: const [],
          configPath: '/etc/a\nb',
        ),
        throwsA(isA<AdminInputException>()),
      );
    });

    test('контейнер добавляет docker exec перед программой', () {
      expect(
        buildRemoteCommand(
          executable: 'coordinator',
          configPath: '/etc/fs-coordinator/admin.yaml',
          arguments: const ['--json', 'stats'],
          dockerContainer: 'backpeer-coordinator-1',
        ),
        "'docker' 'exec' 'backpeer-coordinator-1' 'coordinator' '--config' "
        "'/etc/fs-coordinator/admin.yaml' 'admin' '--json' 'stats'",
      );
    });

    test('оператор передаётся в окружение и журнал', () {
      expect(
        buildRemoteCommand(
          executable: 'coordinator',
          arguments: const ['--json', 'stats'],
          operator: 'mokaev_a',
        ),
        "'env' 'USER=mokaev_a' 'LOGNAME=mokaev_a' 'coordinator' 'admin' "
        "'--json' 'stats'",
      );
    });

    test('в контейнере оператор передаётся через docker exec -e', () {
      expect(
        buildRemoteCommand(
          executable: 'coordinator',
          arguments: const ['--json', 'stats'],
          dockerContainer: 'backpeer-coordinator-1',
          operator: 'mokaev_a',
        ),
        "'docker' 'exec' '-e' 'USER=mokaev_a' '-e' 'LOGNAME=mokaev_a' "
        "'backpeer-coordinator-1' 'coordinator' 'admin' '--json' 'stats'",
      );
    });

    test('недопустимое имя контейнера отклоняется', () {
      expect(
        () => buildRemoteCommand(
          executable: 'coordinator',
          arguments: const [],
          dockerContainer: 'a; rm -rf /',
        ),
        throwsA(isA<AdminInputException>()),
      );
    });

    test('пустая программа запрещена', () {
      expect(
        () => buildRemoteCommand(executable: ' ', arguments: const []),
        throwsA(isA<AdminInputException>()),
      );
    });
  });

  group('AdminInput', () {
    test('причина очищается от переводов строк', () {
      expect(
        AdminInput.reason('  сбой\nузла\tпосле   перезагрузки  '),
        'сбой узла после перезагрузки',
      );
    });

    test('значение настройки принимает строку origins', () {
      expect(
        AdminInput.settingValue('https://a.example,https://b.example'),
        'https://a.example,https://b.example',
      );
      expect(
        () => AdminInput.settingValue('a\nb'),
        throwsA(isA<AdminInputException>()),
      );
    });

    test('короткая причина не принимается', () {
      expect(
        () => AdminInput.reason('ок'),
        throwsA(isA<AdminInputException>()),
      );
    });

    test('длинная причина не принимается', () {
      expect(
        () => AdminInput.reason('x' * 501),
        throwsA(isA<AdminInputException>()),
      );
    });

    test('ключ устройства — hex от 8 до 64 символов', () {
      expect(AdminInput.deviceId('AABBCCDD'), 'aabbccdd');
      expect(
        () => AdminInput.deviceId('aabbccd'),
        throwsA(isA<AdminInputException>()),
      );
      expect(
        () => AdminInput.deviceId('zzzzzzzz'),
        throwsA(isA<AdminInputException>()),
      );
    });

    test('диапазоны CLI проверяются до отправки', () {
      expect(AdminInput.days('7'), 7);
      expect(() => AdminInput.days('0'), throwsA(isA<AdminInputException>()));
      expect(() => AdminInput.days('91'), throwsA(isA<AdminInputException>()));
      expect(AdminInput.hours('2160'), 2160);
      expect(AdminInput.limit('10000'), 10000);
    });

    test('адрес и пользователь без пробелов', () {
      expect(AdminInput.host(' coordinator.example '), 'coordinator.example');
      expect(() => AdminInput.host('a b'), throwsA(isA<AdminInputException>()));
      expect(
        () => AdminInput.username('a@b'),
        throwsA(isA<AdminInputException>()),
      );
    });
  });
}
