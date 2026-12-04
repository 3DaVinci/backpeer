import 'package:support/support.dart';

/// Подставной Bot API для тестов: сообщения складываются в память.
final class FakeTelegram implements TelegramGateway {
  new({
    this.botInfo = const TelegramBotInfo(
      id: 1,
      username: 'backpeer_support',
      firstName: 'Backpeer',
    ),
  });

  TelegramBotInfo botInfo;
  TelegramException? getMeError;
  TelegramException? getUpdatesError;
  TelegramException? sendError;

  final sent = <({int chatId, String text})>[];
  final requestedOffsets = <int>[];
  final pendingUpdates = <Map<String, Object?>>[];

  @override
  Future<TelegramBotInfo> getMe() async {
    if (getMeError case final error?) throw error;
    return botInfo;
  }

  @override
  Future<List<Map<String, Object?>>> getUpdates({
    required int offset,
    required Duration timeout,
  }) async {
    requestedOffsets.add(offset);
    if (getUpdatesError case final error?) throw error;
    return [
      for (final update in pendingUpdates)
        if ((update['update_id']! as int) >= offset) update,
    ];
  }

  @override
  Future<int> sendMessage({required int chatId, required String text}) async {
    if (sendError case final error?) throw error;
    sent.add((chatId: chatId, text: text));
    return sent.length;
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> telegramMessage({
  int updateId = 1,
  int messageId = 1,
  int userId = 10,
  String? text = 'Не восстанавливается файл',
  bool isBot = false,
  String? username = 'client',
  String firstName = 'Иван',
  String lastName = 'Петров',
  bool photo = false,
}) => {
  'update_id': updateId,
  'message': {
    'message_id': messageId,
    'date': 1764835200,
    'chat': {'id': userId, 'type': 'private'},
    'from': {
      'id': userId,
      'is_bot': isBot,
      'username': ?username,
      'first_name': firstName,
      'last_name': lastName,
    },
    'text': ?text,
    if (photo)
      'photo': [
        {'file_id': 'abc', 'width': 10, 'height': 10},
      ],
  },
};
