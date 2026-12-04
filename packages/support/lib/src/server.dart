import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:core/core.dart' show appVersion, constantTimeEquals;
import 'package:logging/logging.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import 'package:support/src/bot.dart';
import 'package:support/src/config.dart';
import 'package:support/src/log.dart';
import 'package:support/src/store.dart';
import 'package:support/src/telegram.dart';

/// HTTP API службы поддержки для панели оператора. Наружу не ставится:
/// слушает локальный адрес, вход — общий токен из файла (`support.token`).
///
/// Панель не получает токен бота и не ходит в Telegram сама: она
/// пересылает запросы сюда, а служба уже отвечает клиенту. Поэтому токен
/// бота есть только в этом процессе.
final class SupportApiServer {
  new _({
    required HttpServer http,
    required this.config,
    required this.store,
    required this.bot,
    required String apiToken,
    required this.startedAt,
    required this.botStatus,
    DateTime Function()? clock,
  }) : _http = http,
       _apiToken = utf8.encode(apiToken),
       _clock = clock ?? DateTime.now {
    shelf_io.serveRequests(http, call, poweredByHeader: null);
  }

  /// Запускает API. [botStatus] отдаёт состояние опроса Telegram для
  /// сводки панели.
  static Future<SupportApiServer> start({
    required SupportConfig config,
    required SupportStore store,
    required SupportBot bot,
    required String apiToken,
    Map<String, Object?> Function()? botStatus,
    DateTime Function()? clock,
  }) async {
    final http = await HttpServer.bind(config.host, config.port);
    http
      ..idleTimeout = const Duration(seconds: 30)
      ..autoCompress = false;
    return SupportApiServer._(
      http: http,
      config: config,
      store: store,
      bot: bot,
      apiToken: apiToken,
      startedAt: (clock ?? DateTime.now)().toUtc(),
      botStatus:
          botStatus ??
          () => {
            'username': bot.botUsername,
            'lastPollAt': null,
            'lastError': null,
          },
      clock: clock,
    );
  }

  final HttpServer _http;
  final SupportConfig config;
  final SupportStore store;
  final SupportBot bot;
  final Uint8List _apiToken;
  final DateTime startedAt;
  final Map<String, Object?> Function() botStatus;
  final DateTime Function() _clock;
  final _log = Logger('support.api');

  int get port => _http.port;

  Future<void> close() => _http.close(force: true);

  Future<Response> call(Request request) async {
    try {
      return _secure(await _dispatch(request));
    } on SupportApiError catch (e) {
      return _secure(_json(e.status, {'error': e.message}));
    } on SupportConflict catch (e) {
      return _secure(_json(409, {'error': e.message}));
    } on TelegramException catch (e) {
      _log.warning(
        LogEvent('telegram_error', {'code': e.code ?? 0, 'error': e.message}),
      );
      if (e.isFlood) {
        return _secure(
          _json(
            429,
            {'error': 'Telegram просит подождать: ${e.message}'},
            headers: {'retry-after': '${e.retryAfter?.inSeconds ?? 5}'},
          ),
        );
      }
      return _secure(
        _json(502, {'error': 'Telegram не принял сообщение: ${e.message}'}),
      );
    } on _PayloadTooLarge {
      return _secure(_json(413, {'error': 'тело запроса слишком велико'}));
    } on Object catch (e, stack) {
      _log.severe(
        LogEvent('request_failed', {'path': '/${request.url.path}'}),
        e,
        stack,
      );
      return _secure(_json(500, {'error': 'внутренняя ошибка'}));
    }
  }

