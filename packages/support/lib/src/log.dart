import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

/// Событие журнала службы: имя и поля без текста переписки.
final class LogEvent {
  const new(this.event, [this.fields = const {}]);

  final String event;
  final Map<String, Object?> fields;

  @override
  String toString() => jsonEncode({'event': event, ...fields});
}

/// Журнал JSON Lines в stdout, как у координатора и панели.
final class JsonLogWriter {
  new(this._sink);

  final IOSink _sink;
  StreamSubscription<LogRecord>? _subscription;

  void attach(Level level) {
    hierarchicalLoggingEnabled = false;
    Logger.root.level = level;
    _subscription = Logger.root.onRecord.listen((record) {
      final object = record.object;
      final fields = <String, Object?>{
        'time': record.time.toUtc().toIso8601String(),
        'level': record.level.name.toLowerCase(),
        'logger': record.loggerName,
        'event': object is LogEvent ? object.event : record.message,
        if (object is LogEvent) ...object.fields,
        // Только тип: текст исключения SQLite может содержать параметры
        // запроса, то есть текст переписки.
        if (record.error != null) 'error': record.error.runtimeType.toString(),
      };
      try {
        _sink.writeln(jsonEncode(fields));
      } on Object {
        // Журнал не должен ронять службу, если stdout закрыт.
      }
    });
  }

  Future<void> detach() async {
    await _subscription?.cancel();
    _subscription = null;
    await _sink.flush();
  }
}
