import 'dart:async';

import 'package:backpeer_control/src/format.dart';
import 'package:backpeer_control/src/theme/brand.dart';
import 'package:backpeer_control/src/ui/widgets.dart';
import 'package:control/control.dart';
import 'package:material_ui/material_ui.dart';

/// «Сеть и данные»: метрики relay и ремонта.
final class NetworkPage extends StatefulWidget {
  const new({required this.api, super.key});

  final AdminApi api;

  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

final class _NetworkPageState extends State<NetworkPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PageHeader(
                title: 'Сеть и данные',
                subtitle: 'Relay, трафик по способам и ремонт фрагментов',
              ),
              TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: const [
                  Tab(text: 'Relay'),
                  Tab(text: 'Ремонт'),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _RelayTab(api: widget.api),
              _RepairTab(api: widget.api),
            ],
          ),
        ),
      ],
    );
  }
}

final class _RelayTab extends StatefulWidget {
  const new({required this.api});

  final AdminApi api;

  @override
  State<_RelayTab> createState() => _RelayTabState();
}

final class _RelayTabState extends State<_RelayTab>
    with AutomaticKeepAliveClientMixin {
  int _days = 7;
  RelayStats? _stats;
  bool _loading = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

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
      final stats = await widget.api.relayStats(days: _days);
      if (!mounted) return;
      setState(() {
        _stats = stats;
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
    super.build(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            SizedBox(
              width: 160,
              child: DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: _days,
                decoration: const InputDecoration(labelText: 'Период'),
                items: const [
                  DropdownMenuItem(value: 7, child: Text('7 дней')),
                  DropdownMenuItem(value: 30, child: Text('30 дней')),
                  DropdownMenuItem(value: 90, child: Text('90 дней')),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _days = value);
                  unawaited(_load());
                },
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Обновить'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const LoadingBox(label: 'Запрашиваю метрики relay…')
        else if (_error != null)
          ErrorBox(
            message: 'Метрики relay не получены',
            details: _error,
            onRetry: _load,
          )
        else if (_stats != null)
          _relayBody(_stats!),
      ],
    );
  }

  Widget _relayBody(RelayStats stats) {
    final p = brandOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
              width: 230,
              child: StatTile(
                label: 'Relay-серверы',
                value: '${stats.relays.length}',
                hint: 'с отчётами за ${stats.days} дн',
                icon: Icons.hub_outlined,
              ),
            ),
            SizedBox(
              width: 230,
              child: StatTile(
                label: 'Узлы на relay',
                value: '${stats.nodesOnRelay}',
                hint: 'действующий пропуск',
                icon: Icons.dns_outlined,
              ),
            ),
            SizedBox(
              width: 230,
              child: StatTile(
                label: 'Учётные записи relay',
                value: '${stats.accountsUsingRelay}',
                hint: 'хотя бы один сеанс',
                icon: Icons.people_outline,
              ),
            ),
            SizedBox(
              width: 230,
              child: StatTile(
                label: 'Доля relay',
                value: stats.relayShare == null
                    ? '—'
                    : formatPercent(stats.relayShare!),
                hint: 'в трафике фрагментов',
                icon: Icons.swap_horiz,
                tone: (stats.relayShare ?? 0) > 0.5 ? BadgeTone.warning : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        TablePanel(
          title: 'Relay',
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Relay')),
              DataColumn(label: Text('Слушатели')),
              DataColumn(label: Text('Сеансы')),
              DataColumn(label: Text('Открыто')),
              DataColumn(label: Text('Трафик')),
              DataColumn(label: Text('Узлов')),
              DataColumn(label: Text('Последний отчёт')),
            ],
            rows: [
              for (final relay in stats.relays)
                DataRow(
                  cells: [
                    DataCell(Text(relay.relay)),
                    DataCell(Text('${relay.listeners}')),
                    DataCell(Text('${relay.sessions}')),
                    DataCell(Text('${relay.sessionsOpened}')),
                    DataCell(Text(formatBytes(relay.bytes))),
                    DataCell(Text('${relay.nodesAssigned}')),
                    DataCell(Text(formatDate(relay.lastReportAt))),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TablePanel(
          title: 'Трафик по способам',
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Способ')),
              DataColumn(label: Text('Байты')),
              DataColumn(label: Text('Соединения')),
              DataColumn(label: Text('Учётные записи')),
            ],
            rows: [
              for (final entry in stats.traffic.entries)
                DataRow(
                  cells: [
                    DataCell(Text(_methodName(entry.key))),
                    DataCell(Text(formatBytes(entry.value.bytes))),
                    DataCell(Text(formatInt(entry.value.connections))),
                    DataCell(Text('${entry.value.accounts}')),
                  ],
                ),
            ],
          ),
        ),
        if (stats.relays.isEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Отчётов relay за период нет. Узлы без входящих могут выходить '
            'напрямую или через другие способы.',
            style: TextStyle(color: p.textMuted, fontSize: 12),
          ),
        ],
      ],
    );
  }

  String _methodName(String value) => switch (value) {
    'direct' => 'прямое TCP',
    'udp' => 'UDP после сведения',
    'relay' => 'relay',
    _ => value,
  };
}

