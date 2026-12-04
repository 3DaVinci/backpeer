import 'dart:io';

import 'package:core/core.dart' show restrictToOwner;
import 'package:sqlite3/sqlite3.dart';

/// Ошибка состояния обращения: закрыто, уже открыто, не найдено.
final class SupportConflict implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'SupportConflict: $message';
}

/// Участник переписки в Telegram.
final class SupportUser {
  const new({
    required this.userId,
    required this.chatId,
    required this.username,
    required this.firstName,
    required this.lastName,
    required this.createdAt,
    required this.lastSeenAt,
  });

  final int userId;

  /// Чат для ответа: у приватного чата совпадает с `userId`, но хранится
  /// отдельно — Telegram может прислать сообщение из другого чата.
  final int chatId;
  final String? username;
  final String firstName;
  final String lastName;
  final DateTime createdAt;
  final DateTime lastSeenAt;

  String get displayName {
    final name = '$firstName $lastName'.trim();
    if (name.isNotEmpty) return name;
    if (username != null && username!.isNotEmpty) return '@$username';
    return 'Telegram $userId';
  }

  Map<String, Object?> toJson() => {
    'userId': userId,
    'chatId': chatId,
    'username': username,
    'firstName': firstName,
    'lastName': lastName,
    'name': displayName,
  };
}

/// Сообщение в обращении: от клиента, от оператора или заметка.
final class SupportMessage {
  const new({
    required this.id,
    required this.dialogId,
    required this.direction,
    required this.text,
    required this.at,
    required this.operator,
    required this.telegramMessageId,
  });

  final int id;
  final int dialogId;

  /// `in` — от клиента, `out` — ответ оператора, `note` — заметка.
  final String direction;
  final String text;
  final DateTime at;
  final String? operator;
  final int? telegramMessageId;

  Map<String, Object?> toJson() => {
    'id': id,
    'direction': direction,
    'text': text,
    'at': at.toUtc().toIso8601String(),
    'operator': operator,
    'telegramMessageId': telegramMessageId,
  };
}

/// Обращение клиента: одно открытое на чат, закрытые остаются историей.
final class SupportDialog {
  const new({
    required this.id,
    required this.user,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.lastMessageAt,
    required this.unread,
    required this.closedAt,
    required this.closedBy,
    this.lastMessage,
    this.messages,
  });

  final int id;
  final SupportUser user;

  /// `open` или `closed`.
  final String status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime lastMessageAt;

  /// Сколько сообщений клиента оператор ещё не прочитал.
  final int unread;
  final DateTime? closedAt;
  final String? closedBy;
  final SupportMessage? lastMessage;

  /// Все сообщения — только в ответе на деталь обращения.
  final List<SupportMessage>? messages;

  bool get isOpen => status == 'open';

  Map<String, Object?> toJson({bool withMessages = false}) => {
    'id': id,
    'status': status,
    'user': user.toJson(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'lastMessageAt': lastMessageAt.toUtc().toIso8601String(),
    'unread': unread,
    'closedAt': closedAt?.toUtc().toIso8601String(),
    'closedBy': closedBy,
    'lastMessage': lastMessage?.toJson(),
    if (withMessages)
      'messages': [
        for (final message in messages ?? const <SupportMessage>[])
          message.toJson(),
      ],
  };
}

/// Страница списка обращений.
final class SupportDialogPage {
  const new({
    required this.items,
    required this.total,
    required this.limit,
    required this.offset,
  });

  final List<SupportDialog> items;
  final int total;
  final int limit;
  final int offset;

  Map<String, Object?> toJson() => {
    'items': [for (final dialog in items) dialog.toJson()],
    'total': total,
    'limit': limit,
    'offset': offset,
  };
}

/// Числа для значка в панели.
final class SupportSummary {
  const new({
    required this.openDialogs,
    required this.unreadDialogs,
    required this.unreadMessages,
    required this.closed24h,
    required this.inbound24h,
    required this.outbound24h,
    required this.oldestWaitingAt,
  });

