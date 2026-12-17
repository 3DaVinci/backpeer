import 'dart:async';
import 'dart:convert';

import 'package:coordinator/src/config.dart';
import 'package:coordinator/src/db/database.dart';
import 'package:coordinator/src/log.dart';
import 'package:coordinator/src/settings/runtime_settings.dart';
import 'package:coordinator/src/settings/settings_store.dart';
import 'package:logging/logging.dart';

/// Следит за таблицей `settings` и применяет переопределения без
/// перезапуска координатора (задача 8.10.1).
final class SettingsWatcher {
  new({
    required this.db,
    required this.base,
    required this.onRepair,
    required this.onAudits,
    required this.onLimits,
    this.interval = const Duration(seconds: 5),
  });

  final Database db;
  final CoordinatorConfig base;
  final void Function(RuntimeSettings settings) onRepair;
  final void Function(RuntimeSettings settings) onAudits;
  final void Function(RuntimeSettings settings) onLimits;
  final Duration interval;

  static final Logger _log = Logger('settings');

  Timer? _timer;
  Future<void>? _reload;
  String? _last;

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(interval, (_) => _tick());
    _tick();
  }

  Future<void> close() async {
    _timer?.cancel();
    _timer = null;
    await _reload;
  }

  void _tick() {
    if (_reload != null) return;
    _reload = _apply()
        .catchError((Object e, StackTrace stack) {
          _log.warning(const LogEvent('settings_reload_failed'), e, stack);
          return;
        })
        .whenComplete(() => _reload = null);
  }

  Future<void> _apply() async {
    final overrides = await SettingsStore.overrides(db);
    final encoded = jsonEncode({
      for (final entry
          in overrides.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
        entry.key: entry.value,
    });
    if (encoded == _last) return;
    final settings = RuntimeSettings.from(base, overrides);
    onRepair(settings);
    onAudits(settings);
    onLimits(settings);
    _last = encoded;
    _log.info(
      LogEvent('settings_applied', {'keys': overrides.keys.toList()..sort()}),
    );
  }
}
