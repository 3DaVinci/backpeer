import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Ошибка службы поддержки: HTTP-код и сообщение для оператора.
final class SupportClientException implements Exception {
  const new(this.status, this.message);

  final int status;
  final String message;

  @override
  String toString() => 'SupportClientException($status): $message';
}

/// Ошибка файла с токеном поддержки.
final class SupportTokenException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'SupportTokenException: $message';
}

/// Клиент внутреннего API службы поддержки (`packages/support`).
///
/// Панель не ходит в Telegram и не знает токен бота: она только пересылает
/// запросы оператора службе с общим токеном из `support.token_file`.
final class SupportClient {
  factory({
    required Uri baseUri,
    required String token,
    Duration timeout = const Duration(seconds: 10),
    HttpClient? http,
  }) => SupportClient._(baseUri, token, timeout, http ?? HttpClient());

  new _(this._base, this._token, this._timeout, this._http) {
    _http.connectionTimeout = _timeout;
    _http.idleTimeout = const Duration(seconds: 30);
  }

  final Uri _base;
  final String _token;
  final Duration _timeout;
  final HttpClient _http;

  /// Адрес службы без завершающего `/`.
  String get baseUrl => _base.toString();

  Future<Map<String, Object?>> summary() => _get('/api/v1/summary');

  Future<Map<String, Object?>> dialogs({
    String status = 'open',
    String query = '',
    int limit = 50,
    int offset = 0,
  }) => _get(
    '/api/v1/dialogs',
    query: {
      'status': status,
      'query': query,
      'limit': '$limit',
      'offset': '$offset',
    },
  );

  Future<Map<String, Object?>> dialog(int id, {int limit = 1000}) =>
      _get('/api/v1/dialogs/$id', query: {'limit': '$limit'});

  Future<Map<String, Object?>> markRead(int id) =>
      _post('/api/v1/dialogs/$id/read');

  Future<Map<String, Object?>> reply(
    int id,
    String text, {
    required String operator,
  }) => _post(
    '/api/v1/dialogs/$id/reply',
    body: {'text': text},
    operator: operator,
  );

  Future<Map<String, Object?>> setStatus(
    int id, {
    required String status,
    required String operator,
  }) => _post(
    '/api/v1/dialogs/$id/status',
    body: {'status': status},
    operator: operator,
  );

  Future<Map<String, Object?>> _get(
    String path, {
    Map<String, String>? query,
  }) => _request('GET', path, query: query);

  Future<Map<String, Object?>> _post(
    String path, {
    Object? body,
    String? operator,
  }) => _request('POST', path, body: body, operator: operator);

  Uri _uri(String path, Map<String, String>? query) {
    final basePath = _base.path.replaceFirst(RegExp(r'/+$'), '');
    final cleanQuery = query == null
        ? null
        : {
            for (final entry in query.entries)
              if (entry.value.isNotEmpty) entry.key: entry.value,
          };
    return _base.replace(
      path: '$basePath$path',
      queryParameters: cleanQuery == null || cleanQuery.isEmpty
          ? null
          : cleanQuery,
    );
  }

  Future<Map<String, Object?>> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? operator,
  }) async {
    final HttpClientRequest request;
    try {
      request = await _http
          .openUrl(method, _uri(path, query))
          .timeout(_timeout);
      request.headers
        ..set('authorization', 'Bearer $_token')
        ..set('accept', 'application/json');
      if (operator != null) request.headers.set('x-operator', operator);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
    } on TimeoutException {
      throw const SupportClientException(
        502,
        'служба поддержки не ответила вовремя',
      );
    } on SocketException {
      throw const SupportClientException(502, 'служба поддержки недоступна');
    } on HttpException {
      throw const SupportClientException(502, 'служба поддержки недоступна');
    }
    final HttpClientResponse response;
    try {
      response = await request.close().timeout(_timeout);
    } on TimeoutException {
      throw const SupportClientException(
        502,
        'служба поддержки не ответила вовремя',
      );
    } on SocketException {
      throw const SupportClientException(502, 'служба поддержки недоступна');
    } on HttpException {
      throw const SupportClientException(502, 'служба поддержки недоступна');
    }
    final text = await _readBody(response);
    final Object? decoded;
    if (text.isEmpty) {
      decoded = null;
    } else {
      try {
        decoded = jsonDecode(text);
      } on FormatException {
        throw const SupportClientException(
          502,
          'служба поддержки ответила не JSON',
        );
      }
    }
    final map = decoded is Map
        ? Map<String, Object?>.from(decoded)
        : <String, Object?>{};
    if (response.statusCode >= 200 && response.statusCode < 300) return map;
    final message = map['error'] is String
        ? map['error']! as String
        : 'служба поддержки ответила ${response.statusCode}';
    throw SupportClientException(response.statusCode, message);
  }

  Future<String> _readBody(HttpClientResponse response) async {
    // Обращение с сотнями сообщений может быть больше мегабайта.
    const maxBytes = 8 << 20;
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in response) {
      total += chunk.length;
      if (total > maxBytes) {
        throw const SupportClientException(
          502,
          'ответ службы поддержки больше 8 МиБ',
        );
      }
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: true);
  }

  void close({bool force = false}) => _http.close(force: force);
}

/// Читает общий токен панели и службы поддержки.
///
/// Токен лежит отдельным файлом 0600, а не в `admin.yaml`: так его можно
/// смонтировать в оба контейнера, не копируя настройки панели.
String readSupportTokenFile(String path) {
  final String raw;
  try {
    final file = File(path);
    if (file.lengthSync() > 4096) {
      throw const SupportTokenException(
        'support.token_file: файл больше 4096 байт',
      );
    }
    raw = file.readAsStringSync();
  } on FileSystemException catch (e) {
    throw SupportTokenException('support.token_file не читается: ${e.message}');
  }
  final token = raw.trim();
  if (token.isEmpty || RegExp(r'\s').hasMatch(token)) {
    throw const SupportTokenException(
      'support.token_file: пустой токен или пробелы в нём',
    );
  }
  if (!RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(token)) {
    throw const SupportTokenException(
      'support.token_file: ожидается токен из `support token`',
    );
  }
  return token;
}
