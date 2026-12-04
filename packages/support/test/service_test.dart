import 'dart:convert';
import 'dart:io';

import 'package:support/support.dart';
import 'package:test/test.dart';

import 'support/fake_telegram.dart';

void main() {
  test('служба запускается, отдаёт health и останавливается', () async {
    final root = Directory.systemTemp.createTempSync('fs-support-service-');
    addTearDown(() => root.deleteSync(recursive: true));
    final telegram = File('${root.path}/telegram.token')
      ..writeAsStringSync('123456:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw');
    final api = File('${root.path}/api.token')
      ..writeAsStringSync('abcdefghijklmnopqrstuvwxyz0123456789ABCDE');
    final config = SupportConfig(
      telegramTokenFile: telegram.path,
      apiTokenFile: api.path,
      port: 0,
      databasePath: '${root.path}/support.db',
    );
    final fake = FakeTelegram();
    final service = await SupportService.start(
      config,
      store: SupportStore.inMemory(),
      telegram: fake,
      polling: false,
    );
    try {
      expect(service.status['username'], 'backpeer_support');
      expect(service.port, greaterThan(0));
      final client = HttpClient();
      try {
        final request = await client.getUrl(
          Uri.parse('http://127.0.0.1:${service.port}/health'),
        );
        final response = await request.close();
        final body = jsonDecode(
          await utf8.decoder.bind(response).join(),
        ) as Map<String, Object?>;
        expect(response.statusCode, 200);
        expect(body['status'], 'ok');
        expect((body['bot']! as Map)['username'], 'backpeer_support');
      } finally {
        client.close(force: true);
      }
    } finally {
      await service.close();
    }
  });

  test('неверный токен бота не даёт запуститься', () async {
    final root = Directory.systemTemp.createTempSync('fs-support-service-');
    addTearDown(() => root.deleteSync(recursive: true));
    final telegram = File('${root.path}/telegram.token')
      ..writeAsStringSync('123456:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw');
    final api = File('${root.path}/api.token')
      ..writeAsStringSync('abcdefghijklmnopqrstuvwxyz0123456789ABCDE');
    final fake = FakeTelegram()
      ..getMeError = const TelegramException('Unauthorized', code: 401);
    await expectLater(
      SupportService.start(
        SupportConfig(
          telegramTokenFile: telegram.path,
          apiTokenFile: api.path,
          port: 0,
          databasePath: '${root.path}/support.db',
        ),
        store: SupportStore.inMemory(),
        telegram: fake,
        polling: false,
      ),
      throwsA(
        isA<TelegramException>().having(
          (e) => e.isUnauthorized,
          'unauthorized',
          isTrue,
        ),
      ),
    );
  });
}
