import 'dart:async';

import 'package:app/l10n/app_localizations.dart';
import 'package:app/src/app_scope.dart';
import 'package:app/src/services/process_link.dart';
import 'package:app/src/ui/format.dart';
import 'package:app/src/ui/keeper/keeper_setup.dart';
import 'package:app/src/ui/screens/overview_screen.dart';
import 'package:app/src/ui/widgets/section.dart';
import 'package:daemon_kit/daemon_kit.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Хранитель (задачи 5.5.1, 5.5.2): включение роли через агента (ключи
/// узла и сертификат — у агента), статистика демона `node`: место, трафик,
/// как его видит координатор (доступность, репутация, аудиты), способ
/// подключения с подсказкой про порт; место под баланс бартера (этап 7);
/// выключение.
class KeeperScreen extends StatefulWidget {
  const new({super.key});

  @override
  State<KeeperScreen> createState() => _KeeperScreenState();
}

class _KeeperScreenState extends State<KeeperScreen> {
  BackgroundProcess? _agent;
  BackgroundProcess? _node;
  Map<String, Object?>? _info;
  Map<String, Object?>? _stats;
  String? _error;
  var _busy = false;
  var _loadingInfo = false;

  /// Был ли уже показан ход переноса при выходе из роли: после него
  /// приложение показывает, что роль выключена.
  var _wasLeaving = false;
  Timer? _poll;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = AppScope.of(context);
    if (!identical(services.agent, _agent)) {
      _agent?.removeListener(_onAgent);
      _agent = services.agent..addListener(_onAgent);
      _onAgent();
    }
    if (!identical(services.node, _node)) {
      _node = services.node;
      _poll?.cancel();
      // Трафик — метод `stats`; у `node` событий нет, поэтому опрос.
      _poll = Timer.periodic(
        const Duration(seconds: 5),
        (_) => unawaited(_pollTick()),
      );
      unawaited(_loadStats());
    }
  }

  @override
  void dispose() {
    _agent?.removeListener(_onAgent);
    _poll?.cancel();
    super.dispose();
  }

  void _onAgent() {
    if (_info == null &&
        !_loadingInfo &&
        _agent?.state == LinkState.connected &&
        _agent?.status?['configured'] == true) {
      unawaited(_loadInfo());
    }
  }

  Future<void> _loadInfo() async {
    if (_loadingInfo) return;
    _loadingInfo = true;
    try {
      final info = await _agent!.call('keeper.info');
      if (!mounted) return;
      final wasLeaving = _wasLeaving;
      setState(() {
        _info = info;
        _wasLeaving = info['leaving'] == true;
      });
      if (wasLeaving && info['enabled'] != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context).keeperLeaveDone)),
        );
      }
    } on ControlException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      _loadingInfo = false;
    }
  }

  /// Раз в пять секунд: ход переноса при выходе из роли (агент ведёт его
  /// сам) и статистика демона.
  Future<void> _pollTick() async {
    if (_info == null) {
      _onAgent();
    } else if (_info?['leaving'] == true) {
      await _loadInfo();
    }
    await _loadStats();
  }

  Future<void> _loadStats() async {
    final node = _node;
    if (node == null || node.state != LinkState.connected) return;
    try {
      final stats = await node.call('stats');
      if (mounted) setState(() => _stats = stats);
    } on ControlException {
      // Связь пропала — полоса сверху уже говорит об этом.
    }
  }

  Future<void> _setup() async {
    final info = _info;
    if (info == null) return;
    final params = await showKeeperSetup(context, agent: _agent!, info: info);
    if (params == null || !mounted) return;
    await _enable(params);
  }

  Future<void> _enable(Map<String, Object?> params) async {
    setState(() => _busy = true);
    try {
      await enableKeeper(context, _agent!, params);
    } finally {
      if (mounted) setState(() => _busy = false);
      await _loadInfo();
    }
  }

  Future<void> _disable() async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.keeperStop),
        content: Text(l10n.keeperStopConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('keeper-stop-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.keeperStop),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    await runAction(
      context,
      () =>
          _agent!.call('keeper.disable', const {}, const Duration(minutes: 1)),
    );
    if (mounted) setState(() => _busy = false);
    await _loadInfo();
  }

  /// Выход из роли (задача 4.4.1): координатор переносит фрагменты на
  /// другие узлы, после чего агент убирает службу и освобождает место.
  /// Перенос идёт в фоне, экран показывает ход.
  Future<void> _leave() async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.keeperLeaveTitle),
        content: Text(l10n.keeperLeaveConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('keeper-leave-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.keeperLeave),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    Map<String, Object?>? result;
    try {
      await runAction(context, () async {
        return result = await _agent!.call(
          'keeper.leave',
          const {},
          const Duration(minutes: 2),
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
      await _loadInfo();
    }
    if (result?['done'] == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).keeperLeaveDone)),
      );
    }
  }

  /// Отменить выход: уже перенесённые фрагменты остаются на новых узлах,
  /// узел снова получает новые.
  Future<void> _cancelLeave() async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.keeperLeaveCancel),
        content: Text(l10n.keeperLeaveCancelConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('keeper-leave-cancel-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.keeperLeaveCancel),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await runAction(
        context,
        () => _agent!.call('keeper.leave', const {
          'cancel': true,
        }, const Duration(minutes: 1)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
      await _loadInfo();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_agent, _node]),
      builder: (context, _) {
        final node = _node!;
        final info = _info;
        final enabled = info?['enabled'] == true;
        final leaving = info?['leaving'] == true;
        final leave = info?['leave'] as Map<String, Object?>?;
        final settings = info?['settings'] as Map<String, Object?>?;
        final running =
            node.state == LinkState.connected && node.status != null;
        final agentReady = _agent!.state == LinkState.connected && !_busy;
        final lingerCommand = switch (info?['linger']) {
          {'enabled': false, 'command': final String command}
              when enabled && !leaving =>
            command,
          _ => null,
        };
        return ScreenBody(
          title: l10n.navKeeper,
          children: [
            Text(l10n.keeperExplain),
            if (_busy) const LinearProgressIndicator(),
            if (_error case final error?) Text(l10n.failed(error)),
            if (leaving) ...[
              _LeaveProgress(
                leave: leave,
                canCancel: agentReady,
                onCancel: _cancelLeave,
              ),
              if (running) ...[
                _KeeperStats(
                  status: node.status!,
                  stats: _stats,
                  settings: settings,
                  onEdit: null,
                ),
                _Standing(status: node.status!),
              ],
            ] else if (!enabled && !running)
              Section(
                title: l10n.keeperEnableTitle,
                children: [
                  Text(l10n.keeperPrivacy),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    key: const ValueKey('keeper-enable'),
                    onPressed: agentReady && info != null ? _setup : null,
                    icon: const Icon(Icons.dns_outlined),
                    label: Text(l10n.keeperEnable),
                  ),
                ],
              )
            else if (!running)
              Section(
                title: l10n.processNode,
                children: [
                  Text(l10n.keeperNotRunning),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: agentReady && settings != null
                        ? () => _enable(settings)
                        : null,
                    icon: const Icon(Icons.play_arrow),
                    label: Text(l10n.keeperStart),
                  ),
                ],
              )
            else ...[
              _KeeperStats(
                status: node.status!,
                stats: _stats,
                settings: settings,
                onEdit: agentReady && info != null ? _setup : null,
              ),
              _Standing(status: node.status!),
            ],
            if (lingerCommand case final command?)
              _LingerCard(command: command),
            Section(
              title: l10n.keeperBarter,
              children: [Text(l10n.keeperBarterSoon)],
            ),
            if (!leaving && (enabled || running))
              Section(
                title: l10n.keeperRole,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('keeper-change'),
                        onPressed: agentReady && info != null ? _setup : null,
                        icon: const Icon(Icons.tune),
                        label: Text(l10n.keeperChange),
                      ),
                      if (enabled)
                        OutlinedButton.icon(
                          key: const ValueKey('keeper-stop'),
                          onPressed: agentReady ? _disable : null,
                          icon: const Icon(Icons.power_settings_new),
                          label: Text(l10n.keeperStop),
                        ),
                      OutlinedButton.icon(
                        key: const ValueKey('keeper-leave'),
                        onPressed: agentReady ? _leave : null,
                        icon: const Icon(Icons.logout),
                        label: Text(l10n.keeperLeave),
                      ),
                    ],
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// Выход из роли идёт (задача 4.4.1): сколько осталось перенести, что
/// перенос продолжится без приложения и как его отменить.
class _LeaveProgress extends StatelessWidget {
  const new({
    required this.leave,
    required this.canCancel,
    required this.onCancel,
  });

  /// `leave` из `keeper.info`: `remainingFragments`, `remainingBytes`,
  /// `done`; `null` — демон ещё не ответил.
  final Map<String, Object?>? leave;
  final bool canCancel;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final done = leave?['done'] == true;
    final remaining = leave?['remainingFragments'];
    final bytes = leave?['remainingBytes'];
    return Section(
      title: l10n.keeperLeaveTitle,
      children: [
        if (done)
          Text(l10n.keeperLeaveFinishing)
        else if (remaining is int)
          Text(
            l10n.keeperLeaveRemaining(
              formatCount(l10n, remaining),
              bytes is int ? formatSize(l10n, bytes) : l10n.unknown,
            ),
          )
        else
          Text(l10n.keeperLeaveStarting),
        const SizedBox(height: 8),
        Text(l10n.keeperLeaveBackground),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('keeper-leave-cancel'),
          // Перенос закончен — координатор уже удалил узел, отменять нечего.
          onPressed: done || !canCancel ? null : onCancel,
          icon: const Icon(Icons.undo),
          label: Text(l10n.keeperLeaveCancel),
        ),
      ],
    );
  }
}

