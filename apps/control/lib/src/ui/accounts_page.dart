import 'dart:async';

import 'package:backpeer_control/src/format.dart';
import 'package:backpeer_control/src/theme/brand.dart';
import 'package:backpeer_control/src/ui/widgets.dart';
import 'package:control/control.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Учётные записи: поиск, карточка, блокировка и отзыв устройств.
final class AccountsPage extends StatefulWidget {
  const new({required this.api, super.key});

  final AdminApi api;

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

final class _AccountsPageState extends State<AccountsPage> {
  final _query = TextEditingController();
  List<AccountSummary>? _results;
  List<AccountSummary> _all = const [];
  int _total = 0;
  bool _loadingList = true;
  bool _loadingMore = false;
  String? _listError;
  AccountSummary? _selected;
  AccountDetail? _detail;
  bool _searching = false;
  bool _loadingDetail = false;
  String? _searchError;
  String? _detailError;

  @override
  void initState() {
    super.initState();
    unawaited(_loadList());
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadList({bool more = false}) async {
    if (more && (_loadingMore || _all.length >= _total)) return;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loadingList = true;
        _listError = null;
      }
    });
    try {
      final page = await widget.api.listAccounts(
        offset: more ? _all.length : 0,
      );
      if (!mounted) return;
      setState(() {
        _all = more ? [..._all, ...page.accounts] : page.accounts;
        _total = page.total;
        _loadingList = false;
        _loadingMore = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingList = false;
        _loadingMore = false;
        _listError = _describe(e);
      });
    }
  }

  void _showAll() {
    _query.clear();
    setState(() {
      _results = null;
      _searchError = null;
    });
    if (_all.isEmpty) unawaited(_loadList());
  }

  Future<void> _search() async {
    final text = _query.text.trim();
    if (text.isEmpty) {
      _showAll();
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
      _results = null;
      _selected = null;
      _detail = null;
      _detailError = null;
    });
    try {
      final found = await widget.api.findAccounts(text);
      if (!mounted) return;
      setState(() {
        _results = found;
        _searching = false;
      });
      if (found.length == 1) await _open(found.single);
      if (found.isEmpty && mounted) {
        setState(() => _searchError = 'Ничего не найдено');
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchError = _describe(e);
      });
    }
  }

  Future<void> _open(AccountSummary summary) async {
    setState(() {
      _selected = summary;
      _detail = null;
      _detailError = null;
      _loadingDetail = true;
    });
    try {
      final detail = await widget.api.showAccount(summary.accountId);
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

  Future<void> _refreshDetail() async {
    final selected = _selected;
    if (selected != null) await _open(selected);
  }

  Future<void> _setBlocked(AccountDetail account, {required bool block}) async {
    final name = account.login ?? shortId(account.accountId);
    final reason = await askReason(
      context,
      title: block ? 'Заблокировать учётную запись' : 'Разблокировать запись',
      target: '$name · ${shortId(account.accountId)}',
      action: block ? 'Заблокировать' : 'Разблокировать',
      warning: block
          ? 'Новые операции учётной записи будут запрещены. Данные не '
                'удаляются, блокировку можно снять.'
          : 'Учётная запись снова сможет выполнять операции.',
      danger: block,
    );
    if (reason == null) return;
    try {
      final outcome = block
          ? await widget.api.blockAccount(account.accountId, reason: reason)
          : await widget.api.unblockAccount(account.accountId, reason: reason);
      if (!mounted) return;
      _say(outcome.changed ? 'Готово' : 'Уже было так — изменений нет');
      await _refreshDetail();
      await _loadList();
    } on Object catch (e) {
      if (!mounted) return;
      await showFailure(context, e, title: 'Блокировка учётной записи');
    }
  }

  Future<void> _revoke(DeviceInfo device) async {
    final reason = await askReason(
      context,
      title: 'Отозвать устройство',
      target: device.deviceId,
      action: 'Отозвать',
      warning:
          'Устройство больше не получит талонов. Уже выданные талоны '
          'истекают в течение часа. Это действие не подписывается ключом '
          'учётной записи — узлы узнают об отзыве позже.',
    );
    if (reason == null) return;
    try {
      final outcome = await widget.api.revokeDevice(
        device.deviceId,
        reason: reason,
      );
      if (!mounted) return;
      _say(outcome.changed ? 'Устройство отозвано' : 'Уже отозвано');
      await _refreshDetail();
    } on Object catch (e) {
      if (!mounted) return;
      await showFailure(context, e, title: 'Отзыв устройства');
    }
  }

  Future<void> _delete(AccountDetail account) async {
    final name = account.login ?? shortId(account.accountId);
    final reason = await askReason(
      context,
      title: 'Удалить учётную запись',
      target: '$name · ${shortId(account.accountId)}',
      action: 'Удалить навсегда',
      warning:
          'Будут удалены метаданные, устройства, снимки и индексы, '
          'а также узлы этой учётной записи. Если она была хранителем, '
          'чужие фрагменты на её узлах будут поставлены на ремонт. '
          'Физические фрагменты на дисках удалённого хранителя нужно '
          'стереть вручную; на чужих узлах они удаляются после сверки. '
          'Действие необратимо.',
    );
    if (reason == null) return;
    try {
      final result = await widget.api.deleteAccount(
        account.accountId,
        reason: reason,
      );
      if (!mounted) return;
      setState(() {
        _selected = null;
        _detail = null;
        _detailError = null;
      });
      final repair = result.segmentsRepairing == 0
          ? ''
          : ', на ремонт поставлено сегментов: ${result.segmentsRepairing}';
      _say(
        'Удалено: устройств ${result.devices}, объектов ${result.objects}, '
        'сегментов ${result.segments}, узлов ${result.nodes}$repair',
      );
      await _loadList();
    } on Object catch (e) {
      if (!mounted) return;
      await showFailure(context, e, title: 'Удаление учётной записи');
    }
  }

  void _say(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  String _describe(Object e) {
    if (e is AdminCommandException) return e.message;
    if (e is AdminProtocolException) return e.message;
    return '$e';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
          child: PageHeader(
            title: 'Пользователи',
            subtitle: 'Поиск по имени или полному ключу, устройства и узлы',
            actions: [
              if (_selected != null)
                OutlinedButton.icon(
                  onPressed: _refreshDetail,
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
                final left = constraints.maxWidth < 700
                    ? constraints.maxWidth * 0.45
                    : 360.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: left, child: _searchPanel()),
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

  Widget _searchPanel() {
    final p = brandOf(context);
    final visible = _results ?? _all;
    final searching = _results != null;
    return SingleChildScrollView(
      child: Panel(
        title: searching
            ? 'Результаты (${_results!.length})'
            : 'Учётные записи ($_total)',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _query,
              onSubmitted: (_) => _search(),
              decoration: const InputDecoration(
                labelText: 'Имя или ключ',
                hintText: 'ivan или 64 hex-символа',
                prefixIcon: Icon(Icons.search, size: 18),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _searching ? null : _search,
                    icon: _searching
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search, size: 17),
                    label: const Text('Найти'),
                  ),
                ),
                if (searching) ...[
                  const SizedBox(width: 8),
                  TextButton(onPressed: _showAll, child: const Text('Все')),
                ],
              ],
            ),
            if (_searchError != null) ...[
              const SizedBox(height: 10),
              ErrorBox(message: _searchError!),
            ],
            if (!searching && _listError != null) ...[
              const SizedBox(height: 10),
              ErrorBox(
                message: 'Список учётных записей не получен',
                details: _listError,
                onRetry: _loadList,
              ),
            ],
            const Divider(height: 24),
            if (!searching && _loadingList)
              const LoadingBox(label: 'Запрашиваю учётные записи…')
            else if (!searching && _listError != null)
              const SizedBox.shrink()
            else if (visible.isEmpty)
              Text(
                searching ? 'Ничего не найдено' : 'Учётных записей нет',
                style: TextStyle(color: p.textMuted),
              )
            else ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) => _accountTile(visible[index]),
                ),
              ),
              if (!searching && _all.length < _total) ...[
                const SizedBox(height: 8),
                Text(
                  'Показано ${_all.length} из $_total',
                  style: TextStyle(color: p.textMuted, fontSize: 11.5),
                ),
                TextButton(
                  onPressed: _loadingMore
                      ? null
                      : () => unawaited(_loadList(more: true)),
                  child: _loadingMore
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Показать ещё'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _accountTile(AccountSummary item) {
    final p = brandOf(context);
    final active = _selected?.accountId == item.accountId;
    final details = [
      shortId(item.accountId),
      if (item.keyCopy) 'копия ключа',
      if (item.objectBytes > 0) formatBytes(item.objectBytes),
    ].join(' · ');
    return Material(
      color: active ? p.accentSoft : p.surface2,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _open(item),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.login ?? 'без имени',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (item.blocked)
                    const StatusBadge('заблокирована', tone: BadgeTone.danger),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                details,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.textMuted,
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                ),
              ),
              if (item.matchedBy != null)
                Text(
                  'совпадение: ${item.matchedBy}',
                  style: TextStyle(color: p.textMuted, fontSize: 11),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailPanel() {
    if (_selected == null) {
      return const Panel(
        child: EmptyBox(
          title: 'Выберите учётную запись',
          message:
              'Слева найдите запись по имени или ключу. Карточка '
              'покажет устройства, узлы, сегменты и действия.',
          icon: Icons.person_search_outlined,
        ),
      );
    }
    if (_loadingDetail) return const Panel(child: LoadingBox());
    if (_detailError != null) {
      return Panel(
        child: ErrorBox(
          message: 'Не удалось загрузить учётную запись',
          details: _detailError,
          onRetry: _refreshDetail,
        ),
      );
    }
    final detail = _detail;
    if (detail == null) return const SizedBox.shrink();
    return SingleChildScrollView(child: _accountDetail(detail));
  }

  Widget _accountDetail(AccountDetail account) {
    final p = brandOf(context);
    final name = account.login ?? 'без имени';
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
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            name,
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          if (account.blocked)
                            const StatusBadge(
                              'заблокирована',
                              tone: BadgeTone.danger,
                            )
                          else
                            const StatusBadge('активна', tone: BadgeTone.good),
                          if (account.keyCopy) const StatusBadge('копия ключа'),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Flexible(child: MonoText(shortId(account.accountId))),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Скопировать account_id',
                            onPressed: () {
                              unawaited(
                                Clipboard.setData(
                                  ClipboardData(text: account.accountId),
                                ),
                              );
                              _say('account_id скопирован');
                            },
                            icon: const Icon(Icons.copy, size: 15),
                          ),
                        ],
                      ),
                    ],
                  );
                  final action = account.blocked
                      ? OutlinedButton.icon(
                          onPressed: () => _setBlocked(account, block: false),
                          icon: const Icon(Icons.lock_open, size: 17),
                          label: const Text('Разблокировать'),
                        )
                      : FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: p.danger,
                          ),
                          onPressed: () => _setBlocked(account, block: true),
                          icon: const Icon(Icons.block, size: 17),
                          label: const Text('Заблокировать'),
                        );
                  if (constraints.maxWidth < 380) {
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
                      const SizedBox(width: 12),
                      action,
                    ],
                  );
                },
              ),
              if (account.blockedReason != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.dangerSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Причина блокировки: ${account.blockedReason}',
                    style: TextStyle(color: p.danger, fontSize: 12.5),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              KeyValueGrid(
                items: [
                  ('Создана', formatDate(account.createdAt)),
                  ('Заблокирована', formatDate(account.blockedAt)),
                  ('Последняя активность', formatDate(account.lastActivityAt)),
                  ('Объекты', formatBytes(account.objectBytes)),
                  ('Фрагменты', formatBytes(account.fragmentBytes)),
                  ('Копия ключа', account.keyCopy ? 'есть' : 'нет'),
                  (
                    'Снимки',
                    '${account.snapshots['count']} · '
                        '${formatBytes(account.snapshots['bytes'] ?? 0)}',
                  ),
                  (
                    'Индексы',
                    '${account.indexes['count']} · '
                        '${formatBytes(account.indexes['bytes'] ?? 0)}',
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: p.danger),
                  onPressed: () => _delete(account),
                  icon: const Icon(Icons.delete_outline, size: 17),
                  label: const Text('Удалить учётную запись'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TablePanel(
          title: 'Устройства (${account.devices.length})',
          child: DataTable(
            showCheckboxColumn: false,
            columns: const [
              DataColumn(label: Text('Устройство')),
              DataColumn(label: Text('Добавлено')),
              DataColumn(label: Text('Состояние')),
              DataColumn(label: Text('Отозвано')),
              DataColumn(label: Text('')),
            ],
            rows: [
              for (final device in account.devices)
                DataRow(
                  cells: [
                    DataCell(MonoText(shortId(device.deviceId))),
                    DataCell(Text(formatDate(device.addedAt))),
                    DataCell(
                      device.revoked
                          ? const StatusBadge(
                              'отозвано',
                              tone: BadgeTone.danger,
                            )
                          : const StatusBadge('активно', tone: BadgeTone.good),
                    ),
                    DataCell(
                      Text(
                        device.revoked
                            ? '${formatDate(device.revokedAt)} · '
                                  '${revocationSourceName(device.revokedBy)}'
                            : '—',
                      ),
                    ),
                    DataCell(
                      device.revoked
                          ? const SizedBox.shrink()
                          : TextButton(
                              onPressed: () => _revoke(device),
                              child: const Text('Отозвать'),
                            ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'Сегменты',
          child: account.segments.isEmpty
              ? Text('Сегментов нет', style: TextStyle(color: p.textMuted))
              : Wrap(
                  spacing: 18,
                  runSpacing: 10,
                  children: [
                    for (final entry in account.segments.entries)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            segmentStateName(entry.key),
                            style: TextStyle(
                              color: p.textMuted,
                              fontSize: 11.5,
                            ),
                          ),
                          Text(
                            formatInt(entry.value),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        TablePanel(
          title: 'Узлы (${account.nodes.length})',
          child: DataTable(
            showCheckboxColumn: false,
            columns: const [
              DataColumn(label: Text('Узел')),
              DataColumn(label: Text('Состояние')),
              DataColumn(label: Text('Ёмкость')),
              DataColumn(label: Text('Свободно')),
              DataColumn(label: Text('Репутация')),
              DataColumn(label: Text('Heartbeat')),
            ],
            rows: [
              for (final node in account.nodes)
                DataRow(
                  cells: [
                    DataCell(MonoText(shortId(node.nodeId))),
                    DataCell(_nodeStatusBadge(node)),
                    DataCell(Text(formatBytes(node.capacityBytes))),
                    DataCell(Text(formatBytes(node.freeBytes))),
                    DataCell(Text(node.reputation.toStringAsFixed(2))),
                    DataCell(Text(formatRelative(node.lastHeartbeatAt))),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _nodeStatusBadge(NodeInfo node) {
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
