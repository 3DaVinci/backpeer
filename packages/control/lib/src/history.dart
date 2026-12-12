import 'dart:convert';
import 'dart:io';

import 'package:control/src/command.dart';
import 'package:control/src/errors.dart';

/// Строка локального журнала приложения: что и когда выполнял оператор.
///
/// Паролей, ключей и passphrase здесь нет; вывод команды не сохраняется,
/// только короткая ошибка. Причина изменения остаётся в аргументах, потому
/// что она уже записана координатором в `admin_audit`.
final class CommandHistoryEntry {
  const new({
    required this.at,
    required this.action,
    required this.title,
    required this.arguments,
    required this.exitCode,
    required this.duration,
    required this.error,
    this.truncated = false,
  });

  factory fromJson(Map<String, Object?> json) {
    final actionName = json['action'];
    AdminAction? action;
    for (final value in AdminAction.values) {
      if (value.name == actionName) {
        action = value;
        break;
      }
    }
    if (action == null) {
      throw ControlStoreException(
        'неизвестное действие в журнале: $actionName',
      );
    }
    final at = DateTime.tryParse(json['at'] as String? ?? '');
    if (at == null) {
      throw const ControlStoreException('в журнале нет времени команды');
    }
    final args = json['arguments'];
    return CommandHistoryEntry(
      at: at.toLocal(),
      action: action,
      title: json['title'] as String? ?? action.title,
      arguments: [
        if (args is List)
          for (final item in args)
            if (item is String) item,
      ],
      exitCode: json['exitCode'] is int ? json['exitCode']! as int : null,
      duration: Duration(
        milliseconds: json['durationMs'] is int
            ? json['durationMs']! as int
            : 0,
      ),
      error: json['error'] as String?,
      truncated: json['truncated'] == true,
    );
  }

  final DateTime at;
  final AdminAction action;
  final String title;
  final List<String> arguments;
  final int? exitCode;
  final Duration duration;
  final String? error;
  final bool truncated;

  bool get ok => exitCode == 0 && !truncated;

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'action': action.name,
    'title': title,
    'arguments': arguments,
    'exitCode': exitCode,
    'durationMs': duration.inMilliseconds,
    'error': error,
    'truncated': truncated,
  };
}

/// Журнал последних команд в файле JSON. Старые записи вытесняются.
final class CommandHistoryStore {
  const new(this.file, {this.limit = 100});

  final File file;
  final int limit;

  List<CommandHistoryEntry> load() {
    if (!file.existsSync()) return [];
    final String text;
    try {
      text = file.readAsStringSync();
    } on FileSystemException catch (e) {
      throw ControlStoreException('журнал команд не читается: ${e.message}');
    }
    final Object? doc;
    try {
      doc = jsonDecode(text);
    } on FormatException catch (e) {
      throw ControlStoreException('журнал команд не JSON: ${e.message}');
    }
    if (doc is! List) {
      throw const ControlStoreException('журнал команд должен быть массивом');
    }
    final entries = <CommandHistoryEntry>[];
    for (final item in doc) {
      if (item is! Map) continue;
      try {
        entries.add(CommandHistoryEntry.fromJson(item.cast<String, Object?>()));
      } on ControlStoreException {
        // Одна испорченная строка не должна скрывать остальные.
      }
    }
    entries.sort((a, b) => b.at.compareTo(a.at));
    return entries.take(limit).toList();
  }

  /// Добавляет запись и сохраняет файл. Ошибка записи не должна ломать
  /// выполненную команду: вызывающий решает, показать её или нет.
  void append(CommandHistoryEntry entry) {
    final entries = [entry, ...load()].take(limit).toList();
    final dir = file.parent;
    try {
      if (!dir.existsSync()) dir.createSync(recursive: true);
      File('${file.path}.tmp')
        ..writeAsStringSync(
          const JsonEncoder.withIndent('  ')
              .convert([for (final item in entries) item.toJson()]),
          flush: true,
        )
        ..renameSync(file.path);
    } on FileSystemException catch (e) {
      throw ControlStoreException('журнал команд не сохраняется: ${e.message}');
    }
  }
}
