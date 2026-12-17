import 'dart:async';

import 'package:backpeer_control/src/theme/brand.dart';
import 'package:backpeer_control/src/ui/widgets.dart';
import 'package:control/control.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// «Настройки»: изменяемые настройки координатора (задача 8.10.1).
///
/// Значения хранятся в базе координатора и применяются сервером без
/// перезапуска; форма показывает фактическое значение, базу и признак
/// переопределения.
final class SettingsPage extends StatefulWidget {
  const new({required this.api, super.key});

  final AdminApi api;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

final class _SettingsPageState extends State<SettingsPage> {
  List<RuntimeSettingEntry>? _settings;
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, Object?> _values = {};
  bool _loading = true;
  bool _saving = false;
  String? _error;

  static const _labels = <String, String>{
    'repair.enabled': 'Ремонт включён',
    'repair.offline_hours': 'Потеря узла, часов',
    'repair.lazy_margin': 'Запас ленивого ремонта, фрагментов',
    'repair.lazy_hours': 'Ленивый ремонт, часов',
    'repair.damaged_hours': 'Ремонт повреждённых, часов',
    'repair.max_jobs': 'Заданий ремонта одновременно',
    'repair.max_bytes_per_hour': 'Предел трафика ремонта, байт/час',
    'repair.retry_minutes': 'Повтор ремонта, минут',
    'repair.job_minutes': 'Срок задания ремонта, минут',
    'repair.executor_min_reputation': 'Минимальная репутация исполнителя',
    'repair.verify_hours': 'Проверка нового фрагмента, часов',
    'repair.suspend_hours': 'Отстранение исполнителя, часов',
    'repair.max_relocations': 'Переносов одновременно',
    'repair.relocations_per_node': 'Переносов на узел',
    'audits.enabled': 'Аудиты включены',
    'audits.interval_minutes': 'Интервал аудитов, минут',
    'audits.new_node_interval_minutes': 'Интервал для новых узлов, минут',
    'audits.new_node_days': 'Новый узел, дней',
    'audits.suspect_interval_minutes': 'Интервал подозрительных, минут',
    'audits.recheck_minutes': 'Повтор проверки фрагмента, минут',
    'audits.window': 'Окно аудитов, проверок',
    'audits.exclude_failures': 'Провалов до исключения',
    'audits.max_per_second': 'Аудитов в секунду',
    'audits.max_concurrent': 'Аудитов одновременно',
    'audits.retention_days': 'Хранение журнала, дней',
    'limits.ip_per_second': 'Запросов с IP в секунду',
    'limits.ip_burst': 'Запас запросов с IP',
    'limits.key_per_second': 'Запросов по ключу в секунду',
    'limits.key_burst': 'Запас запросов по ключу',
    'limits.login_per_minute': 'Входов с IP в минуту',
    'limits.login_burst': 'Запас входов с IP',
    'listen.trust_forwarded_for': 'Доверять X-Forwarded-For',
    'accounts.max_devices': 'Устройств на учётную запись',
    'accounts.max_object_bytes': 'Предел объектов учётной записи, байт',
    'nodes.min_capacity_bytes': 'Минимальная ёмкость узла, байт',
    'nodes.max_per_account': 'Узлов на учётную запись',
    'nodes.heartbeat_seconds': 'Период heartbeat, секунд',
    'nodes.check_private_addresses': 'Проверять частные адреса узлов',
    'nodes.reachability_timeout_ms': 'Проверка достижимости, мс',
    'pairing.ttl_seconds': 'Срок кода привязки, секунд',
    'pairing.max_attempts': 'Попыток привязки',
    'channels.max_connections': 'Каналов команд одновременно',
    'channels.ping_seconds': 'Ping канала команд, секунд',
    'placement.min_availability': 'Минимальная доступность узла',
    'placement.probation_hours': 'Испытательный срок, часов',
    'placement.max_probation_share': 'Доля испытательных узлов в сегменте',
    'placement.probation_max_bytes': 'Место испытательному узлу, байт',
    'placement.min_reputation': 'Минимальная репутация узла',
    'placement.ticket_minutes': 'Срок талона, минут',
    'placement.distinct_subnets': 'Разные подсети узлов сегмента',
    'placement.candidates_cache_ms': 'Кэш кандидатов, мс',
    'segments.allocated_enabled': 'Уборка размещённых сегментов включена',
    'segments.allocated_ttl_hours': 'Срок неподтверждённого сегмента, часов',
    'segments.allocated_tick_minutes': 'Период уборки, минут',
    'segments.allocated_batch': 'Сегментов за проход уборки',
    'rendezvous.per_minute': 'Сведений сводника в минуту',
    'relay.pass_minutes': 'Срок пропуска relay, минут',
    'relay.pass_bytes': 'Байт на пропуск relay',
    'relay.account_bytes_per_day': 'Трафик relay на учётную запись в сутки',
    'relay.report_seconds': 'Период отчётов relay, секунд',
    'relay.per_minute': 'Пропусков relay в минуту',
    'economy.data_credits_per_tb_month': 'Хранение 1 ТБ данных, CR/месяц',
    'economy.store_credits_per_tb_month': 'Хранителю за 1 ТБ, CR/месяц',
    'economy.barter_ratio': 'Бартерное отношение ёмкость/данные',
    'economy.starter_credits': 'Стартовый грант, CR',
    'economy.history_limit': 'Проводок в ответе квоты',
    'stats.enabled': 'Публичная сводка включена',
    'stats.origins': 'Источники сайта для сводки',
    'stats.per_minute': 'Запросов сводки в минуту',
    'stats.max_age_seconds': 'Кэш сводки, секунд',
    'stats.min_city_hosts': 'Минимум узлов в городе на карте',
  };

