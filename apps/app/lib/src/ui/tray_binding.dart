import 'dart:async';

import 'package:app/l10n/app_localizations.dart';
import 'package:app/src/app_scope.dart';
import 'package:app/src/services/process_link.dart';
import 'package:app/src/services/tray.dart';
import 'package:app/src/ui/format.dart';
import 'package:app/src/ui/screens/overview_screen.dart'
    show agentStatusName, nodeStateName;
import 'package:daemon_kit/daemon_kit.dart';
import 'package:flutter/widgets.dart';

/// Как часто значок обновляет скорость обмена с узлами: ход бэкапа приходит
/// событиями агента, а счётчики хранителя (`stats`) — только опросом.
const traySampleInterval = Duration(seconds: 2);

/// Строка агента: состояние и скорость, если идёт задание. Скорость при
/// обходе папок — чтение с диска, при отправке — передача; так же, как на
/// экране бэкапа.
String trayAgentLine(AppLocalizations l10n, BackgroundProcess agent) {
  final name = l10n.processAgent;
  final base = agent.state == LinkState.connected
      ? '$name: ${agentStatusName(l10n, agent.status?['status'])}'
      : l10n.linkUnavailable(name);
  final speed = _agentSpeedText(l10n, agent);
  return speed == null ? base : '$base · $speed';
}

/// Строка хранителя: состояние и скорость обмена фрагментами.
String trayNodeLine(AppLocalizations l10n, BackgroundProcess node, int rate) {
  final base = switch (node.state) {
    LinkState.connected =>
      '${l10n.processNode}: ${nodeStateName(l10n, node.status?['state'])}',
    LinkState.connecting when node.everConnected => l10n.linkUnavailable(
      l10n.processNode,
    ),
    LinkState.connecting => l10n.trayKeeperOff,
    LinkState.unavailable when node.everConnected => l10n.linkUnavailable(
      l10n.processNode,
    ),
    LinkState.unavailable => l10n.trayKeeperOff,
  };
  return rate > 0
      ? '$base · ${l10n.progressSpeed(formatSize(l10n, rate))}'
      : base;
}

/// Скорость обмена с узлами по изменению счётчиков `stats` за [elapsed];
/// `0` — счётчики не растут, сброшены или перепутаны (перезапуск службы).
int trafficRate(int previousBytes, int currentBytes, Duration elapsed) {
  final ms = elapsed.inMilliseconds;
  if (ms <= 0 || currentBytes < previousBytes) return 0;
  return ((currentBytes - previousBytes) * 1000 / ms).round();
}

/// Значок по состоянию служб: работа идёт, пауза, нет связи или покой.
String trayIcon(BackgroundProcess agent, BackgroundProcess node, int nodeRate) {
  if (agent.state != LinkState.connected) return TrayIcons.attention;
  final agentStatus = agent.status?['status'];
  // Нужен пароль — работа стоит, пока пользователь не откроет окно.
  if (agentStatus == 'waitingForKeys') return TrayIcons.attention;
  if (agentStatus == 'paused' ||
      (node.state == LinkState.connected &&
          node.status?['state'] == 'paused')) {
    return TrayIcons.paused;
  }
  final job = agent.status?['job'];
  final transfers = node.state == LinkState.connected
      ? (node.status?['activeTransfers'] as int? ?? 0)
      : 0;
  if (job != null || nodeRate > 0 || transfers > 0) return TrayIcons.active;
  return TrayIcons.idle;
}

/// Что показать в значке (задача 5.6.2): строки служб и скорости, пункты
/// меню, картинку по состоянию и подсказку окна.
TrayState trayState(
  AppLocalizations l10n,
  BackgroundProcess agent,
  BackgroundProcess node, {
  int nodeRate = 0,
}) {
  final connected = agent.state == LinkState.connected;
  final status = agent.status?['status'];
  final configured = agent.status?['configured'] == true;
  final paused = status == 'paused';
  final agentLine = trayAgentLine(l10n, agent);
  final nodeLine = trayNodeLine(l10n, node, nodeRate);
  final icon = trayIcon(agent, node, nodeRate);
  // Подпись рядом со значком в панели: сначала состояние, потом скорость —
  // чтобы и сбой, и обмен были видны, не открывая меню.
  final network = _agentNetworkRate(agent) + nodeRate;
  final label = switch (icon) {
    TrayIcons.attention => '!',
    TrayIcons.paused => 'II',
    _ when network > 0 => l10n.progressSpeed(formatSize(l10n, network)),
    _ => '',
  };
  return TrayState(
    icon: icon,
    title: '${l10n.appTitle} — $agentLine; $nodeLine',
    label: label,
    items: [
      TrayItem('status-agent', agentLine, enabled: false),
      TrayItem('status-node', nodeLine, enabled: false),
      const TrayItem.separator(),
      TrayItem(
        'backup',
        l10n.trayBackupNow,
        enabled: connected && configured && status != 'working' && !paused,
      ),
      TrayItem(
        paused ? 'resume' : 'pause',
        paused ? l10n.trayResume : l10n.trayPause,
        enabled: connected && configured,
      ),
      const TrayItem.separator(),
      TrayItem('open', l10n.trayOpen),
      TrayItem('quit', l10n.trayQuit),
    ],
  );
}

