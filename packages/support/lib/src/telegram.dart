import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Ошибка Bot API: код, описание и срок повтора при 429.
final class TelegramException implements Exception {
  const new(this.message, {this.code, this.retryAfter});

  final String message;
  final int? code;
  final Duration? retryAfter;

  bool get isUnauthorized => code == 401;

  bool get isFlood => code == 429;

  @override
  String toString() => 'TelegramException: $message';
}

/// Сведения о боте из `getMe`.
final class TelegramBotInfo {
  const new({
    required this.id,
    required this.username,
    required this.firstName,
  });

  final int id;
  final String? username;
  final String firstName;
}

/// Что нужно боту от Telegram: тесты подменяют этот интерфейс.
abstract interface class TelegramGateway {
  Future<TelegramBotInfo> getMe();

  Future<List<Map<String, Object?>>> getUpdates({
    required int offset,
    required Duration timeout,
  });

  Future<int> sendMessage({required int chatId, required String text});

  void close({bool force = false});
}

/// Клиент Telegram Bot API: HTTPS, JSON, ограничение ответа.
///
/// Токен есть только в адресе запроса; в текстах ошибок и журнале его нет.
final class TelegramClient implements TelegramGateway {
  factory({
    required String token,
    required Uri apiBase,
    Duration timeout = const Duration(seconds: 15),
    HttpClient? http,
  }) => TelegramClient._(token, apiBase, timeout, http);

  new _(this._token, Uri apiBase, this.timeout, HttpClient? http)
    : _apiBase = apiBase.toString().replaceFirst(RegExp(r'/+$'), ''),
      _http = http ?? HttpClient() {
    _http.connectionTimeout = timeout;
    _http.idleTimeout = const Duration(seconds: 30);
  }

  final String _token;
  final String _apiBase;
  final Duration timeout;
  final HttpClient _http;

  Uri _endpoint(String method) => Uri.parse('$_apiBase/bot$_token/$method');

  @override
  Future<TelegramBotInfo> getMe() async {
    final result = await _call('getMe');
    final map = result['result'];
    if (map is! Map) {
      throw const TelegramException('getMe: нет result');
    }
    final id = map['id'];
    if (id is! int) throw const TelegramException('getMe: нет id бота');
    return TelegramBotInfo(
      id: id,
      username: map['username'] is String ? map['username']! as String : null,
      firstName: map['first_name'] is String
          ? map['first_name']! as String
          : '',
    );
  }

  @override
  Future<List<Map<String, Object?>>> getUpdates({
    required int offset,
    required Duration timeout,
  }) async {
    final result = await _call(
      'getUpdates',
      {
        'offset': offset,
        'timeout': timeout.inSeconds,
        'limit': 100,
        'allowed_updates': ['message'],
      },
      // Long polling: HTTP-запрос ждёт дольше, чем Telegram держит getUpdates.
      timeout + this.timeout,
    );
    final list = result['result'];
    if (list is! List) {
      throw const TelegramException('getUpdates: нет списка result');
    }
    return [
      for (final item in list)
        if (item is Map) Map<String, Object?>.from(item),
    ];
  }

  @override
  Future<int> sendMessage({required int chatId, required String text}) async {
    if (text.isEmpty || text.length > 4096) {
      throw const TelegramException('sendMessage: текст пуст или длиннее 4096');
    }
    final result = await _call('sendMessage', {
      'chat_id': chatId,
      'text': text,
      'disable_web_page_preview': true,
    });
    final message = result['result'];
    if (message is! Map || message['message_id'] is! int) {
      throw const TelegramException('sendMessage: нет message_id');
    }
    return message['message_id']! as int;
  }

  Future<Map<String, Object?>> _call(
    String method, [
    Map<String, Object?> body = const {},
    Duration? requestTimeout,
  ]) async {
    final HttpClientRequest request;
    try {
      request = await _http
          .postUrl(_endpoint(method))
          .timeout(requestTimeout ?? timeout);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    } on TimeoutException {
      throw const TelegramException('Telegram не ответил вовремя');
    } on SocketException catch (e) {
      throw TelegramException('нет связи с Telegram: ${e.message}');
    } on HttpException {
      // Текст HttpException может содержать URI с токеном — не журналируем.
      throw const TelegramException('ошибка HTTPS к Telegram');
    }
    final HttpClientResponse response;
    try {
      response = await request.close().timeout(requestTimeout ?? timeout);
    } on TimeoutException {
      throw const TelegramException('Telegram не ответил вовремя');
    } on SocketException catch (e) {
      throw TelegramException('нет связи с Telegram: ${e.message}');
    } on HttpException {
      // Текст HttpException может содержать URI с токеном — не журналируем.
      throw const TelegramException('ошибка HTTPS к Telegram');
    }
    final text = await _readBody(response);
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const TelegramException('ответ Telegram не JSON');
    }
    if (decoded is! Map) {
      throw const TelegramException('ответ Telegram не объект JSON');
    }
    final map = Map<String, Object?>.from(decoded);
    if (map['ok'] == true) return map;
    final description = map['description'] is String
        ? map['description']! as String
        : 'ошибка Bot API';
    final retryAfter = map['parameters'] is Map
        ? (map['parameters']! as Map)['retry_after']
        : null;
    throw TelegramException(
      description,
      code: map['error_code'] is int ? map['error_code']! as int : null,
      retryAfter: retryAfter is int
          ? Duration(seconds: retryAfter.clamp(1, 3600))
          : null,
    );
  }

  Future<String> _readBody(HttpClientResponse response) async {
    const maxBytes = 4 << 20;
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in response) {
      total += chunk.length;
      if (total > maxBytes) {
        throw const TelegramException('ответ Telegram больше 4 МиБ');
      }
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: true);
  }

  @override
  void close({bool force = false}) => _http.close(force: force);
}

/// Делит длинный текст на части для `sendMessage`: по переводу строки,
/// иначе по границе символа (не разрывая суррогатную пару).
List<String> splitTelegramText(String text, {int limit = 4000}) {
  final restStart = text.trim();
  if (restStart.isEmpty) return const [];
  if (restStart.length <= limit) return [restStart];
  final parts = <String>[];
  var rest = restStart;
  while (rest.length > limit) {
    var cut = rest.lastIndexOf('\n', limit);
    if (cut < limit ~/ 2) cut = limit;
    while (cut > 0 && _isHighSurrogate(rest.codeUnitAt(cut - 1))) {
      cut--;
    }
    // Предел меньше суррогатной пары: берём пару целиком, иначе остаток не
    // уменьшался бы и цикл не закончился.
    if (cut < 1) cut = rest.length > 1 ? 2 : 1;
    final part = rest.substring(0, cut).trimRight();
    if (part.isNotEmpty) parts.add(part);
    rest = rest.substring(cut).trimLeft();
  }
  if (rest.isNotEmpty) parts.add(rest);
  return parts;
}

bool _isHighSurrogate(int code) => code >= 0xD800 && code <= 0xDBFF;