  final int openDialogs;
  final int unreadDialogs;
  final int unreadMessages;
  final int closed24h;
  final int inbound24h;
  final int outbound24h;
  final DateTime? oldestWaitingAt;

  Map<String, Object?> toJson() => {
    'openDialogs': openDialogs,
    'unreadDialogs': unreadDialogs,
    'unreadMessages': unreadMessages,
    'closed24h': closed24h,
    'inbound24h': inbound24h,
    'outbound24h': outbound24h,
    'oldestWaitingAt': oldestWaitingAt?.toUtc().toIso8601String(),
  };
}

/// Хранилище службы поддержки: SQLite рядом со службой, а не база
/// координатора. Панель оператора не получает доступа к этому файлу — она
/// ходит в API поддержки.
final class SupportStore {
  new _(this._db) {
    _migrate(_db);
  }

  /// Открывает или создаёт базу (права 0600) и применяет схему. База новее
  /// программы — [StateError].
  factory open(String path) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    if (!file.existsSync()) file.createSync();
    // База содержит переписку: доступ только владельцу, в том числе если
    // файл создали раньше с широкими правами.
    if (!Platform.isWindows) restrictToOwner(path);
    return SupportStore._(sqlite3.open(path));
  }

  /// База в памяти — для тестов.
  factory inMemory() => SupportStore._(sqlite3.openInMemory());

  final Database _db;

  /// Схема и миграции. Версия хранится в `PRAGMA user_version`.
  static void _migrate(Database db) {
    db
      ..execute('PRAGMA journal_mode = WAL')
      ..execute('PRAGMA busy_timeout = 5000')
      ..execute('PRAGMA synchronous = FULL')
      ..execute('PRAGMA foreign_keys = ON');
    final version =
        db.select('PRAGMA user_version').single.values.first! as int;
    if (version > 1) {
      throw StateError('база поддержки новее программы (схема $version)');
    }
    if (version == 0) {
      db.execute('''
        BEGIN IMMEDIATE;
        CREATE TABLE users (
          user_id INTEGER PRIMARY KEY,
          chat_id INTEGER NOT NULL,
          username TEXT,
          first_name TEXT NOT NULL DEFAULT '',
          last_name TEXT NOT NULL DEFAULT '',
          created_at INTEGER NOT NULL,
          last_seen_at INTEGER NOT NULL
        );
        CREATE TABLE dialogs (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          user_id INTEGER NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
          status TEXT NOT NULL CHECK (status IN ('open', 'closed')),
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          last_message_at INTEGER NOT NULL,
          unread INTEGER NOT NULL DEFAULT 0,
          closed_at INTEGER,
          closed_by TEXT
        );
        CREATE UNIQUE INDEX dialogs_one_open
          ON dialogs(user_id) WHERE status = 'open';
        CREATE INDEX dialogs_status
          ON dialogs(status, last_message_at DESC);
        CREATE TABLE messages (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          dialog_id INTEGER NOT NULL
            REFERENCES dialogs(id) ON DELETE CASCADE,
          direction TEXT NOT NULL CHECK (direction IN ('in', 'out', 'note')),
          text TEXT NOT NULL,
          at INTEGER NOT NULL,
          operator TEXT,
          telegram_message_id INTEGER
        );
        CREATE INDEX messages_dialog ON messages(dialog_id, id);
        CREATE UNIQUE INDEX messages_telegram
          ON messages(dialog_id, telegram_message_id)
          WHERE direction = 'in' AND telegram_message_id IS NOT NULL;
        CREATE TABLE state (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        );
        PRAGMA user_version = 1;
        COMMIT;
      ''');
    }
  }

