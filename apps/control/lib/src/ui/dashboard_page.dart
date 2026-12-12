import 'package:backpeer_control/src/format.dart';
import 'package:backpeer_control/src/state/control_controller.dart';
import 'package:backpeer_control/src/theme/brand.dart';
import 'package:backpeer_control/src/ui/navigation.dart';
import 'package:backpeer_control/src/ui/widgets.dart';
import 'package:control/control.dart';
import 'package:material_ui/material_ui.dart';

/// «Обзор»: сводка координатора и последние команды приложения.
final class DashboardPage extends StatefulWidget {
  const new({
    required this.api,
    required this.controller,
    required this.onNavigate,
    super.key,
  });

  final AdminApi api;
  final ControlController controller;
  final ValueChanged<ControlPage> onNavigate;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

final class _DashboardPageState extends State<DashboardPage> {
  Future<AdminStats>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DashboardPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api) _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.stats();
    });
  }

  Future<void> _check() async {
    try {
      await widget.api.stats();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Связь с координатором есть')),
      );
      _load();
    } on Object catch (e) {
      if (!mounted) return;
      await showFailure(context, e, title: 'Проверка связи');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        PageHeader(
          title: 'Обзор',
          subtitle: 'Сводка координатора по данным coordinator admin stats',
          actions: [
            OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Обновить'),
            ),
          ],
        ),
        FutureBuilder<AdminStats>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const LoadingBox(label: 'Запрашиваю сводку…');
            }
            if (snapshot.hasError) {
              return ErrorBox(
                message: 'Сводка не получена',
                details: '${snapshot.error}',
                onRetry: _load,
              );
            }
            final stats = snapshot.data!;
            return _DashboardBody(
              stats: stats,
              controller: widget.controller,
              onNavigate: widget.onNavigate,
              onCheck: _check,
            );
          },
        ),
      ],
    );
  }

  @override
  void dispose() {
    // FutureBuilder отменит подписку сам; соединение закрывает контроллер.
    super.dispose();
  }
}

final class _DashboardBody extends StatelessWidget {
  const new({
    required this.stats,
    required this.controller,
    required this.onNavigate,
    required this.onCheck,
  });

  final AdminStats stats;
  final ControlController controller;
  final ValueChanged<ControlPage> onNavigate;
  final Future<void> Function() onCheck;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _stat(
              'Учётные записи',
              formatInt(stats.accounts),
              'заблокировано ${stats.accountsBlocked}',
              Icons.people_outline,
              tone: stats.accountsBlocked > 0 ? BadgeTone.warning : null,
            ),
            _stat(
              'Устройства',
              formatInt(stats.devicesActive),
              'действующие',
              Icons.devices_outlined,
            ),
            _stat(
              'Хранители в сети',
              '${stats.nodesOnline} из ${stats.nodes}',
              'исключено ${stats.nodesExcluded}, испытательный '
                  'срок ${stats.nodesOnProbation}',
              Icons.dns_outlined,
              tone: stats.nodesOnline < stats.nodes
                  ? BadgeTone.warning
                  : BadgeTone.good,
            ),
            _stat(
              'Ёмкость хранителей',
              formatBytes(stats.capacityBytes),
              'суммарно по узлам',
              Icons.storage_outlined,
            ),
            _stat(
              'Данные учётных записей',
              formatBytes(stats.objectBytes),
              'снимки и индексы',
              Icons.inventory_2_outlined,
            ),
            _stat(
              'Фрагменты',
              formatBytes(stats.fragmentBytes),
              'на дисках хранителей',
              Icons.grid_view_outlined,
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Panel(
                title: 'Сегменты',
                child: Column(
                  children: [
                    for (final entry in stats.segments.entries)
                      _SegmentRow(
                        state: segmentStateName(entry.key),
                        count: entry.value,
                      ),
                    if (stats.segments.isEmpty)
                      Text(
                        'Сегментов пока нет',
                        style: TextStyle(color: p.textMuted),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Panel(
                title: 'Сохранённые фрагменты',
                child: _StoredHistogram(data: stats.segmentsByStoredFragments),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Panel(
                title: 'Подключение',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    KeyValueGrid(
                      items: [
                        ('Сервер', controller.settings.host),
                        ('Пользователь', controller.settings.username),
                        (
                          'Отпечаток',
                          controller.settings.hostKeyFingerprint.isEmpty
                              ? 'не сохранён'
                              : controller.settings.hostKeyFingerprint,
                        ),
                        (
                          'Координатор',
                          controller.settings.dockerContainer.isEmpty
                              ? 'напрямую на сервере'
                              : 'контейнер '
                                    '${controller.settings.dockerContainer}',
                        ),
                        ('Подключено', formatDate(controller.connectedAt)),
                      ],
                      itemWidth: 230,
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: onCheck,
                      icon: const Icon(Icons.network_check, size: 17),
                      label: const Text('Проверить связь'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Panel(
                title: 'Быстрые действия',
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => onNavigate(ControlPage.accounts),
                      child: const Text('Найти учётную запись'),
                    ),
                    OutlinedButton(
                      onPressed: () => onNavigate(ControlPage.nodes),
                      child: const Text('Список хранителей'),
                    ),
                    OutlinedButton(
                      onPressed: () => onNavigate(ControlPage.network),
                      child: const Text('Relay и ремонт'),
                    ),
                    OutlinedButton(
                      onPressed: () => onNavigate(ControlPage.journal),
                      child: const Text('Журнал оператора'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'Последние команды',
          actions: [
            TextButton(
              onPressed: () => onNavigate(ControlPage.system),
              child: const Text('Все команды'),
            ),
          ],
          child: _RecentCommands(entries: controller.history),
        ),
      ],
    );
  }

  Widget _stat(
    String label,
    String value,
    String hint,
    IconData icon, {
    BadgeTone? tone,
  }) => SizedBox(
    width: 235,
    child: StatTile(
      label: label,
      value: value,
      hint: hint,
      icon: icon,
      tone: tone,
    ),
  );
}

final class _SegmentRow extends StatelessWidget {
  const new({required this.state, required this.count});

  final String state;
  final int count;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Text(state, style: TextStyle(color: p.text)),
          ),
          Text(
            formatInt(count),
            style: TextStyle(
              color: p.text,
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
        ],
      ),
    );
  }
}

final class _StoredHistogram extends StatelessWidget {
  const new({required this.data});

  final Map<String, int> data;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    if (data.isEmpty) {
      return Text(
        'Нет сохранённых сегментов',
        style: TextStyle(color: p.textMuted),
      );
    }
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
                    entry.key,
                    style: TextStyle(color: p.textMuted, fontSize: 12),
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
                SizedBox(
                  width: 40,
                  child: Text(
                    '${entry.value}',
                    textAlign: TextAlign.right,
                    style: TextStyle(color: p.text, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

final class _RecentCommands extends StatelessWidget {
  const new({required this.entries});

  final List<CommandHistoryEntry> entries;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    if (entries.isEmpty) {
      return Text('Команд ещё не было', style: TextStyle(color: p.textMuted));
    }
    return Column(
      children: [
        for (final entry in entries.take(6))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Icon(
                  entry.ok ? Icons.check_circle_outline : Icons.error_outline,
                  size: 16,
                  color: entry.ok ? p.good : p.danger,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(entry.title)),
                Text(
                  formatDate(entry.at),
                  style: TextStyle(color: p.textMuted, fontSize: 11.5),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 56,
                  child: Text(
                    formatDuration(entry.duration),
                    textAlign: TextAlign.right,
                    style: TextStyle(color: p.textMuted, fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
