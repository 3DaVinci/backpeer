import 'dart:async';

import 'package:core/core.dart' show RateLimiter;
import 'package:logging/logging.dart';

import 'package:support/src/config.dart';
import 'package:support/src/log.dart';
import 'package:support/src/store.dart';
import 'package:support/src/telegram.dart';

/// Логика Telegram-бота поддержки: принимает сообщения, складывает их в
/// обращения и отправляет ответы оператора.
///
/// Бот не хранит состояние диалога в памяти: источник правды — SQLite.
/// Поэтому перезапуск службы не теряет обращения и не сбрасывает
/// `getUpdates`: смещение хранится в таблице `state`.
final class SupportBot {
  new({
    required this.store,
    required this.telegram,
    required this.config,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _limiter = RateLimiter(
      perSecond: config.messagesPerMinute / 60,
      burst: config.messagesBurst,
      clock: _clock,
    );
  }

  static const _lastUpdateKey = 'last_update_id';
  static const _botUsernameKey = 'bot_username';

  final SupportStore store;
  final TelegramGateway telegram;
  final SupportConfig config;
  final DateTime Function() _clock;

  late final RateLimiter _limiter;
  final _rateWarned = <int, DateTime>{};
  final _log = Logger('support.bot');

  /// Забирает пачку обновлений и обрабатывает её. Возвращает число
  /// обновлений; смещение двигается после каждого, даже если ответ
  /// пользователю не удалось отправить.
  Future<int> pollOnce() async {
    final offset = store.stateInt(_lastUpdateKey) ?? 0;
    final updates = await telegram.getUpdates(
      offset: offset,
      timeout: config.pollTimeout,
    );
    for (final update in updates) {
      final id = update['update_id'];
      if (id is! int) continue;
      try {
        await handleUpdate(update);
      } on Object catch (e, stack) {
        _log.warning(
          LogEvent('update_failed', {'error': e.runtimeType.toString()}),
          e,
          stack,
        );
      }
      store.setState(_lastUpdateKey, '${id + 1}');
    }
    return updates.length;
  }

  /// Запоминает имя бота для панели и `support check`.
  void rememberBot(TelegramBotInfo info) {
    if (info.username != null && info.username!.isNotEmpty) {
      store.setState(_botUsernameKey, info.username!);
    }
  }

  String? get botUsername => store.state(_botUsernameKey);

  Future<void> handleUpdate(Map<String, Object?> update) async {
    final raw = update['message'];
    if (raw is! Map) return;
    await handleMessage(Map<String, Object?>.from(raw));
  }

  Future<void> handleMessage(Map<String, Object?> message) async {
    final chat = message['chat'];
    final from = message['from'];
    if (chat is! Map || from is! Map) return;
    if (chat['type'] != 'private') return;
    if (from['is_bot'] == true) return;
    final userId = from['id'];
    final chatId = chat['id'];
    if (userId is! int || chatId is! int) return;

    final user = store.upsertUser(
      userId: userId,
      chatId: chatId,
      username: from['username'] is String ? from['username']! as String : null,
      firstName: from['first_name'] is String
          ? from['first_name']! as String
          : '',
      lastName: from['last_name'] is String ? from['last_name']! as String : '',
      at: _clock(),
    );

    final messageId = message['message_id'];
    final text = message['text'];
    if (text is! String) {
      if (_hasAttachment(message)) {
        if (_allow(user)) {
          await _safeSend(
            user.chatId,
            'Принимаю только текст: опишите проблему сообщением, а файлы и '
            'фотографии пока не нужны.',
          );
        }
      }
      return;
    }

    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    if (trimmed.startsWith('/')) {
      final match = RegExp(r'^/([A-Za-z0-9_]+)(?:@\S+)?(?:\s+([\s\S]*))?$')
          .firstMatch(trimmed);
      if (match != null) {
        await _command(
          user: user,
          command: match.group(1)!.toLowerCase(),
          argument: match.group(2)?.trim() ?? '',
        );
        return;
      }
    }

    if (!_allow(user)) return;
    final existing = store.openDialog(user.userId);
    final dialog =
        existing ?? store.ensureOpenDialog(user.userId, at: _clock());
    final normalized = _normalize(trimmed, config.maxMessageChars);
    store.addInbound(
      dialogId: dialog.id,
      text: normalized,
      at: _clock(),
      telegramMessageId: messageId is int ? messageId : null,
    );
    _log.info(
      LogEvent('message_in', {
        'dialog_id': dialog.id,
        'user_id': user.userId,
        'chars': normalized.length,
      }),
    );
    if (existing == null) {
      await _safeSend(
        user.chatId,
        'Спасибо, сообщение передано оператору поддержки. '
        'Ответ придёт в этот чат.',
      );
    }
  }

  Future<void> _command({
    required SupportUser user,
    required String command,
    required String argument,
  }) async {
    if (!_allow(user)) return;
    switch (command) {
      case 'start':
        store.ensureOpenDialog(user.userId, at: _clock());
        await _safeSend(user.chatId, config.welcome);
        return;
      case 'help':
        await _safeSend(user.chatId, defaultSupportHelp);
        return;
      case 'close':
        final open = store.openDialog(user.userId);
        if (open == null) {
          await _safeSend(user.chatId, 'Открытого обращения нет.');
          return;
        }
        store.closeDialog(open.id, operator: 'telegram', at: _clock());
        _log.info(
          LogEvent('dialog_closed_by_user', {
            'dialog_id': open.id,
            'user_id': user.userId,
          }),
        );
        await _safeSend(
          user.chatId,
          'Обращение закрыто. Если проблема осталась, просто напишите '
          'новое сообщение — откроется новое обращение.',
        );
        return;
      default:
        await _safeSend(user.chatId, defaultSupportHelp);
        return;
    }
  }

  /// Ответ оператора: сначала отправка в Telegram, потом запись в базу.
  /// Если отправка не удалась, в истории не остаётся «ответа», которого
  /// клиент не видел; оператор повторит его из панели.
  Future<SupportMessage> reply(
    int dialogId,
    String text, {
    required String operator,
  }) async {
    final dialog = store.dialog(dialogId);
    if (dialog == null) throw const SupportConflict('обращение не найдено');
    if (!dialog.isOpen) throw const SupportConflict('обращение закрыто');
    final normalized = text.trim();
    if (normalized.isEmpty) {
      throw const SupportConflict('пустой ответ');
    }
    if (normalized.length > config.maxReplyChars) {
      throw SupportConflict('ответ длиннее ${config.maxReplyChars} символов');
    }
    final telegramId = await telegram.sendMessage(
      chatId: dialog.user.chatId,
      text: normalized,
    );
    final message = store.addOutbound(
      dialogId: dialogId,
      text: normalized,
      operator: operator,
      at: _clock(),
      telegramMessageId: telegramId,
    );
    _log.info(
      LogEvent('reply_sent', {
        'dialog_id': dialogId,
        'operator': operator,
        'chars': normalized.length,
      }),
    );
    return message;
  }

  /// Проверяет предел частоты сообщений пользователя и отправляет одно
  /// предупреждение в час, чтобы бот не молчал.
  bool _allow(SupportUser user) {
    final retry = _limiter.take('${user.userId}');
    if (retry == null) return true;
    final now = _clock();
    final last = _rateWarned[user.userId];
    if (last == null || now.difference(last) >= const Duration(hours: 1)) {
      _rateWarned[user.userId] = now;
      unawaited(
        _safeSend(
          user.chatId,
          'Слишком много сообщений подряд. Подождите немного и напишите '
          'ещё раз — предыдущие сообщения уже у оператора.',
        ),
      );
    }
    _pruneWarnings(now);
    return false;
  }

  void _pruneWarnings(DateTime now) {
    if (_rateWarned.length < 10000) return;
    _rateWarned.removeWhere(
      (_, at) => now.difference(at) >= const Duration(hours: 1),
    );
  }

  bool _hasAttachment(Map<String, Object?> message) => const [
    'photo',
    'document',
    'video',
    'audio',
    'voice',
    'video_note',
    'sticker',
    'animation',
    'location',
    'contact',
    'poll',
  ].any(message.containsKey);

  String _normalize(String text, int max) {
    if (text.length <= max) return text;
    var cut = max - 1;
    while (cut > 0 && _isHighSurrogate(text.codeUnitAt(cut - 1))) {
      cut--;
    }
    return '${text.substring(0, cut)}…';
  }

  Future<void> _safeSend(int chatId, String text) async {
    final parts = splitTelegramText(text, limit: config.maxMessageChars);
    for (final part in parts) {
      try {
        await telegram.sendMessage(chatId: chatId, text: part);
      } on TelegramException catch (e) {
        _log.warning(
          LogEvent('send_failed', {
            'chat_id': chatId,
            'code': e.code ?? 0,
            'error': e.message,
          }),
        );
        return;
      }
    }
  }
}

bool _isHighSurrogate(int code) => code >= 0xD800 && code <= 0xDBFF;