final class _RepairTab extends StatefulWidget {
  const new({required this.api});

  final AdminApi api;

  @override
  State<_RepairTab> createState() => _RepairTabState();
}

final class _RepairTabState extends State<_RepairTab>
    with AutomaticKeepAliveClientMixin {
  int _hours = 24;
  RepairStats? _stats;
  bool _loading = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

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
      final stats = await widget.api.repairStats(hours: _hours);
      if (!mounted) return;
      setState(() {
        _stats = stats;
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
    super.build(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            SizedBox(
              width: 160,
              child: DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: _hours,
                decoration: const InputDecoration(labelText: 'Период'),
                items: const [
                  DropdownMenuItem(value: 24, child: Text('24 часа')),
                  DropdownMenuItem(value: 168, child: Text('7 дней')),
                  DropdownMenuItem(value: 720, child: Text('30 дней')),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _hours = value);
                  unawaited(_load());
                },
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Обновить'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const LoadingBox(label: 'Запрашиваю метрики ремонта…')
        else if (_error != null)
          ErrorBox(
            message: 'Метрики ремонта не получены',
            details: _error,
            onRetry: _load,
          )
        else if (_stats != null)
          _repairBody(_stats!),
      ],
    );
  }

  Widget _repairBody(RepairStats stats) {
    final p = brandOf(context);
    final traffic = stats.traffic;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _tile('Хранимые данные', formatBytes(stats.storedDataBytes)),
            _tile('Очередь ремонта', '${stats.queue.segments}'),
            _tile(
              'Минимум живых',
              stats.minLive == null ? '—' : '${stats.minLive}',
              tone: (stats.minLive ?? 20) < 16 ? BadgeTone.warning : null,
            ),
            _tile('Потерянные узлы', '${stats.nodesLost}'),
            _tile('Задания сейчас', '${stats.jobs.running}'),
            _tile('Восстановлено', '${stats.fragmentsRestored}'),
            _tile(
              'Трафик на ТБ/сутки',
              traffic.bytesPerTbPerDay == null
                  ? '—'
                  : formatBytes(traffic.bytesPerTbPerDay!),
              hint: 'модель ${formatBytes(traffic.modelBytesPerTbPerDay)}',
            ),
            _tile('Переносы', '${stats.relocations.running}'),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Panel(
                title: 'Очередь по числу живых',
                child: stats.queue.byLive.isEmpty
                    ? Text(
                        'Очередь пуста',
                        style: TextStyle(color: p.textMuted),
                      )
                    : _QueueBars(data: stats.queue.byLive),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Panel(
                title: 'Задания за период',
                child: KeyValueGrid(
                  itemWidth: 150,
                  items: [
                    ('В работе', '${stats.jobs.running}'),
                    ('Проверка', '${stats.jobs.verifying}'),
                    ('Готово', '${stats.jobs.done}'),
                    ('Ошибки', '${stats.jobs.failed}'),
                    ('Провал аудита', '${stats.fragmentsFailedAudit}'),
                    ('Отложено', '${stats.executorsSuspended}'),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'Трафик ремонта',
          child: KeyValueGrid(
            items: [
              ('Запланировано', formatBytes(traffic.plannedBytes)),
              ('Скачано', formatBytes(traffic.downloadedBytes)),
              ('Загружено', formatBytes(traffic.uploadedBytes)),
              (
                'На ТБ в сутки',
                traffic.bytesPerTbPerDay == null
                    ? '—'
                    : formatBytes(traffic.bytesPerTbPerDay!),
              ),
              (
                'Модель на ТБ в сутки',
                formatBytes(traffic.modelBytesPerTbPerDay),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'Перенос фрагментов',
          child: KeyValueGrid(
            items: [
              ('Уходят из сети', '${stats.relocations.nodesLeaving}'),
              ('В работе', '${stats.relocations.running}'),
              ('Готово', '${stats.relocations.done}'),
              ('Ошибки', '${stats.relocations.failed}'),
              ('Загружено', formatBytes(stats.relocations.uploadedBytes)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tile(String label, String value, {String? hint, BadgeTone? tone}) =>
      SizedBox(
        width: 200,
        child: StatTile(label: label, value: value, hint: hint, tone: tone),
      );
}

final class _QueueBars extends StatelessWidget {
  const new({required this.data});

  final Map<String, int> data;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    final entries = data.entries.toList()
      ..sort((a, b) => int.parse(a.key).compareTo(int.parse(b.key)));
    final max = entries.map((e) => e.value).reduce((a, b) => a > b ? a : b);
    return Column(
      children: [
        for (final entry in entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 44,
                  child: Text(
                    '${entry.key} живых',
                    style: TextStyle(color: p.textMuted, fontSize: 11.5),
                  ),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: max == 0 ? 0 : entry.value / max,
                      minHeight: 8,
                      backgroundColor: p.surface2,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text('${entry.value}', style: TextStyle(color: p.text)),
              ],
            ),
          ),
      ],
    );
  }
}