/// Место, трафик, способ подключения (`status` и `stats` демона `node`).
class _KeeperStats extends StatelessWidget {
  const new({
    required this.status,
    required this.stats,
    required this.settings,
    required this.onEdit,
  });

  final Map<String, Object?> status;
  final Map<String, Object?>? stats;

  /// Настройки роли (`keeper.info.settings`): пределы скорости сети.
  final Map<String, Object?>? settings;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final s = status;
    String size(Object? v) => v is int ? formatSize(l10n, v) : l10n.unknown;
    final listen = s['listen'] as Map<String, Object?>?;
    final direct =
        (s['reachability'] as Map<String, Object?>?)?['reachable'] == true;
    final mapping = s['portMapping'] as Map<String, Object?>?;
    return Section(
      title: l10n.keeperStats,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Chip(label: Text(nodeStateName(l10n, s['state']))),
          if (onEdit != null)
            IconButton(
              key: const ValueKey('keeper-limits-edit'),
              tooltip: l10n.keeperChange,
              onPressed: onEdit,
              icon: const Icon(Icons.tune),
            ),
        ],
      ),
      children: [
        Fact(l10n.keeperQuota, size(s['quotaBytes'])),
        Fact(l10n.keeperUsed, size(s['usedBytes'] ?? 0)),
        Fact(l10n.keeperFreeQuota, size(s['freeBytes'])),
        Fact(l10n.keeperDisk, size(s['diskAvailableBytes'])),
        if (s['storageDir'] case final String dir) Fact(l10n.keeperFolder, dir),
        Fact(l10n.keeperFragments, '${s['fragments'] ?? 0}'),
        if (settings case final limits?)
          Fact(l10n.keeperSpeedLimits, speedLimitsText(l10n, limits)),
        if (stats case final st?)
          Fact(
            l10n.keeperTraffic,
            l10n.keeperTrafficValue(
              size(st['bytesSent'] ?? 0),
              size(st['bytesReceived'] ?? 0),
            ),
          ),
        Fact(l10n.keeperConnections, '${s['connections'] ?? 0}'),
        Fact(l10n.keeperReachability, connectionModes(l10n, s)),
        if (listen?['port'] case final int port when !direct) ...[
          const SizedBox(height: 8),
          Text(l10n.keeperPortHint(port), key: const ValueKey('port-hint')),
          if (mapping?['lastError'] case final String error)
            Text(
              l10n.keeperPortMappingError(error),
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ],
    );
  }
}