  /// Создаёт пользователя или обновляет имя и время последнего сообщения.
  SupportUser upsertUser({
    required int userId,
    required int chatId,
    String? username,
    String firstName = '',
    String lastName = '',
    DateTime? at,
  }) {
    final now = (at ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    _db.execute(
      '''
      INSERT INTO users
        (user_id, chat_id, username, first_name, last_name, created_at, last_seen_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(user_id) DO UPDATE SET
        chat_id = excluded.chat_id,
        username = excluded.username,
        first_name = excluded.first_name,
        last_name = excluded.last_name,
        last_seen_at = excluded.last_seen_at
      ''',
      [userId, chatId, username, firstName, lastName, now, now],
    );
    return user(userId)!;
  }

  SupportUser? user(int userId) {
    final rows = _db.select('SELECT * FROM users WHERE user_id = ?', [userId]);
    return rows.isEmpty ? null : _user(rows.single);
  }

  /// Открытое обращение пользователя, если есть.
  SupportDialog? openDialog(int userId) =>
      _dialogWhere("d.user_id = ? AND d.status = 'open'", [userId]);

  /// Открытое обращение или новое, если открытого нет.
  SupportDialog ensureOpenDialog(int userId, {DateTime? at}) {
    final existing = openDialog(userId);
    if (existing != null) return existing;
    final now = (at ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    try {
      _db.execute(
        '''
        INSERT INTO dialogs
          (user_id, status, created_at, updated_at, last_message_at, unread)
        VALUES (?, 'open', ?, ?, ?, 0)
        ''',
        [userId, now, now, now],
      );
    } on SqliteException catch (e) {
      // Параллельный обработчик уже открыл обращение — гонка уникального
      // индекса, а не ошибка.
      if (!e.message.contains('UNIQUE')) rethrow;
    }
    final opened = openDialog(userId);
    if (opened == null) {
      throw const SupportConflict('не удалось открыть обращение');
    }
    return opened;
  }

  /// Обращение по номеру.
  SupportDialog? dialog(int id) => _dialogWhere('d.id = ?', [id]);

  /// Обращение с сообщениями для панели.
  SupportDialog? dialogWithMessages(int id, {int limit = 1000}) {
    final found = dialog(id);
    if (found == null) return null;
    return SupportDialog(
      id: found.id,
      user: found.user,
      status: found.status,
      createdAt: found.createdAt,
      updatedAt: found.updatedAt,
      lastMessageAt: found.lastMessageAt,
      unread: found.unread,
      closedAt: found.closedAt,
      closedBy: found.closedBy,
      lastMessage: found.lastMessage,
      messages: messages(id, limit: limit),
    );
  }

  /// Сообщения обращения по возрастанию номера.
  List<SupportMessage> messages(int dialogId, {int limit = 1000}) {
    final rows = _db.select(
      '''
      SELECT * FROM (
        SELECT * FROM messages WHERE dialog_id = ?
        ORDER BY id DESC LIMIT ?
      ) ORDER BY id ASC
      ''',
      [dialogId, limit],
    );
    return [for (final row in rows) _message(row)];
  }

  /// Список обращений для панели: поиск по имени, @username и тексту.
  SupportDialogPage listDialogs({
    String status = 'open',
    String query = '',
    int limit = 50,
    int offset = 0,
  }) {
    final where = StringBuffer();
    final args = <Object?>[];
    if (status != 'all') {
      where.write(' AND d.status = ?');
      args.add(status);
    }
    // Поиск по @username не должен требовать точного '@' в поле.
    final search = query.trim().replaceFirst(RegExp('^@'), '');
    if (search.isNotEmpty) {
      final like = '%$search%';
      where.write('''
        AND (
          u.username LIKE ? OR u.first_name LIKE ? OR u.last_name LIKE ?
          OR EXISTS (
            SELECT 1 FROM messages q
            WHERE q.dialog_id = d.id AND q.text LIKE ?
          )
        )
      ''');
      args.addAll([like, like, like, like]);
    }
    final total =
        _db
                .select(
                  'SELECT count(*) AS c FROM dialogs d '
                  'JOIN users u ON u.user_id = d.user_id '
                  'WHERE 1 = 1$where',
                  args,
                )
                .single['c']
            as int;
    final rows = _db.select(
      '''
      SELECT d.*, u.chat_id, u.username, u.first_name, u.last_name,
             u.created_at AS user_created_at, u.last_seen_at,
             m.id AS last_message_id, m.direction AS last_direction,
             m.text AS last_text, m.at AS last_at,
             m.operator AS last_operator,
             m.telegram_message_id AS last_tg_id
      FROM dialogs d
      JOIN users u ON u.user_id = d.user_id
      LEFT JOIN messages m ON m.id = (
        SELECT id FROM messages WHERE dialog_id = d.id ORDER BY id DESC LIMIT 1
      )
      WHERE 1 = 1$where
      ORDER BY d.last_message_at DESC, d.id DESC
      LIMIT ? OFFSET ?
      ''',
      [...args, limit, offset],
    );
    return SupportDialogPage(
      items: [for (final row in rows) _dialogFromJoin(row)],
      total: total,
      limit: limit,
      offset: offset,
    );
  }

  /// Добавляет сообщение клиента. Повтор с тем же `telegramMessageId`
  /// (перезапуск после сбоя) не создаёт второе сообщение и не увеличивает
  /// счётчик непрочитанных.
  SupportMessage addInbound({
    required int dialogId,
    required String text,
    required DateTime at,
    int? telegramMessageId,
  }) {
    if (telegramMessageId != null) {
      final existing = _db.select(
        '''
        SELECT * FROM messages
        WHERE dialog_id = ? AND direction = 'in'
          AND telegram_message_id = ?
        ''',
        [dialogId, telegramMessageId],
      );
      if (existing.isNotEmpty) return _message(existing.single);
    }
    final ms = at.toUtc().millisecondsSinceEpoch;
    _db.execute('BEGIN IMMEDIATE');
    final int id;
    try {
      _db.execute(
        '''
        INSERT INTO messages
          (dialog_id, direction, text, at, telegram_message_id)
        VALUES (?, 'in', ?, ?, ?)
        ''',
        [dialogId, text, ms, telegramMessageId],
      );
      id = _db.lastInsertRowId;
      _db.execute(
        '''
        UPDATE dialogs SET
          last_message_at = ?, updated_at = ?, unread = unread + 1
        WHERE id = ?
        ''',
        [ms, ms, dialogId],
      );
      // Тело транзакции и COMMIT разделены try/catch: каскад затруднил бы
      // откат.
      // ignore: cascade_invocations
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
    return SupportMessage(
      id: id,
      dialogId: dialogId,
      direction: 'in',
      text: text,
      at: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
      operator: null,
      telegramMessageId: telegramMessageId,
    );
  }

  /// Добавляет ответ оператора после успешной отправки в Telegram.
  SupportMessage addOutbound({
    required int dialogId,
    required String text,
    required String operator,
    required DateTime at,
    int? telegramMessageId,
  }) {
    final ms = at.toUtc().millisecondsSinceEpoch;
    _db.execute('BEGIN IMMEDIATE');
    final int id;
    try {
      _db.execute(
        '''
        INSERT INTO messages
          (dialog_id, direction, text, at, operator, telegram_message_id)
        VALUES (?, 'out', ?, ?, ?, ?)
        ''',
        [dialogId, text, ms, operator, telegramMessageId],
      );
      id = _db.lastInsertRowId;
      _db.execute(
        'UPDATE dialogs SET last_message_at = ?, updated_at = ? WHERE id = ?',
        [ms, ms, dialogId],
      );
      // Тело транзакции и COMMIT разделены try/catch: каскад затруднил бы
      // откат.
      // ignore: cascade_invocations
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
    return SupportMessage(
      id: id,
      dialogId: dialogId,
      direction: 'out',
      text: text,
      at: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
      operator: operator,
      telegramMessageId: telegramMessageId,
    );
  }

  /// Отмечает все сообщения обращения прочитанными оператором.
  bool markRead(int dialogId) {
    _db.execute('UPDATE dialogs SET unread = 0 WHERE id = ? AND unread > 0', [
      dialogId,
    ]);
    return _db.updatedRows > 0;
  }

  /// Закрывает открытое обращение.
  bool closeDialog(int dialogId, {required String operator, DateTime? at}) {
    final ms = (at ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    _db.execute(
      '''
      UPDATE dialogs SET
        status = 'closed', closed_at = ?, closed_by = ?, updated_at = ?
      WHERE id = ? AND status = 'open'
      ''',
      [ms, operator, ms, dialogId],
    );
    return _db.updatedRows > 0;
  }

  /// Открывает закрытое обращение. Второе открытое обращение у
  /// пользователя запрещено уникальным индексом.
  bool reopenDialog(int dialogId, {required String operator, DateTime? at}) {
    final ms = (at ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final dialog = this.dialog(dialogId);
    if (dialog == null) throw const SupportConflict('обращение не найдено');
    if (dialog.status == 'open') return true;
    final open = openDialog(dialog.user.userId);
    if (open != null && open.id != dialogId) {
      throw const SupportConflict(
        'у этого пользователя уже есть открытое обращение',
      );
    }
    try {
      _db.execute(
        '''
        UPDATE dialogs SET
          status = 'open', closed_at = NULL, closed_by = NULL, updated_at = ?
        WHERE id = ?
        ''',
        [ms, dialogId],
      );
    } on SqliteException catch (e) {
      if (e.message.contains('UNIQUE')) {
        throw const SupportConflict(
          'у этого пользователя уже есть открытое обращение',
        );
      }
      rethrow;
    }
    return _db.updatedRows > 0;
  }

  /// Сводка для панели.
  SupportSummary summary({DateTime? now}) {
    final at = (now ?? DateTime.now()).toUtc();
    final dayAgo = at
        .subtract(const Duration(hours: 24))
        .millisecondsSinceEpoch;
    final row = _db
        .select(
          '''
      SELECT
        (SELECT count(*) FROM dialogs WHERE status = 'open') AS open_dialogs,
        (SELECT count(*) FROM dialogs WHERE status = 'open' AND unread > 0)
          AS unread_dialogs,
        (SELECT coalesce(sum(unread), 0) FROM dialogs WHERE status = 'open')
          AS unread_messages,
        (SELECT count(*) FROM dialogs
          WHERE status = 'closed' AND closed_at >= ?) AS closed_24h,
        (SELECT count(*) FROM messages
          WHERE direction = 'in' AND at >= ?) AS inbound_24h,
        (SELECT count(*) FROM messages
          WHERE direction = 'out' AND at >= ?) AS outbound_24h,
        (SELECT min(created_at) FROM dialogs WHERE status = 'open')
          AS oldest_waiting
      ''',
          [dayAgo, dayAgo, dayAgo],
        )
        .single;
    final oldest = row['oldest_waiting'] as int?;
    return SupportSummary(
      openDialogs: row['open_dialogs'] as int,
      unreadDialogs: row['unread_dialogs'] as int,
      unreadMessages: row['unread_messages'] as int,
      closed24h: row['closed_24h'] as int,
      inbound24h: row['inbound_24h'] as int,
      outbound24h: row['outbound_24h'] as int,
      oldestWaitingAt: oldest == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(oldest, isUtc: true),
    );
  }

  /// Удаляет закрытые обращения старше [retention] и пользователей без
  /// обращений. Возвращает число удалённых обращений.
  int prune({required Duration retention, DateTime? now}) {
    final cutoff = (now ?? DateTime.now())
        .toUtc()
        .subtract(retention)
        .millisecondsSinceEpoch;
    _db.execute('BEGIN IMMEDIATE');
    final int removed;
    try {
      _db.execute(
        "DELETE FROM dialogs WHERE status = 'closed' AND closed_at < ?",
        [cutoff],
      );
      removed = _db.updatedRows;
      _db.execute(
        'DELETE FROM users WHERE user_id NOT IN '
        '(SELECT DISTINCT user_id FROM dialogs)',
      );
      // Тело транзакции и COMMIT разделены try/catch: каскад затруднил бы
      // откат.
      // ignore: cascade_invocations
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
    return removed;
  }

  String? state(String key) {
    final rows = _db.select('SELECT value FROM state WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.single['value'] as String;
  }

  int? stateInt(String key) => int.tryParse(state(key) ?? '');

  void setState(String key, String value) => _db.execute(
    'INSERT INTO state (key, value) VALUES (?, ?) '
    'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
    [key, value],
  );

  void close() => _db.close();

  SupportDialog? _dialogWhere(String where, List<Object?> args) {
    final rows = _db.select('''
      SELECT d.*, u.chat_id, u.username, u.first_name, u.last_name,
             u.created_at AS user_created_at, u.last_seen_at,
             m.id AS last_message_id, m.direction AS last_direction,
             m.text AS last_text, m.at AS last_at,
             m.operator AS last_operator,
             m.telegram_message_id AS last_tg_id
      FROM dialogs d
      JOIN users u ON u.user_id = d.user_id
      LEFT JOIN messages m ON m.id = (
        SELECT id FROM messages WHERE dialog_id = d.id ORDER BY id DESC LIMIT 1
      )
      WHERE $where
      LIMIT 1
      ''', args);
    return rows.isEmpty ? null : _dialogFromJoin(rows.single);
  }

  SupportDialog _dialogFromJoin(Row row) {
    final userId = row['user_id'] as int;
    return SupportDialog(
      id: row['id'] as int,
      user: SupportUser(
        userId: userId,
        chatId: row['chat_id'] as int,
        username: row['username'] as String?,
        firstName: row['first_name'] as String? ?? '',
        lastName: row['last_name'] as String? ?? '',
        createdAt: _time(row['user_created_at']),
        lastSeenAt: _time(row['last_seen_at']),
      ),
      status: row['status'] as String,
      createdAt: _time(row['created_at']),
      updatedAt: _time(row['updated_at']),
      lastMessageAt: _time(row['last_message_at']),
      unread: row['unread'] as int,
      closedAt: _timeOrNull(row['closed_at']),
      closedBy: row['closed_by'] as String?,
      lastMessage: row['last_message_id'] == null
          ? null
          : SupportMessage(
              id: row['last_message_id'] as int,
              dialogId: row['id'] as int,
              direction: row['last_direction'] as String,
              text: row['last_text'] as String,
              at: _time(row['last_at']),
              operator: row['last_operator'] as String?,
              telegramMessageId: row['last_tg_id'] as int?,
            ),
    );
  }

  SupportUser _user(Row row) => SupportUser(
    userId: row['user_id'] as int,
    chatId: row['chat_id'] as int,
    username: row['username'] as String?,
    firstName: row['first_name'] as String? ?? '',
    lastName: row['last_name'] as String? ?? '',
    createdAt: _time(row['created_at']),
    lastSeenAt: _time(row['last_seen_at']),
  );

  SupportMessage _message(Row row) => SupportMessage(
    id: row['id'] as int,
    dialogId: row['dialog_id'] as int,
    direction: row['direction'] as String,
    text: row['text'] as String,
    at: _time(row['at']),
    operator: row['operator'] as String?,
    telegramMessageId: row['telegram_message_id'] as int?,
  );

  static DateTime _time(Object? value) =>
      DateTime.fromMillisecondsSinceEpoch(value! as int, isUtc: true);

  static DateTime? _timeOrNull(Object? value) => value == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(value as int, isUtc: true);
}
