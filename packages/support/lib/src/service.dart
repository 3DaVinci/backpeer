import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';

import 'package:support/src/bot.dart';
import 'package:support/src/config.dart';
import 'package:support/src/log.dart';
import 'package:support/src/server.dart';
import 'package:support/src/store.dart';
import 'package:support/src/telegram.dart';

/// Служба поддержки целиком: база, бот и HTTP API для панели.
///
/// Опрос Telegram идёт в фоне (`getUpdates` с длинным опросом). Если
/// Telegram недоступен, служба не падает: панель показывает ошибку в
/// сводке, а бот повторяет запрос с паузой.
final class SupportService {
  new _({
    required this.config,
    required this.store,
    required this.telegram,
    required this.bot,
    required this.server,
    required this.startedAt,
    required this.logWriter,
    required this._clock,
  });

  /// Запускает службу. [store], [telegram] и [polling] подменяются в
  /// тестах; иначе открывается база и читаются токены из файлов.
  static Future<SupportService> start(
    SupportConfig config, {
    SupportStore? store,
    TelegramGateway? telegram,
    bool polling = true,
    DateTime Function()? clock,
  }) async {
    final now = clock ?? DateTime.now;
    final telegramToken = config.readTelegramToken();
    final apiToken = config.readApiToken();
    final ownedStore = store ?? SupportStore.open(config.databasePath);
    final writer = JsonLogWriter(stdout)..attach(config.logLevel);
    final log = Logger('support');
    final gateway =
        telegram ??
        TelegramClient(
          token: telegramToken,
          apiBase: Uri.parse(config.telegramApiBase),
          timeout: config.requestTimeout,
        );
    final bot = SupportBot(
      store: ownedStore,
      telegram: gateway,
      config: config,
      clock: now,
    );
    final status = _BotStatus();
    final SupportApiServer server;
    try {
      server = await SupportApiServer.start(
        config: config,
        store: ownedStore,
        bot: bot,
        apiToken: apiToken,
        clock: now,
        botStatus: status.toJson,
      );
    } on Object {
      if (store == null) ownedStore.close();
      gateway.close(force: true);
      await writer.detach();
      rethrow;
    }
    final service = SupportService._(
      config: config,
      store: ownedStore,
      telegram: gateway,
      bot: bot,
      server: server,
      startedAt: now().toUtc(),
      logWriter: writer,
      clock: now,
    );
    status.service = service;
    service._prune();
    service._pruner = Timer.periodic(const Duration(hours: 24), (_) {
      service._prune();
    });
    try {
      final info = await gateway.getMe();
      bot.rememberBot(info);
      service._botInfo = info;
      log.info(
        LogEvent('bot_ready', {'username': info.username ?? '', 'id': info.id}),
      );
    } on TelegramException catch (e) {
      service._lastError = e.message;
      if (e.isUnauthorized) {
        await service.close();
        throw TelegramException(
          'Telegram отклонил токен бота: ${e.message}',
          code: e.code,
        );
      }
      log.warning(
        LogEvent('bot_unavailable', {'code': e.code ?? 0, 'error': e.message}),
      );
    } on Object {
      await service.close();
      rethrow;
    }
    if (polling) {
      service._loop = service._pollLoop();
    }
    log.info(
      LogEvent('listening', {
        'host': config.host,
        'port': service.server.port,
        'bot': service._botInfo?.username ?? '',
        'database': config.databasePath,
      }),
    );
    return service;
  }

  final SupportConfig config;
  final SupportStore store;
  final TelegramGateway telegram;
  final SupportBot bot;
  final SupportApiServer server;
  final DateTime startedAt;
  final JsonLogWriter logWriter;
  final DateTime Function() _clock;
  final _log = Logger('support');

  bool _closed = false;
  Future<void>? _loop;
  Timer? _pruner;
  TelegramBotInfo? _botInfo;
  DateTime? _lastPollAt;
  String? _lastError;

  /// Фактический порт API (в тестах `api.port: 0`).
  int get port => server.port;

  Map<String, Object?> get status => {
    'username': _botInfo?.username ?? bot.botUsername,
    'lastPollAt': _lastPollAt?.toUtc().toIso8601String(),
    'lastError': _lastError,
  };

  Future<void> _pollLoop() async {
    while (!_closed) {
      try {
        await bot.pollOnce();
        _lastPollAt = _clock().toUtc();
        _lastError = null;
      } on TelegramException catch (e) {
        _lastError = e.message;
        if (e.isUnauthorized) {
          _log.severe(LogEvent('bot_unauthorized', {'error': e.message}));
        } else {
          _log.warning(
            LogEvent('poll_failed', {'code': e.code ?? 0, 'error': e.message}),
          );
        }
        await _pause(
          e.retryAfter ??
              (e.isUnauthorized
                  ? const Duration(minutes: 1)
                  : const Duration(seconds: 5)),
        );
      } on Object catch (e, stack) {
        _lastError = e.runtimeType.toString();
        _log.severe(
          LogEvent('poll_failed', {'error': e.runtimeType.toString()}),
          e,
          stack,
        );
        await _pause(const Duration(seconds: 5));
      }
    }
  }

  Future<void> _pause(Duration duration) async {
    final end = DateTime.now().add(duration);
    while (!_closed && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  void _prune() {
    unawaited(
      Future<void>(() {
        try {
          final removed = store.prune(retention: config.retention);
          if (removed > 0) {
            _log.info(LogEvent('pruned', {'dialogs': removed}));
          }
        } on Object catch (e) {
          _log.warning(
            LogEvent('prune_failed', {'error': e.runtimeType.toString()}),
          );
        }
      }),
    );
  }

  /// Останавливает API, опрос и закрывает базу.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _pruner?.cancel();
    _pruner = null;
    await server.close();
    telegram.close(force: true);
    await _loop?.timeout(const Duration(seconds: 5), onTimeout: () {});
    _loop = null;
    store.close();
    await logWriter.detach();
  }
}

/// Состояние бота, которое API отдаёт панели. Заполняется после создания
/// службы: серверу нужен обратный вызов, а службе — уже запущенный сервер.
final class _BotStatus {
  SupportService? service;

  Map<String, Object?> toJson() =>
      service?.status ??
      const {'username': null, 'lastPollAt': null, 'lastError': null};
}