/// Пределы скорости хранителя (`keeper.info.settings`): отдача, приём и
/// более строгий предел в рабочие часы, если правило задано.
String speedLimitsText(AppLocalizations l10n, Map<String, Object?> settings) {
  String one(Object? v) => switch (v) {
    final int rate when rate > 0 => l10n.speedValue(formatSize(l10n, rate)),
    _ => l10n.speedUnlimited,
  };
  final daytime = workHoursLimit(
    (settings['schedule'] as List<Object?>?) ?? const [],
  );
  return [
    '${l10n.keeperUpload}: ${one(settings['uploadBytesPerSecond'])}',
    '${l10n.keeperDownload}: ${one(settings['downloadBytesPerSecond'])}',
    if (daytime > 0) '${l10n.keeperWorkHours}: ${one(daytime)}',
  ].join(', ');
}

/// Как к узлу подключаются: напрямую, по UDP после сведения, через relay.
String connectionModes(AppLocalizations l10n, Map<String, Object?> s) {
  final reachability = s['reachability'] as Map<String, Object?>?;
  if (reachability?['reachable'] == true) return l10n.keeperDirect;
  final udp = s['udp'] as Map<String, Object?>?;
  final relay = s['relay'] as Map<String, Object?>?;
  final modes = [
    if (udp != null && udp['symmetricNat'] != true) l10n.keeperUdp,
    if (relay?['connected'] == true) l10n.keeperRelay,
  ];
  if (modes.isNotEmpty) return modes.join('; ');
  if (reachability == null || reachability['checkedAt'] == null) {
    return l10n.keeperUnknown;
  }
  return l10n.keeperNoIncoming;
}

