import 'dart:async';
import 'dart:convert';

import 'package:backpeer_control/src/format.dart';
import 'package:backpeer_control/src/theme/brand.dart';
import 'package:backpeer_control/src/ui/widgets.dart';
import 'package:control/control.dart';
import 'package:material_ui/material_ui.dart';

/// Журнал администратора координатора (`admin_audit`).
final class JournalPage extends StatefulWidget {
  const new({required this.api, super.key});

  final AdminApi api;

  @override
  State<JournalPage> createState() => _JournalPageState();
}

final class _JournalPageState extends State<JournalPage> {
  int _limit = 50;
  List<AuditEntry>? _entries;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await widget.api.audit(limit: _limit);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        PageHeader(
          title: 'Журнал',
          subtitle: 'Кто, что и почему менял: таблица admin_audit координатора',
          actions: [
            OutlinedButton.icon(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Обновить'),
            ),
          ],
        ),
        Row(
          children: [
            SizedBox(
              width: 160,
              child: DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: _limit,
                decoration: const InputDecoration(labelText: 'Записей'),
                items: const [
                  DropdownMenuItem(value: 50, child: Text('50')),
                  DropdownMenuItem(value: 200, child: Text('200')),
                  DropdownMenuItem(value: 1000, child: Text('1000')),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _limit = value);
                  unawaited(_load());
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const LoadingBox(label: 'Запрашиваю журнал…')
        else if (_error != null)
          ErrorBox(
            message: 'Журнал не получен',
            details: _error,
            onRetry: _load,
          )
        else
          TablePanel(
            child: DataTable(
              showCheckboxColumn: false,
              columns: const [
                DataColumn(label: Text('Когда')),
                DataColumn(label: Text('Кто')),
                DataColumn(label: Text('Команда')),
                DataColumn(label: Text('Объект')),
                DataColumn(label: Text('Результат')),
              ],
              rows: [
                for (final entry in _entries ?? const <AuditEntry>[])
                  DataRow(
                    onSelectChanged: (_) => _showEntry(entry),
                    cells: [
                      DataCell(Text(formatDate(entry.at))),
                      DataCell(Text(entry.osUser)),
                      DataCell(MonoText(entry.command)),
                      DataCell(
                        Text(
                          _argumentSummary(entry.arguments),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DataCell(
                        entry.ok
                            ? StatusBadge(
                                entry.result == 'unchanged'
                                    ? 'без изменений'
                                    : 'успех',
                                tone: BadgeTone.good,
                              )
                            : StatusBadge(entry.result, tone: BadgeTone.danger),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        if (!_loading && _error == null && (_entries ?? []).isEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Записей нет: изменяющих действий ещё не было',
            style: TextStyle(color: brandOf(context).textMuted),
          ),
        ],
      ],
    );
  }

  void _showEntry(AuditEntry entry) {
    final p = brandOf(context);
    final arguments = entry.arguments is Map || entry.arguments is List
        ? const JsonEncoder.withIndent('  ').convert(entry.arguments)
        : '${entry.arguments}';
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Запись №${entry.id}'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                KeyValueGrid(
                  itemWidth: 200,
                  items: [
                    ('Когда', formatDate(entry.at)),
                    ('Пользователь ОС', entry.osUser),
                    ('Роль базы', entry.dbUser),
                    ('Команда', entry.command),
                    ('Результат', entry.result),
                  ],
                ),
                const SizedBox(height: 12),
                Text('Причина', style: TextStyle(color: p.textMuted)),
                Text(entry.reason ?? '—'),
                const SizedBox(height: 12),
                Text('Аргументы', style: TextStyle(color: p.textMuted)),
                const SizedBox(height: 4),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.border),
                  ),
                  child: SelectableText(
                    arguments,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  String _argumentSummary(Object? arguments) {
    if (arguments is Map) {
      return arguments.entries.map((e) => '${e.key}=${e.value}').join(', ');
    }
    return '${arguments ?? ''}';
  }
}