  Future<Response> _dispatch(Request request) async {
    final path = '/${request.url.path}';
    if (path == '/health') {
      if (request.method != 'GET') return _methodNotAllowed('GET');
      return _json(200, {
        'status': 'ok',
        'version': appVersion,
        'uptimeSeconds': _clock().toUtc().difference(startedAt).inSeconds,
        'bot': botStatus(),
      });
    }
    if (!path.startsWith('/api/v1/')) {
      throw const SupportApiError(404, 'неизвестный метод');
    }
    if (!_authorized(request)) {
      throw const SupportApiError(401, 'нужен токен поддержки');
    }
    if (path == '/api/v1/summary') {
      if (request.method != 'GET') return _methodNotAllowed('GET');
      final summary = store.summary(now: _clock()).toJson();
      summary['bot'] = botStatus();
      return _json(200, summary);
    }
    if (path == '/api/v1/dialogs') {
      if (request.method != 'GET') return _methodNotAllowed('GET');
      final page = store.listDialogs(
        status: _enumParam(request, 'status', {'open', 'closed', 'all'}),
        query: _textParam(request, 'query', 200),
        limit: _intParam(request, 'limit', 1, 200, 50),
        offset: _intParam(request, 'offset', 0, 1000000, 0),
      );
      final summary = store.summary(now: _clock()).toJson();
      summary['bot'] = botStatus();
      return _json(200, {...page.toJson(), 'summary': summary});
    }
    if (path.startsWith('/api/v1/dialogs/')) {
      final rest = path.substring('/api/v1/dialogs/'.length).split('/');
      final rawId = rest.first;
      final id = int.tryParse(rawId);
      if (id == null || id <= 0 || id > 0x7fffffffffffffff) {
        throw const SupportApiError(400, 'неверный номер обращения');
      }
      final dialog = store.dialog(id);
      if (dialog == null) {
        throw const SupportApiError(404, 'обращение не найдено');
      }
      if (rest.length == 1) {
        if (request.method != 'GET') return _methodNotAllowed('GET');
        final full = store.dialogWithMessages(
          id,
          limit: _intParam(request, 'limit', 1, 1000, 1000),
        );
        return _json(200, full!.toJson(withMessages: true));
      }
      if (rest.length != 2) {
        throw const SupportApiError(404, 'неизвестный метод');
      }
      final action = rest[1];
      if (action == 'read') {
        if (request.method != 'POST') return _methodNotAllowed('POST');
        store.markRead(id);
        return _json(200, {'unread': 0});
      }
      if (action == 'reply') {
        if (request.method != 'POST') return _methodNotAllowed('POST');
        _checkJson(request);
        final body = await _readJson(request);
        final text = body['text'];
        if (text is! String || text.trim().isEmpty) {
          throw const SupportApiError(400, 'нужен текст ответа');
        }
        if (text.length > config.maxReplyChars) {
          throw SupportApiError(
            400,
            'ответ длиннее ${config.maxReplyChars} символов',
          );
        }
        final operator = _operator(request, body);
        final message = await bot.reply(id, text, operator: operator);
        _log.info(
          LogEvent('reply', {
            'dialog_id': id,
            'operator': operator,
            'chars': text.trim().length,
          }),
        );
        return _json(201, {'message': message.toJson()});
      }
      if (action == 'status') {
        if (request.method != 'POST') return _methodNotAllowed('POST');
        _checkJson(request);
        final body = await _readJson(request);
        final status = body['status'];
        if (status != 'open' && status != 'closed') {
          throw const SupportApiError(400, 'status: open или closed');
        }
        final operator = _operator(request, body);
        if (status == 'closed') {
          if (dialog.isOpen) {
            store.closeDialog(id, operator: operator, at: _clock());
          }
        } else {
          try {
            store.reopenDialog(id, operator: operator, at: _clock());
          } on SupportConflict {
            rethrow;
          }
        }
        _log.info(
          LogEvent('status', {
            'dialog_id': id,
            'status': status,
            'operator': operator,
          }),
        );
        return _json(200, {
          'dialog': store.dialogWithMessages(id)!.toJson(withMessages: true),
        });
      }
      throw const SupportApiError(404, 'неизвестный метод');
    }
    throw const SupportApiError(404, 'неизвестный метод');
  }

  bool _authorized(Request request) {
    final header = request.headers['authorization'] ?? '';
    if (!header.startsWith('Bearer ')) return false;
    final provided = header.substring('Bearer '.length).trim();
    if (provided.isEmpty) return false;
    return constantTimeEquals(utf8.encode(provided), _apiToken);
  }

  String _operator(Request request, Map<String, Object?> body) {
    final header = request.headers['x-operator'];
    final value = header != null && header.isNotEmpty
        ? header
        : body['operator'] is String
        ? body['operator']! as String
        : 'operator';
    final operator = value.trim();
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$').hasMatch(operator)) {
      throw const SupportApiError(400, 'недопустимое имя оператора');
    }
    return operator;
  }

  Future<Map<String, Object?>> _readJson(Request request) async {
    final body = await _readBody(request);
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(body));
    } on FormatException {
      throw const SupportApiError(400, 'тело не JSON');
    }
    if (decoded is! Map) {
      throw const SupportApiError(400, 'нужен объект JSON');
    }
    return Map<String, Object?>.from(decoded);
  }

  Future<Uint8List> _readBody(Request request) async {
    final declared = request.contentLength;
    if (declared != null && declared > config.maxBodyBytes) {
      throw const _PayloadTooLarge();
    }
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in request.read()) {
      total += chunk.length;
      if (total > config.maxBodyBytes) throw const _PayloadTooLarge();
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static void _checkJson(Request request) {
    final type = request.headers['content-type'] ?? '';
    if (!type.toLowerCase().startsWith('application/json')) {
      throw const SupportApiError(415, 'нужен content-type: application/json');
    }
  }

  Response _json(int status, Object body, {Map<String, String>? headers}) {
    return Response(
      status,
      body: jsonEncode(body),
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-store',
        ...?headers,
      },
    );
  }

  Response _secure(Response response) {
    return response.change(
      headers: {
        ...response.headers,
        'x-content-type-options': 'nosniff',
        'x-robots-tag': 'noindex, nofollow',
        'referrer-policy': 'no-referrer',
      },
    );
  }

  static Response _methodNotAllowed(String allow) => Response(
    405,
    body: jsonEncode({'error': 'метод не поддерживается'}),
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'allow': allow,
      'cache-control': 'no-store',
    },
  );

  static String _textParam(Request request, String name, int max) {
    final value = request.url.queryParameters[name] ?? '';
    if (value.length > max) {
      throw SupportApiError(400, '$name: слишком длинно');
    }
    return value;
  }

  static int _intParam(
    Request request,
    String name,
    int min,
    int max,
    int fallback,
  ) {
    final raw = request.url.queryParameters[name];
    if (raw == null || raw.isEmpty) return fallback;
    final value = int.tryParse(raw);
    if (value == null || value < min || value > max) {
      throw SupportApiError(400, '$name: число от $min до $max');
    }
    return value;
  }

  static String _enumParam(Request request, String name, Set<String> allowed) {
    final value = request.url.queryParameters[name] ?? '';
    if (value.isEmpty) return 'open';
    if (!allowed.contains(value)) {
      throw SupportApiError(400, '$name: одно из ${allowed.join(', ')}');
    }
    return value;
  }
}

final class SupportApiError implements Exception {
  const new(this.status, this.message);

  final int status;
  final String message;
}

final class _PayloadTooLarge implements Exception {
  const new();
}