/// Как узел видит координатор (`coordinator.standing` в `status` узла,
/// из ответа на heartbeat).
class _Standing extends StatelessWidget {
  const new({required this.status});

  final Map<String, Object?> status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final link = status['coordinator'] as Map<String, Object?>?;
    final standing = link?['standing'] as Map<String, Object?>?;
    final percent = NumberFormat.percentPattern(l10n.localeName);
    return Section(
      title: l10n.keeperCoordinator,
      children: [
        Fact(l10n.keeperState, switch (link) {
          null => l10n.keeperNoCoordinatorShort,
          {'registered': true} => l10n.keeperRegistered,
          {'lastError': final String error} => l10n.keeperNotRegistered(error),
          _ => l10n.keeperWaitingCoordinator,
        }),
        if (standing != null) ...[
          Fact(
            l10n.keeperAvailability,
            percent.format(standing['availability'] as num? ?? 0),
          ),
          Fact(
            l10n.keeperReputation,
            [
              percent.format(standing['reputation'] as num? ?? 0),
              if (standing['onProbation'] == true)
                l10n.keeperProbation(
                  formatDateTime(l10n, standing['probationEndsAt']) ?? '',
                ),
            ].join(', '),
          ),
          Fact(
            l10n.keeperAudits,
            l10n.keeperAuditsValue(
              standing['auditsPassed'] as int? ?? 0,
              standing['auditsFailed'] as int? ?? 0,
            ),
          ),
          if (standing['excluded'] == true)
            Text(
              l10n.keeperExcluded,
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ] else if (link?['registered'] == true)
          Text(l10n.keeperStandingSoon),
      ],
    );
  }
}

/// Хранитель работает только при входе пользователя: `loginctl
/// enable-linger` не разрешён политикой (задача 5.6.4) — команда для
/// администратора.
class _LingerCard extends StatelessWidget {
  const new({required this.command});

  final String command;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Section(
      title: l10n.keeperLingerTitle,
      children: [
        Text(l10n.keeperLingerOff),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                command,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
            ),
            IconButton(
              tooltip: l10n.copy,
              icon: const Icon(Icons.copy),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                await Clipboard.setData(ClipboardData(text: command));
                messenger.showSnackBar(SnackBar(content: Text(l10n.copied)));
              },
            ),
          ],
        ),
      ],
    );
  }
}
