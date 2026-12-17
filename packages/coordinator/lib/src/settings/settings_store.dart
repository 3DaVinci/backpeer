import 'dart:convert';

import 'package:coordinator/src/config.dart';
import 'package:coordinator/src/db/database.dart';
import 'package:coordinator/src/settings/runtime_settings.dart';
import 'package:postgres/postgres.dart';

/// Таблица `settings` (задача 8.10.1).
///
/// Сервер при запуске складывает в `base_value` фактические значения из
/// YAML/окружения, а администратор пишет `override_value`. Чтение и запись
/// идут через одну точку, чтобы формат JSON был одинаковым у сервера и
/// `coordinator admin`.
abstract final class SettingsStore {
  /// Обновляет базовые значения; переопределения не трогает. Если
  /// настройка не изменилась, строку не переписывает.
  static Future<void> syncBase(Database db, CoordinatorConfig config) async {
    final values = RuntimeSettings.defaults(config);
    await db.transaction((tx) async {
      for (final definition in RuntimeSettings.definitions) {
        final value = values[definition.key];
        await tx.execute(
          Sql.named(
            '''
            INSERT INTO settings (key, base_value)
              VALUES (@k:text, @b:text)
            ON CONFLICT (key) DO UPDATE
              SET base_value = excluded.base_value
              WHERE settings.base_value IS DISTINCT FROM excluded.base_value''',
          ),
          parameters: {'k': definition.key, 'b': jsonEncode(value)},
        );
      }
    });
  }

  /// Переопределения, пригодные для [RuntimeSettings.from].
  static Future<Map<String, Object?>> overrides(Database db) async {
    final rows = await db.run(
      (s) => s.execute(
        'SELECT key, override_value FROM settings '
        'WHERE override_value IS NOT NULL',
      ),
    );
    return {
      for (final [key as String, raw as String] in rows) key: jsonDecode(raw),
    };
  }

  /// Одна строка; `null` — настройка ещё не записана.
  static Future<SettingsRow?> row(Session s, String key) async {
    final rows = await s.execute(
      Sql.named('''
        SELECT base_value, override_value, updated_at, updated_by
          FROM settings WHERE key = @k:text'''),
      parameters: {'k': key},
    );
    if (rows.isEmpty) return null;
    final [
      base as String,
      override as String?,
      updatedAt as DateTime?,
      updatedBy as String?,
    ] = rows.single;
    return SettingsRow(
      base: jsonDecode(base),
      override: override == null ? null : jsonDecode(override),
      updatedAt: updatedAt,
      updatedBy: updatedBy,
    );
  }

  /// Все строки для `config get`: ключ → (base, override, updatedAt,
  /// updatedBy). Строк, которых ещё не было, здесь нет — их дополнит
  /// [RuntimeSettings.defaults].
  static Future<Map<String, SettingsRow>> rows(Database db) async {
    final rows = await db.run(
      (s) => s.execute(
        'SELECT key, base_value, override_value, updated_at, updated_by '
        'FROM settings',
      ),
    );
    return {
      for (final [
            key as String,
            base as String,
            override as String?,
            updatedAt as DateTime?,
            updatedBy as String?,
          ]
          in rows)
        key: SettingsRow(
          base: jsonDecode(base),
          override: override == null ? null : jsonDecode(override),
          updatedAt: updatedAt,
          updatedBy: updatedBy,
        ),
    };
  }
}

/// Строка таблицы `settings`.
final class SettingsRow {
  const new({
    required this.base,
    required this.override,
    required this.updatedAt,
    required this.updatedBy,
  });

  final Object? base;
  final Object? override;
  final DateTime? updatedAt;
  final String? updatedBy;
}
