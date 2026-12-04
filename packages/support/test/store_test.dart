import 'package:support/support.dart';
import 'package:test/test.dart';

void main() {
  late SupportStore store;
  final at = DateTime.utc(2026, 12, 4, 10);

  setUp(() => store = SupportStore.inMemory());
  tearDown(() => store.close());

  SupportUser user() => store.upsertUser(
    userId: 10,
    chatId: 10,
    username: 'client',
    firstName: 'Иван',
    lastName: 'Петров',
    at: at,
  );

  test('пользователь, обращение, сообщения и непрочитанные', () {
    final client = user();
    expect(client.displayName, 'Иван Петров');
    expect(store.openDialog(10), isNull);
    final dialog = store.ensureOpenDialog(10, at: at);
    expect(dialog.status, 'open');
    expect(store.ensureOpenDialog(10, at: at).id, dialog.id);

    final first = store.addInbound(
      dialogId: dialog.id,
      text: 'Не восстанавливается файл',
      at: at,
      telegramMessageId: 100,
    );
    expect(first.direction, 'in');
    // Повтор того же сообщения после сбоя не дублируется.
    expect(
      store
          .addInbound(
            dialogId: dialog.id,
            text: 'Не восстанавливается файл',
            at: at.add(const Duration(seconds: 1)),
            telegramMessageId: 100,
          )
          .id,
      first.id,
    );
    expect(store.dialog(dialog.id)!.unread, 1);
    final out = store.addOutbound(
      dialogId: dialog.id,
      text: 'Здравствуйте, уточните время',
      operator: 'operator',
      at: at.add(const Duration(minutes: 1)),
    );
    expect(out.direction, 'out');
    expect(store.dialog(dialog.id)!.unread, 1);
    expect(store.markRead(dialog.id), isTrue);
    expect(store.dialog(dialog.id)!.unread, 0);

    final full = store.dialogWithMessages(dialog.id)!;
    expect(full.messages!.length, 2);
    expect(full.lastMessage!.direction, 'out');
  });

  test('список, поиск и сводка', () {
    final dialog = store.ensureOpenDialog(user().userId, at: at);
    store.addInbound(
      dialogId: dialog.id,
      text: 'Ошибка синхронизации',
      at: at,
      telegramMessageId: 1,
    );
    final page = store.listDialogs(query: 'синхрон');
    expect(page.total, 1);
    expect(page.items.single.user.username, 'client');
    expect(page.items.single.lastMessage!.text, contains('синхрон'));
    expect(store.listDialogs(query: 'нет такого').total, 0);
    expect(store.listDialogs(query: '@client').total, 1);
    final summary = store.summary(now: at);
    expect(summary.openDialogs, 1);
    expect(summary.unreadDialogs, 1);
    expect(summary.unreadMessages, 1);
    expect(summary.inbound24h, 1);
    expect(summary.oldestWaitingAt, at);
  });

  test('закрытие, повторное открытие и второе открытое', () {
    final first = store.ensureOpenDialog(user().userId, at: at);
    expect(store.closeDialog(first.id, operator: 'operator', at: at), isTrue);
    expect(store.dialog(first.id)!.status, 'closed');
    expect(store.closeDialog(first.id, operator: 'operator', at: at), isFalse);
    final second = store.ensureOpenDialog(10, at: at);
    expect(second.id, isNot(first.id));
    expect(
      () => store.reopenDialog(first.id, operator: 'operator', at: at),
      throwsA(isA<SupportConflict>()),
    );
    expect(store.reopenDialog(second.id, operator: 'operator', at: at), isTrue);
    expect(store.openDialog(10)!.id, second.id);
  });

  test('старые закрытые обращения удаляются вместе с пользователем', () {
    final dialog = store.ensureOpenDialog(user().userId, at: at);
    store.addInbound(
      dialogId: dialog.id,
      text: 'старое',
      at: at,
      telegramMessageId: 1,
    );
    // Сначала закрываем обращение, затем убираем старое.
    // ignore: cascade_invocations
    store.closeDialog(dialog.id, operator: 'operator', at: at);
    expect(
      store.prune(
        retention: const Duration(days: 30),
        now: at.add(const Duration(days: 40)),
      ),
      1,
    );
    expect(store.dialog(dialog.id), isNull);
    expect(store.user(10), isNull);
  });

  test('состояние опроса хранится между перезапусками', () {
    store.setState('last_update_id', '42');
    expect(store.stateInt('last_update_id'), 42);
    expect(store.stateInt('нет'), isNull);
  });
}
