import 'package:support/support.dart';
import 'package:test/test.dart';

import 'support/fake_telegram.dart';

SupportConfig _config({
  int perMinute = 10,
  int burst = 5,
  int maxMessage = 4000,
  int maxReply = 4000,
}) => SupportConfig(
  telegramTokenFile: 'unused',
  apiTokenFile: 'unused',
  messagesPerMinute: perMinute,
  messagesBurst: burst,
  maxMessageChars: maxMessage,
  maxReplyChars: maxReply,
);

void main() {
  late SupportStore store;
  late FakeTelegram telegram;
  late SupportBot bot;
  final at = DateTime.utc(2026, 12, 4, 10);

  setUp(() {
    store = SupportStore.inMemory();
    telegram = FakeTelegram();
    bot = SupportBot(
      store: store,
      telegram: telegram,
      config: _config(),
      clock: () => at,
    );
  });

  tearDown(() => store.close());

  test('опрос двигает смещение и принимает сообщение', () async {
    telegram.pendingUpdates.add(telegramMessage());
    expect(await bot.pollOnce(), 1);
    expect(telegram.requestedOffsets, [0]);
    expect(store.stateInt('last_update_id'), 2);
    final dialog = store.openDialog(10)!;
    expect(store.messages(dialog.id).single.text, contains('файл'));
    expect(telegram.sent.single.text, contains('передано оператору'));
    expect(store.summary(now: at).unreadMessages, 1);

    expect(await bot.pollOnce(), 0);
    expect(telegram.requestedOffsets, [0, 2]);
  });

  test('/start открывает обращение и присылает приветствие', () async {
    await bot.handleMessage(
      telegramMessage(text: '/start').cast<String, Object?>()['message']!
          as Map<String, Object?>,
    );
    expect(store.openDialog(10), isNotNull);
    expect(telegram.sent.single.text, contains('поддержка Backpeer'));
    expect(telegram.sent.single.text, contains('/close'));
  });

  test('обычные сообщения: подтверждение только на новом обращении', () async {
    Future<void> send(String text, int messageId) => bot.handleMessage(
      (telegramMessage(text: text, messageId: messageId)['message']! as Map)
          .cast<String, Object?>(),
    );
    await send('Первое', 1);
    await send('Второе', 2);
    final dialog = store.openDialog(10)!;
    expect(store.messages(dialog.id).length, 2);
    expect(telegram.sent.length, 1);
    expect(telegram.sent.single.text, contains('Спасибо'));
  });

  test('одинаковый telegram_message_id не дублируется', () async {
    final message = (telegramMessage()['message']! as Map)
        .cast<String, Object?>();
    await bot.handleMessage(message);
    await bot.handleMessage(message);
    final dialog = store.openDialog(10)!;
    expect(store.messages(dialog.id).length, 1);
    expect(store.dialog(dialog.id)!.unread, 1);
  });

  test('/close закрывает, следующее сообщение открывает новое', () async {
    await bot.handleMessage(
      (telegramMessage(text: 'Проблема')['message']! as Map)
          .cast<String, Object?>(),
    );
    final first = store.openDialog(10)!;
    await bot.handleMessage(
      (telegramMessage(text: '/close', messageId: 2)['message']! as Map)
          .cast<String, Object?>(),
    );
    expect(store.dialog(first.id)!.status, 'closed');
    expect(store.dialog(first.id)!.closedBy, 'telegram');
    expect(telegram.sent.last.text, contains('закрыто'));
    await bot.handleMessage(
      (telegramMessage(text: 'Ещё проблема', messageId: 3)['message']! as Map)
          .cast<String, Object?>(),
    );
    final second = store.openDialog(10)!;
    expect(second.id, isNot(first.id));
    expect(telegram.sent.last.text, contains('Спасибо'));
  });

  test('не текст — просьба написать словами', () async {
    await bot.handleMessage(
      (telegramMessage(text: null, photo: true)['message']! as Map)
          .cast<String, Object?>(),
    );
    expect(store.openDialog(10), isNull);
    expect(telegram.sent.single.text, contains('только текст'));
  });

  test('неизвестная команда и /help дают подсказку', () async {
    for (final command in ['/help', '/unknown']) {
      await bot.handleMessage(
        (telegramMessage(text: command)['message']! as Map)
            .cast<String, Object?>(),
      );
    }
    expect(telegram.sent.length, 2);
    expect(telegram.sent.first.text, contains('/close'));
  });

  test('сообщения ботов и группы игнорируются', () async {
    await bot.handleMessage(
      (telegramMessage(isBot: true)['message']! as Map).cast<String, Object?>(),
    );
    final group = telegramMessage()['message']! as Map;
    (group['chat']! as Map)['type'] = 'group';
    await bot.handleMessage(group.cast<String, Object?>());
    expect(store.openDialog(10), isNull);
    expect(telegram.sent, isEmpty);
  });

  test('предел частоты отбрасывает лишнее и предупреждает один раз', () async {
    final limited = SupportBot(
      store: store,
      telegram: telegram,
      config: _config(perMinute: 1, burst: 1),
      clock: () => at,
    );
    Future<void> send(String text, int id) => limited.handleMessage(
      (telegramMessage(text: text, messageId: id)['message']! as Map)
          .cast<String, Object?>(),
    );
    await send('1', 1);
    await send('2', 2);
    await Future<void>.delayed(Duration.zero);
    final dialog = store.openDialog(10)!;
    expect(store.messages(dialog.id).length, 1);
    expect(
      telegram.sent.map((m) => m.text).any((t) => t.contains('Слишком много')),
      isTrue,
    );
  });

  SupportUser clientUser() =>
      store.upsertUser(userId: 10, chatId: 10, firstName: 'Иван', at: at);

  test('ответ оператора уходит в Telegram и в историю', () async {
    clientUser();
    final dialog = store.ensureOpenDialog(10, at: at);
    final message = await bot.reply(
      dialog.id,
      '  Уточните время  ',
      operator: 'operator',
    );
    expect(message.direction, 'out');
    expect(message.operator, 'operator');
    expect(message.text, 'Уточните время');
    expect(telegram.sent.single.chatId, 10);
    expect(store.dialog(dialog.id)!.lastMessage!.direction, 'out');
  });

  test('ответ в закрытое обращение и пустой текст — ошибка', () async {
    clientUser();
    final dialog = store.ensureOpenDialog(10, at: at);
    expect(
      () => bot.reply(dialog.id, '   ', operator: 'operator'),
      throwsA(isA<SupportConflict>()),
    );
    store.closeDialog(dialog.id, operator: 'operator', at: at);
    expect(
      () => bot.reply(dialog.id, 'Поздно', operator: 'operator'),
      throwsA(isA<SupportConflict>()),
    );
    expect(
      () => bot.reply(999, 'Нет обращения', operator: 'operator'),
      throwsA(isA<SupportConflict>()),
    );
    expect(telegram.sent, isEmpty);
  });

  test('если Telegram не принял ответ, в истории его нет', () async {
    clientUser();
    final dialog = store.ensureOpenDialog(10, at: at);
    telegram.sendError = const TelegramException('Bad Request', code: 400);
    expect(
      () => bot.reply(dialog.id, 'Текст', operator: 'operator'),
      throwsA(isA<TelegramException>()),
    );
    expect(store.messages(dialog.id), isEmpty);
  });

  test('длинное сообщение обрезается, пометка остаётся', () async {
    final small = SupportBot(
      store: store,
      telegram: telegram,
      config: _config(maxMessage: 100),
      clock: () => at,
    );
    await small.handleMessage(
      (telegramMessage(text: List.filled(200, 'а').join())['message']! as Map)
          .cast<String, Object?>(),
    );
    final dialog = store.openDialog(10)!;
    final text = store.messages(dialog.id).single.text;
    expect(text.length, 100);
    expect(text, endsWith('…'));
  });
}
