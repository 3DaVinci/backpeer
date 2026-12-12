import 'package:control/control.dart';
import 'package:test/test.dart';

void main() {
  test('docker ps разбирается в контейнеры', () {
    final containers = parseDockerContainers('''
{"ID":"abcdef0123456789","Names":"backpeer-coordinator","Image":"backpeer/coordinator:0.0.12","Status":"Up 2 hours"}
{"ID":"0123456789abcdef","Names":"postgres","Image":"postgres:17","Status":"Up 2 hours"}
''');
    expect(containers, hasLength(2));
    expect(containers.first.name, 'backpeer-coordinator');
    expect(containers.first.image, 'backpeer/coordinator:0.0.12');
    expect(containers.first.shortId, 'abcdef012345');
    expect(containers.last.status, 'Up 2 hours');
  });

  test('пустой вывод — нет контейнеров', () {
    expect(parseDockerContainers(''), isEmpty);
    expect(parseDockerContainers('\n\n'), isEmpty);
  });

  test('битая строка — ошибка протокола', () {
    expect(
      () => parseDockerContainers('не json'),
      throwsA(isA<AdminProtocolException>()),
    );
    expect(
      () => parseDockerContainers('{"ID":"a","Names":""}'),
      throwsA(isA<AdminProtocolException>()),
    );
  });

  test('идентификатор контейнера проверяется', () {
    expect(
      AdminInput.dockerContainer('backpeer-coordinator-1'),
      'backpeer-coordinator-1',
    );
    expect(
      () => AdminInput.dockerContainer('--help'),
      throwsA(isA<AdminInputException>()),
    );
  });
}
