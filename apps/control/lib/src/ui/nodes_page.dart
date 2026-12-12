import 'dart:async';

import 'package:backpeer_control/src/format.dart';
import 'package:backpeer_control/src/theme/brand.dart';
import 'package:backpeer_control/src/ui/widgets.dart';
import 'package:control/control.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Хранители: список узлов, карточка узла, исключение и возврат.
final class NodesPage extends StatefulWidget {
  const new({required this.api, super.key});

  final AdminApi api;

  @override
  State<NodesPage> createState() => _NodesPageState();
}

final class _NodesPageState extends State<NodesPage> {
  final _filter = TextEditingController();
  final _account = TextEditingController();
  List<NodeInfo>? _nodes;
  NodeInfo? _selected;
  NodeInfo? _detail;
  bool _loading = true;
  bool _loadingDetail = false;
  String? _error;
  String? _detailError;
  String _status = 'all';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _filter.dispose();
    _account.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final nodes = await widget.api.listNodes(
        account: _account.text.trim().isEmpty ? null : _account.text,
      );
      if (!mounted) return;
      setState(() {
        _nodes = nodes;
        _loading = false;
        if (_selected != null) {
          NodeInfo? found;
          for (final node in nodes) {
            if (node.nodeId == _selected!.nodeId) {
              found = node;
              break;
            }
          }
          _selected = found;
          if (found == null) _detail = null;
        }
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _describe(e);
      });
    }
  }

  Future<void> _open(NodeInfo node) async {
    setState(() {
      _selected = node;
      _detail = null;
      _detailError = null;
      _loadingDetail = true;
    });
    try {
      final detail = await widget.api.showNode(node.nodeId);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loadingDetail = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingDetail = false;
        _detailError = _describe(e);
      });
    }
  }

  Future<void> _setExcluded(NodeInfo node, {required bool exclude}) async {
    final reason = await askReason(
      context,
      title: exclude ? 'Исключить узел' : 'Вернуть узел',
      target: '${shortId(node.nodeId)} · ${node.ownerLogin ?? node.ownerId}',
      action: exclude ? 'Исключить' : 'Вернуть',
      warning: exclude
          ? 'Узел перестанет получать новые фрагменты. Уже лежащие '
                'фрагменты остаются; перенос — отдельная операция.'
          : 'Узел снова сможет получать фрагменты при размещении.',
      danger: exclude,
    );
    if (reason == null) return;
    try {
      final outcome = exclude
          ? await widget.api.excludeNode(node.nodeId, reason: reason)
          : await widget.api.includeNode(node.nodeId, reason: reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(outcome.changed ? 'Готово' : 'Изменений нет')),
      );
      await _load();
      if (_selected != null) await _open(_selected!);
    } on Object catch (e) {
      if (!mounted) return;
      await showFailure(
        context,
        e,
        title: exclude ? 'Исключение узла' : 'Возврат узла',
      );
    }
  }

  String _describe(Object e) {
    if (e is AdminCommandException) return e.message;
    if (e is AdminProtocolException) return e.message;
    return '$e';
  }

  List<NodeInfo> get _visible {
    final text = _filter.text.trim().toLowerCase();
    return [
      for (final node in _nodes ?? const <NodeInfo>[])
        if (_matchesStatus(node) &&
            (text.isEmpty ||
                node.nodeId.toLowerCase().contains(text) ||
                (node.ownerLogin ?? '').toLowerCase().contains(text) ||
                node.software.toLowerCase().contains(text)))
          node,
    ];
  }

  bool _matchesStatus(NodeInfo node) => switch (_status) {
    'online' => node.online,
    'offline' => !node.online && !node.removed,
    'excluded' => node.excluded,
    'probation' => node.onProbation,
    _ => true,
  };

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
          child: PageHeader(
            title: 'Хранители',
            subtitle: 'Узлы сети, ёмкость, аудиты и доступность',
            actions: [
              OutlinedButton.icon(
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh, size: 17),
                label: const Text('Обновить'),
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final left = constraints.maxWidth < 900
                    ? constraints.maxWidth * 0.52
                    : 610.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: left, child: _listPanel()),
                    const SizedBox(width: 16),
                    Expanded(child: _detailPanel()),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _listPanel() {
    final p = brandOf(context);
    final visible = _visible;
    return Panel(
      fill: true,
      title: 'Узлы${_nodes == null ? '' : ' (${_nodes!.length})'}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 430;
              final filter = TextField(
                controller: _filter,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Фильтр',
                  hintText: 'id, владелец, версия',
                  prefixIcon: Icon(Icons.search, size: 18),
                ),
              );
              final status = DropdownButtonFormField<String>(
                initialValue: _status,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Статус'),
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('Все')),
                  DropdownMenuItem(value: 'online', child: Text('В сети')),
                  DropdownMenuItem(value: 'offline', child: Text('Не в сети')),
                  DropdownMenuItem(
                    value: 'excluded',
                    child: Text('Исключённые'),
                  ),
                  DropdownMenuItem(
                    value: 'probation',
                    child: Text('Испытательный'),
                  ),
                ],
                onChanged: (value) => setState(() => _status = value ?? 'all'),
              );
              if (narrow) {
                return Column(
                  children: [filter, const SizedBox(height: 8), status],
                );
              }
              return Row(
                children: [
                  Expanded(child: filter),
                  const SizedBox(width: 8),
                  SizedBox(width: 150, child: status),
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 430;
              final field = TextField(
                controller: _account,
                decoration: const InputDecoration(
                  labelText: 'Только учётная запись',
                  hintText: 'имя или ключ (необязательно)',
                ),
                onSubmitted: (_) => unawaited(_load()),
              );
              final button = OutlinedButton(
                onPressed: _load,
                child: const Text('Показать'),
              );
              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [field, const SizedBox(height: 8), button],
                );
              }
              return Row(
                children: [
                  Expanded(child: field),
                  const SizedBox(width: 8),
                  button,
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _loading
                ? const SingleChildScrollView(
                    child: LoadingBox(label: 'Запрашиваю узлы…'),
                  )
                : _error != null
                ? SingleChildScrollView(
                    child: ErrorBox(
                      message: 'Список узлов не получен',
                      details: _error,
                      onRetry: _load,
                    ),
                  )
                : visible.isEmpty
                ? const SingleChildScrollView(
                    child: EmptyBox(
                      title: 'Нет узлов по фильтру',
                      message: 'Измените фильтр или статус.',
                      icon: Icons.dns_outlined,
                    ),
                  )
                : ListView.separated(
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final node = visible[index];
                      final active = _selected?.nodeId == node.nodeId;
                      final owner = node.ownerLogin ?? shortId(node.ownerId);
                      final free = formatBytes(node.freeBytes);
                      return Material(
                        color: active ? p.accentSoft : p.surface2,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => _open(node),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            shortId(node.nodeId),
                                            style: const TextStyle(
                                              fontFamily: 'monospace',
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          _statusBadge(node),
                                          if (node.onProbation)
                                            const StatusBadge(
                                              'испытательный',
                                              tone: BadgeTone.info,
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '$owner · $free свободно'
                                        ' · ${node.software}',
                                        style: TextStyle(
                                          color: p.textMuted,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  formatRelative(node.lastHeartbeatAt),
                                  style: TextStyle(
                                    color: p.textMuted,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _detailPanel() {
    if (_selected == null) {
      return const Panel(
        fill: true,
        child: EmptyBox(
          title: 'Выберите узел',
          message:
              'Слева — список хранителей. Карточка покажет ёмкость, '
              'аудиты, адреса и действие «исключить / вернуть».',
          icon: Icons.dns_outlined,
        ),
      );
    }
    if (_loadingDetail) {
      return const Panel(
        fill: true,
        child: SingleChildScrollView(child: LoadingBox()),
      );
    }
    if (_detailError != null) {
      return Panel(
        fill: true,
        child: SingleChildScrollView(
          child: ErrorBox(
            message: 'Не удалось загрузить узел',
            details: _detailError,
            onRetry: () => _open(_selected!),
          ),
        ),
      );
    }
    final node = _detail;
    if (node == null) return const SizedBox.shrink();
    return SingleChildScrollView(child: _nodeDetail(node));
  }

  Widget _nodeDetail(NodeInfo node) {
    final p = brandOf(context);
    final fragments = plural(
      node.storedFragments,
      'фрагмент',
      'фрагмента',
      'фрагментов',
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final title = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        node.ownerLogin ?? 'узел',
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Flexible(child: MonoText(shortId(node.nodeId))),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Скопировать node_id',
                            onPressed: () {
                              unawaited(
                                Clipboard.setData(
                                  ClipboardData(text: node.nodeId),
                                ),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('node_id скопирован'),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy, size: 15),
                          ),
                        ],
                      ),
                    ],
                  );
                  final Widget? action = node.removed
                      ? null
                      : node.excluded
                      ? OutlinedButton.icon(
                          onPressed: () => _setExcluded(node, exclude: false),
                          icon: const Icon(Icons.playlist_add_check, size: 17),
                          label: const Text('Вернуть в размещение'),
                        )
                      : FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: p.danger,
                          ),
                          onPressed: () => _setExcluded(node, exclude: true),
                          icon: const Icon(Icons.block, size: 17),
                          label: const Text('Исключить'),
                        );
                  if (action == null) return title;
                  if (constraints.maxWidth < 360) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        title,
                        const SizedBox(height: 10),
                        Align(alignment: Alignment.centerLeft, child: action),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: title),
                      const SizedBox(width: 10),
                      action,
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _statusBadge(node),
                  if (node.onProbation)
                    const StatusBadge(
                      'испытательный срок',
                      tone: BadgeTone.info,
                    ),
                  if (node.excluded)
                    const StatusBadge('исключён', tone: BadgeTone.warning),
                  if (node.removed)
                    const StatusBadge('удалён', tone: BadgeTone.danger),
                ],
              ),
              if (node.excludedReason != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.warningSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Причина исключения: ${node.excludedReason}',
                    style: TextStyle(color: p.warning, fontSize: 12.5),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              KeyValueGrid(
                items: [
                  ('Ёмкость', formatBytes(node.capacityBytes)),
                  ('Свободно', formatBytes(node.freeBytes)),
                  ('Доступность', formatPercent(node.availability)),
                  ('Репутация', node.reputation.toStringAsFixed(3)),
                  ('Аудиты', '${node.auditsPassed} / ${node.auditsFailed}'),
                  ('Провалов в окне', '${node.auditWindowFailures}'),
                  (
                    'Задержка аудита',
                    node.auditLatencyMs == null
                        ? '—'
                        : '${node.auditLatencyMs} мс',
                  ),
                  ('Последний аудит', formatDate(node.lastAuditAt)),
                  ('Зарегистрирован', formatDate(node.registeredAt)),
                  ('Heartbeat', formatDate(node.lastHeartbeatAt)),
                  ('Версия', node.software),
                  ('Подсеть', node.subnet ?? '—'),
                ],
              ),
              if (node.storedFragments > 0) ...[
                const SizedBox(height: 14),
                Text(
                  'На узле: $fragments · ${formatBytes(node.storedBytes)}',
                  style: TextStyle(color: p.textMuted, fontSize: 12.5),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'Адреса',
          child: node.endpoints.isEmpty
              ? Text(
                  'Адресов нет — узел выходит через relay или не сообщил их',
                  style: TextStyle(color: p.textMuted),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final endpoint in node.endpoints)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: MonoText(endpoint),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'Идентификаторы',
          child: KeyValueGrid(
            itemWidth: 300,
            items: [('node_id', node.nodeId), ('account_id', node.ownerId)],
          ),
        ),
      ],
    );
  }

  Widget _statusBadge(NodeInfo node) {
    if (node.removed) {
      return const StatusBadge('удалён', tone: BadgeTone.danger);
    }
    if (node.excluded) {
      return const StatusBadge('исключён', tone: BadgeTone.warning);
    }
    if (node.online) return const StatusBadge('в сети', tone: BadgeTone.good);
    return const StatusBadge('не в сети');
  }
}
