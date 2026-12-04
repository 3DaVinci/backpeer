import 'dart:convert';
import 'dart:io';

import 'package:support/support.dart';
import 'package:test/test.dart';

void main() {
  const token = '123456:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw';
  late HttpServer server;
  late HttpClient http;
  final requests = <({String method, String body})>[];
  var failWith = 0;

  setUp(() async {
    requests.clear();
    failWith = 0;
    server = (await HttpServer.bind(InternetAddress.loopbackIPv4, 0))
      ..listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        requests.add((method: request.uri.path, body: body));
        final response = request.response
          ..headers.contentType = ContentType.json;
        if (failWith == 401) {
          response
            ..statusCode = 401
            ..write(
              jsonEncode({
                'ok': false,
                'error_code': 401,
                'description': 'Unauthorized',
              }),
            );
        } else if (failWith == 429) {
          response
            ..statusCode = 429
            ..write(
              jsonEncode({
                'ok': false,
                'error_code': 429,
                'description': 'Too Many Requests: retry later',
                'parameters': {'retry_after': 7},
              }),
            );
        } else if (request.uri.path.endsWith('/getMe')) {
          response.write(
            jsonEncode({
              'ok': true,
              'result': {
                'id': 1,
                'is_bot': true,
                'first_name': 'Backpeer',
                'username': 'backpeer_support',
              },
            }),
          );
        } else if (request.uri.path.endsWith('/getUpdates')) {
          response.write(
            jsonEncode({
              'ok': true,
              'result': [
                {
                  'update_id': 11,
                  'message': {'message_id': 5, 'text': 'Привет'},
                },
              ],
            }),
          );
        } else if (request.uri.path.endsWith('/sendMessage')) {
          response.write(
            jsonEncode({
              'ok': true,
              'result': {'message_id': 77, 'date': 1764835200},
            }),
          );
        } else {
          response
            ..statusCode = 404
            ..write(jsonEncode({'ok': false, 'description': 'not found'}));
        }
        await response.close();
      });
    http = HttpClient();
  });

  tearDown(() async {
    http.close(force: true);
    await server.close(force: true);
  });

  TelegramClient client() => TelegramClient(
    token: token,
    apiBase: Uri.parse('http://127.0.0.1:${server.port}'),
    timeout: const Duration(seconds: 2),
    http: http,
  );

  test('getMe, getUpdates и sendMessage разбираются', () async {
    final telegram = client();
    final me = await telegram.getMe();
    expect(me.id, 1);
    expect(me.username, 'backpeer_support');
    expect(requests.last.method, '/bot$token/getMe');

    final updates = await telegram.getUpdates(
      offset: 5,
      timeout: const Duration(seconds: 1),
    );
    expect(updates.single['update_id'], 11);
    final body = jsonDecode(requests.last.body) as Map<String, Object?>;
    expect(body['offset'], 5);
    expect(body['timeout'], 1);
    expect(body['allowed_updates'], ['message']);

    expect(await telegram.sendMessage(chatId: 10, text: 'Ответ'), 77);
    final message = jsonDecode(requests.last.body) as Map<String, Object?>;
    expect(message['chat_id'], 10);
    expect(message['text'], 'Ответ');
    telegram.close(force: true);
  });

  test('ошибки Bot API: код, описание и retry_after', () async {
    failWith = 401;
    await expectLater(
      client().getMe(),
      throwsA(
        isA<TelegramException>()
            .having((e) => e.code, 'code', 401)
            .having((e) => e.isUnauthorized, 'unauthorized', isTrue),
      ),
    );
    failWith = 429;
    await expectLater(
      client().sendMessage(chatId: 10, text: 'Ответ'),
      throwsA(
        isA<TelegramException>()
            .having((e) => e.code, 'code', 429)
            .having(
              (e) => e.retryAfter,
              'retryAfter',
              const Duration(seconds: 7),
            ),
      ),
    );
  });

  test('длинный текст делится по строкам и не рвёт суррогат', () {
    expect(splitTelegramText('коротко'), ['коротко']);
    final text = '${'а' * 50}\n${'б' * 50}';
    final parts = splitTelegramText(text, limit: 60);
    expect(parts.length, 2);
    expect(parts.first, 'а' * 50);
    expect(parts.last, 'б' * 50);
    final emoji = '😀' * 10;
    final split = splitTelegramText(emoji, limit: 11);
    expect(split.join(), emoji);
    for (final part in split) {
      expect(part.length, lessThanOrEqualTo(12));
      expect(part.runes.length, greaterThan(0));
    }
  });
}