/// Скорость сетевого обмена задания агента: при обходе папок агент ещё
/// только читает диск, поэтому она не считается.
int _agentNetworkRate(BackgroundProcess agent) {
  final job = agent.status?['job'];
  if (job is! Map<String, Object?>) return 0;
  final progress = job['progress'];
  if (progress is! Map<String, Object?>) return 0;
  final rate = progress['bytesPerSecond'];
  if (rate is! int || rate <= 0) return 0;
  if (job['kind'] != 'backup') return rate;
  return progress['stage'] == 'walking' ? 0 : rate;
}

/// Скорость задания агента: при бэкапе — чтение или передача, у остальных
/// заданий — обмен. `null` — скорость пока неизвестна.
String? _agentSpeedText(AppLocalizations l10n, BackgroundProcess agent) {
  final job = agent.status?['job'];
  if (job is! Map<String, Object?>) return null;
  final progress = job['progress'];
  if (progress is! Map<String, Object?>) return null;
  final rate = progress['bytesPerSecond'];
  if (rate is! int || rate <= 0) return null;
  final size = formatSize(l10n, rate);
  if (job['kind'] != 'backup') return l10n.progressSpeed(size);
  return switch (progress['stage']) {
    'walking' => l10n.progressReadSpeed(size),
    'storing' => l10n.progressStoreSpeed(size),
    _ => l10n.progressSpeed(size),
  };
}

/// Держит значок в согласии со службами и выполняет его команды. Стоит под
/// `MaterialApp`: строкам меню нужен язык интерфейса.
class TrayBinding extends StatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  State<TrayBinding> createState() => _TrayBindingState();
}

class _TrayBindingState extends State<TrayBinding> {
  TrayHost? _host;
  BackgroundProcess? _agent;
  BackgroundProcess? _node;
  StreamSubscription<String>? _actions;
  Timer? _sampler;
  Timer? _availabilityTimer;
  bool _checkingAvailability = false;
  bool _available = false;
  TrayState? _lastState;
  DateTime? _lastSampleAt;
  int? _lastBytes;
  int _nodeRate = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = AppScope.of(context);
    if (_host == null && services.tray != null) {
      _host = services.tray;
      _agent = services.agent..addListener(_update);
      _node = services.node..addListener(_update);
      _actions = _host!.actions.listen(_onAction);
      _checkAvailability();
    }
    _update();
  }

  @override
  void dispose() {
    _agent?.removeListener(_update);
    _node?.removeListener(_update);
    _sampler?.cancel();
    _availabilityTimer?.cancel();
    unawaited(_actions?.cancel());
    super.dispose();
  }

  /// Значок мог появиться не сразу: хост значков в Linux запускается вместе
  /// с панелью, а канал на macOS и Windows регистрируется после старта
  /// движка. Пока значка нет, спрашиваем снова — иначе меню осталось бы
  /// пустым до перезапуска приложения.
  void _checkAvailability() {
    final host = _host;
    if (host == null || _checkingAvailability) return;
    _checkingAvailability = true;
    unawaited(
      host.available().then((available) {
        _checkingAvailability = false;
        if (!mounted) return;
        if (available) {
          _availabilityTimer?.cancel();
          _availabilityTimer = null;
          _available = true;
          _sampler ??= Timer.periodic(
            traySampleInterval,
            (_) => unawaited(_sampleNode()),
          );
          _update();
          return;
        }
        _available = false;
        _availabilityTimer ??= Timer.periodic(
          const Duration(seconds: 5),
          (_) => _checkAvailability(),
        );
      }),
    );
  }

  void _update() {
    final host = _host;
    final agent = _agent;
    final node = _node;
    if (!_available || host == null || agent == null || node == null) return;
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    final state = trayState(l10n, agent, node, nodeRate: _nodeRate);
    if (state == _lastState) return;
    _lastState = state;
    unawaited(host.update(state));
  }

  /// Скорость обмена хранителя: разница счётчиков `stats` за прошедшее
  /// время. Служба не на связи — скорость неизвестна, ноль.
  Future<void> _sampleNode() async {
    final node = _node;
    if (node == null || node.state != LinkState.connected) {
      _forgetSample();
      return;
    }
    final now = DateTime.now();
    try {
      final stats = await node.call(
        'stats',
        const {},
        const Duration(seconds: 5),
      );
      final bytes =
          (stats['bytesSent'] as int? ?? 0) +
          (stats['bytesReceived'] as int? ?? 0);
      final rate = _lastBytes == null || _lastSampleAt == null
          ? 0
          : trafficRate(_lastBytes!, bytes, now.difference(_lastSampleAt!));
      _lastBytes = bytes;
      _lastSampleAt = now;
      if (rate != _nodeRate) {
        _nodeRate = rate;
        _update();
      }
    } on ControlException {
      _forgetSample();
    }
  }

  void _forgetSample() {
    _lastBytes = null;
    _lastSampleAt = null;
    if (_nodeRate == 0) return;
    _nodeRate = 0;
    _update();
  }

  Future<void> _onAction(String id) async {
    final agent = _agent;
    if (agent == null) return;
    final method = switch (id) {
      'backup' => 'backup',
      'pause' => 'pause',
      'resume' => 'resume',
      _ => null,
    };
    if (method == null) return;
    try {
      await agent.call(method);
    } on ControlException {
      // Ошибку покажет окно: состояние агента обновится событием.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