  static const _groupLabels = <String, String>{
    'repair': 'Ремонт',
    'audits': 'Аудиты',
    'limits': 'Пределы запросов',
    'listen': 'Сеть и прокси',
    'accounts': 'Учётные записи',
    'nodes': 'Узлы и heartbeat',
    'pairing': 'Привязка узлов',
    'channels': 'Каналы команд',
    'placement': 'Размещение',
    'segments': 'Уборка сегментов',
    'rendezvous': 'Сводник UDP',
    'relay': 'Relay',
    'economy': 'Экономика',
    'stats': 'Публичная сводка',
  };

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final settings = await widget.api.configGet();
      if (!mounted) return;
      final old = Map.of(_controllers);
      setState(() {
        _settings = settings;
        _loading = false;
        _controllers.clear();
        _values.clear();
        for (final entry in settings) {
          if (entry.type == 'boolean') {
            _values[entry.key] = entry.value == true;
          } else {
            _values[entry.key] = _text(entry.value);
            _controllers[entry.key] = TextEditingController(
              text: _text(entry.value),
            );
          }
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final controller in old.values) {
          controller.dispose();
        }
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  static String _text(Object? value) {
    if (value is num) {
      if (value is int) return '$value';
      final d = value.toDouble();
      return d == d.roundToDouble() ? '${d.round()}' : '$d';
    }
    return '${value ?? ''}';
  }

  static int _applyOrder(String key) => switch (key) {
    'audits.exclude_failures' => 0,
    'audits.window' => 2,
    _ => 1,
  };

  Object? _parse(RuntimeSettingEntry entry) {
    final raw = _values[entry.key];
    if (entry.type == 'boolean') return raw == true;
    if (entry.type == 'string') return '${raw ?? ''}'.trim();
    final text = '${raw ?? ''}'.trim();
    if (entry.type == 'integer') return int.tryParse(text);
    return double.tryParse(text);
  }

  bool _changed(RuntimeSettingEntry entry) {
    final value = _parse(entry);
    if (value == null) return true;
    return value != entry.value;
  }

  bool get _hasChanges => _settings?.any(_changed) ?? false;

  Future<void> _apply() async {
    final settings = _settings;
    if (settings == null || !_hasChanges || _saving) return;
    final changed = settings.where(_changed).toList()
      ..sort((a, b) => _applyOrder(a.key).compareTo(_applyOrder(b.key)));
    for (final entry in changed) {
      if (_parse(entry) == null) {
        await showFailure(
          context,
          AdminInputException('${_labels[entry.key] ?? entry.key}: не число'),
          title: 'Настройки координатора',
        );
        return;
      }
    }
    final reason = await askReason(
      context,
      title: 'Изменить настройки координатора',
      target: changed.map((e) => e.key).join(', '),
      action: 'Применить',
      warning:
          'Новые значения применяются без перезапуска координатора. '
          'Изменение и старое/новое значения попадут в журнал администратора.',
      danger: false,
    );
    if (reason == null) return;
    setState(() => _saving = true);
    var applied = 0;
    try {
      for (final entry in changed) {
        await widget.api.configSet(entry.key, _parse(entry)!, reason: reason);
        applied++;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Применено настроек: $applied')));
      await _load();
    } on Object catch (e) {
      if (!mounted) return;
      await showFailure(context, e, title: 'Настройки координатора');
      await _load();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reset(RuntimeSettingEntry entry) async {
    final reason = await askReason(
      context,
      title: 'Сбросить настройку',
      target: entry.key,
      action: 'Сбросить',
      warning:
          'Настройка вернётся к значению из coordinator.yaml или '
          'окружения. Изменение попадёт в журнал администратора.',
      danger: false,
    );
    if (reason == null) return;
    try {
      await widget.api.configReset(entry.key, reason: reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Настройка сброшена')));
      await _load();
    } on Object catch (e) {
      if (!mounted) return;
      await showFailure(context, e, title: 'Настройки координатора');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    final settings = _settings ?? const <RuntimeSettingEntry>[];
    final groups = <String, List<RuntimeSettingEntry>>{};
    for (final entry in settings) {
      groups.putIfAbsent(entry.group, () => []).add(entry);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
          child: PageHeader(
            title: 'Настройки координатора',
            subtitle: 'Применяются без перезапуска, с записью в журнал',
            actions: [
              OutlinedButton.icon(
                onPressed: _loading || _saving ? null : _load,
                icon: const Icon(Icons.refresh, size: 17),
                label: const Text('Обновить'),
              ),
              FilledButton.icon(
                onPressed: _loading || _saving || !_hasChanges ? null : _apply,
                icon: const Icon(Icons.check, size: 17),
                label: Text(_saving ? 'Применяю…' : 'Применить'),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const LoadingBox(label: 'Читаю настройки…')
              : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: ErrorBox(
                      message: 'Настройки координатора',
                      details: _error,
                      onRetry: _load,
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    Text(
                      'Значения из coordinator.yaml и окружения — база. '
                      'Изменения хранятся в базе координатора и действуют '
                      'на следующие запросы и проходы планировщика.',
                      style: TextStyle(color: p.textMuted, fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                    for (final group in groups.entries) ...[
                      Panel(
                        title: _groupLabels[group.key] ?? group.key,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final entry in group.value) _row(entry),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _row(RuntimeSettingEntry entry) {
    final label = _labels[entry.key] ?? entry.key;
    final unit = switch (entry.unit) {
      'hours' => 'часы',
      'minutes' => 'минуты',
      'days' => 'дни',
      'bytes' => 'байт',
      'reputation' => 'от 0 до 1',
      'perSecond' => 'в секунду',
      'perMinute' => 'в минуту',
      'seconds' => 'секунды',
      'milliseconds' => 'миллисекунды',
      'availability' => 'от 0 до 1',
      'share' => 'доля от 0 до 1',
      'ratio' => 'отношение',
      'credits' => 'CR',
      _ => null,
    };
    final subtitle = [
      entry.key,
      ?unit,
      if (entry.overridden) 'изменено',
    ].join(' · ');
    if (entry.type == 'boolean') {
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: Text(subtitle),
        value: _values[entry.key] == true,
        onChanged: _saving
            ? null
            : (value) => setState(() => _values[entry.key] = value),
      );
    }
    final range = entry.min == null && entry.max == null
        ? null
        : 'от ${_text(entry.min)} до ${_text(entry.max)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _controllers[entry.key],
              enabled: !_saving,
              keyboardType: entry.type == 'string'
                  ? TextInputType.text
                  : TextInputType.numberWithOptions(
                      decimal: entry.type == 'decimal',
                    ),
              inputFormatters: entry.type == 'string'
                  ? null
                  : [FilteringTextInputFormatter.allow(RegExp('[0-9.]'))],
              decoration: InputDecoration(
                labelText: label,
                helperText: [subtitle, ?range].join(' · '),
                helperMaxLines: 2,
              ),
              onChanged: (value) => setState(() => _values[entry.key] = value),
            ),
          ),
          if (entry.overridden) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: _saving ? null : () => _reset(entry),
              child: const Text('Сбросить'),
            ),
          ],
        ],
      ),
    );
  }
}
