import 'dart:convert';
import 'dart:io';

import 'package:support/support.dart';
import 'package:test/test.dart';

import 'support/fake_telegram.dart';

void main() {
  const token = 'abcdefghijklmnopqrstuvwxyz0123456789ABCDE';
  late SupportStore store;
  late FakeTelegram telegram;
  late SupportBot bot;
  late SupportApiServer server;
  late HttpClient client;
  final at = DateTime.utc(2026, 12, 4, 10);

  setUp(() async {
    store = SupportStore.inMemory();
    telegram = FakeTelegram();
    bot = SupportBot(
      store: store,
      telegram: telegram,
      config: const SupportConfig(
        telegramTokenFile: 'unused',
        apiTokenFile: 'unused',
      ),
      clock: () => at,
    );
    server = await SupportApiServer.start(
      config: const SupportConfig(
        telegramTokenFile: 'unused',
        apiTokenFile: 'unused',
        port: 0,
      ),
      store: store,
      bot: bot,
      apiToken: token,
      botStatus: () => {
        'username': 'backpeer_support',
        'lastPollAt': at.toIso8601String(),
        'lastError': null,
      },
      clock: () => at,
    );
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await server.close();
    store.close();
  });

  Future<({int status, Map<String, String> headers, String body})> send(
    String method,
    String path, {
    String? auth = 'Bearer $token',
    Map<String, String> headers = const {},
    String? body,
    String? contentType,
  }) async {
    final request = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:${server.port}$path'),
    );
    if (auth != null) request.headers.set('authorization', auth);
    headers.forEach(request.headers.set);
    if (body != null) {
      request.headers.contentType = contentType == null
          ? ContentType.json
          : ContentType.parse('$contentType; charset=utf-8');
      request.write(body);
    }
    final response = await request.close();
    final text = await utf8.decoder.bind(response).join();
    final map = <String, String>{};
    response.headers.forEach((name, values) => map[name] = values.join(', '));
    return (status: response.statusCode, headers: map, body: text);
  }

  Map<String, Object?> json(String body) =>
      jsonDecode(body) as Map<String, Object?>;

  test('health без токена, сводка — только с токеном', () async {
    final health = await send('GET', '/health', auth: null);
    expect(health.status, 200);
    expect(json(health.body)['status'], 'ok');
    expect((json(health.body)['bot']! as Map)['username'], 'backpeer_support');

    expect((await send('GET', '/api/v1/summary', auth: null)).status, 401);
    expect(
      (await send('GET', '/api/v1/summary', auth: 'Bearer wrong')).status,
      401,
    );
    final summary = await send('GET', '/api/v1/summary');
    expect(summary.status, 200);
    expect(json(summary.body)['openDialogs'], 0);
  });

  test('список и деталь обращения', () async {
    final clientUser = store.upsertUser(
      userId: 10,
      chatId: 10,
      username: 'client',
      firstName: 'Иван',
      at: at,
    );
    final dialog = store.ensureOpenDialog(clientUser.userId, at: at);
    store.addInbound(
      dialogId: dialog.id,
      text: 'Не работает восстановление',
      at: at,
      telegramMessageId: 1,
    );
    final list = await send('GET', '/api/v1/dialogs?status=open&query=восстан');
    expect(list.status, 200);
    final page = json(list.body);
    expect(page['total'], 1);
    final item = (page['items']! as List).single as Map;
    expect((item['user']! as Map)['username'], 'client');
    final detail = await send('GET', '/api/v1/dialogs/${dialog.id}');
    expect(detail.status, 200);
    expect((json(detail.body)['messages']! as List).length, 1);
    expect((await send('GET', '/api/v1/dialogs/999')).status, 404);
    expect((await send('GET', '/api/v1/dialogs/nope')).status, 400);
  });

  test('прочитано, ответ и смена состояния', () async {
    final clientUser = store.upsertUser(
      userId: 10,
      chatId: 10,
      username: 'client',
      at: at,
    );
    final dialog = store.ensureOpenDialog(clientUser.userId, at: at);
    store.addInbound(
      dialogId: dialog.id,
      text: 'Проблема',
      at: at,
      telegramMessageId: 1,
    );
    expect(store.dialog(dialog.id)!.unread, 1);
    final read = await send('POST', '/api/v1/dialogs/${dialog.id}/read');
    expect(read.status, 200);
    expect(store.dialog(dialog.id)!.unread, 0);

    final reply = await send(
      'POST',
      '/api/v1/dialogs/${dialog.id}/reply',
      headers: {'x-operator': 'operator'},
      body: jsonEncode({'text': 'Здравствуйте'}),
    );
    expect(reply.status, 201);
    expect((json(reply.body)['message']! as Map)['direction'], 'out');
    expect(telegram.sent.last.chatId, 10);
    expect(store.dialog(dialog.id)!.lastMessage!.text, 'Здравствуйте');

    final closed = await send(
      'POST',
      '/api/v1/dialogs/${dialog.id}/status',
      headers: {'x-operator': 'operator'},
      body: jsonEncode({'status': 'closed'}),
    );
    expect(closed.status, 200);
    expect(store.dialog(dialog.id)!.status, 'closed');
    final lateReply = await send(
      'POST',
      '/api/v1/dialogs/${dialog.id}/reply',
      body: jsonEncode({'text': 'Поздно'}),
    );
    expect(lateReply.status, 409);
    final reopened = await send(
      'POST',
      '/api/v1/dialogs/${dialog.id}/status',
      headers: {'x-operator': 'operator'},
      body: jsonEncode({'status': 'open'}),
    );
    expect(reopened.status, 200);
    expect(store.dialog(dialog.id)!.status, 'open');
  });

  test('проверки тела, токена и ошибок Telegram', () async {
    final clientUser = store.upsertUser(userId: 10, chatId: 10, at: at);
    final dialog = store.ensureOpenDialog(clientUser.userId, at: at);
    expect(
      (await send(
        'POST',
        '/api/v1/dialogs/${dialog.id}/reply',
        body: jsonEncode({'text': 'x'}),
        contentType: 'text/plain',
      )).status,
      415,
    );
    expect(
      (await send(
        'POST',
        '/api/v1/dialogs/${dialog.id}/reply',
        body: jsonEncode({'text': ''}),
      )).status,
      400,
    );
    expect(
      (await send(
        'POST',
        '/api/v1/dialogs/${dialog.id}/status',
        body: jsonEncode({'status': 'bad'}),
      )).status,
      400,
    );
    expect((await send('GET', '/api/v1/unknown')).status, 404);
    telegram.sendError = const TelegramException('Bad Request', code: 400);
    final failed = await send(
      'POST',
      '/api/v1/dialogs/${dialog.id}/reply',
      body: jsonEncode({'text': 'Текст'}),
    );
    expect(failed.status, 502);
    expect(store.messages(dialog.id), isEmpty);
  });
}
