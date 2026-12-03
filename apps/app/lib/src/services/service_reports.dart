import 'dart:async';
import 'dart:io';

import 'package:app/src/services/background.dart';
import 'package:app/src/services/crash_reporter.dart';
import 'package:app/src/services/preferences.dart';
import 'package:app/src/services/process_link.dart';

/// Отчёты о сбоях из приложения: согласие пользователя, адрес приёмника и
/// общий файл для фоновых служб (`docs/spec/crash-reports.md`).
///
/// Приложение не только ловит падения Flutter, но и сообщает о проблемах
/// служб: не запустился хранитель, пропала связь с агентом или хранителем,
/// не поставилась или не перезапустилась служба ОС. Без согласия отчёт не
/// создаётся.
final class ServiceReports {
  new({
    required this.preferences,
    required this.reporter,
    required this.configFile,
    required this.endpoint,
    this.now = DateTime.now,
    this.cooldown = const Duration(minutes: 10),
  });

  final Preferences preferences;
  final CrashReporter reporter;

  /// `<каталог программы>/app/crash-report.json`.
  final File configFile;

  /// Адрес приёмника из сборки; `null` — не настроен.
  final Uri? endpoint;
  final DateTime Function() now;

  /// Одинаковые проблемы не отправляются чаще, чем раз в [cooldown].
  final Duration cooldown;

  final Map<String, DateTime> _sent = {};
  bool _listening = false;

  bool get active => preferences.crashReports && endpoint != null;

  /// Записывает согласие и адрес для агента и следит за их изменением.
  void start() {
    syncConfig();
    if (!_listening) {
      _listening = true;
      preferences.addListener(syncConfig);
    }
  }

  /// Согласие и адрес в общем файле: агент читает его перед отправкой
  /// отчёта о сбое службы.
  void syncConfig() {
    CrashReportConfig(
      enabled: preferences.crashReports,
      endpoint: endpoint,
    ).save(configFile);
  }

  /// Отчёт о проблеме службы. [source] — `agent` или `node`; [key] —
  /// признак повтора (например, `node-unavailable`), чтобы одинаковые
  /// сообщения не уходили на каждый опрос.
  void report(
    String message, {
    String source = 'app',
    String? details,
    String? key,
  }) {
    if (!active) return;
    final stamp = now();
    final signature = key ?? '$source:$message';
    final last = _sent[signature];
    if (last != null && stamp.difference(last) < cooldown) return;
    _sent[signature] = stamp;
    unawaited(
      reporter.captureMessage(
        message,
        source: source,
        details: details,
        stack: StackTrace.empty,
      ),
    );
  }

  void dispose() {
    if (_listening) preferences.removeListener(syncConfig);
    _listening = false;
  }
}

/// Следит за связью с фоновыми службами и ошибками управления ими.
///
/// Пропажа связи с уже работавшим процессом — сбой работы службы: демон
/// упал, завис или был убит системой. Первые неудачи при запуске агента
/// (процесс ещё не поднимался) не считаются сбоем, пока не пройдёт
/// [startupGrace]: приложение запускается быстрее службы и установки.
final class ServiceWatch {
  new({
    required this.reports,
    required this.agent,
    required this.node,
    this.background,
    this.startupGrace = const Duration(seconds: 30),
    this.now = DateTime.now,
  });

  final ServiceReports reports;
  final BackgroundProcess agent;
  final BackgroundProcess node;
  final BackgroundControl? background;
  final Duration startupGrace;
  final DateTime Function() now;

  DateTime? _agentDownSince;
  String? _backgroundProblem;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    agent.addListener(_onAgent);
    node.addListener(_onNode);
    background?.addListener(_onBackground);
  }

  void _onAgent() {
    if (agent.state == LinkState.connected) {
      _agentDownSince = null;
      return;
    }
    if (agent.state != LinkState.unavailable) return;
    final at = now();
    _agentDownSince ??= at;
    // Агент ещё ни разу не отвечал: приложение могло запуститься раньше
    // службы. Сообщаем, только если она так и не поднялась.
    if (!agent.everConnected &&
        at.difference(_agentDownSince!) < startupGrace) {
      return;
    }
    reports.report(
      'Служба агента бэкапа недоступна: ${agent.problem ?? 'нет ответа'}',
      source: 'agent',
      key: 'agent-unavailable',
    );
  }

  void _onNode() {
    if (node.state != LinkState.unavailable) return;
    // Хранитель ещё не запускался — это не сбой работы, а выключенная
    // роль. Ошибку его запуска присылает агент.
    if (!node.everConnected) return;
    reports.report(
      'Служба хранителя перестала отвечать: ${node.problem ?? 'нет ответа'}',
      source: 'node',
      key: 'node-unavailable',
    );
  }

  void _onBackground() {
    final problem = background?.problem;
    if (problem == null || problem.isEmpty) {
      _backgroundProblem = null;
      return;
    }
    if (problem == _backgroundProblem) return;
    _backgroundProblem = problem;
    reports.report(
      'Ошибка управления службами: $problem',
      source: 'agent',
      key: 'background:$problem',
    );
  }

  void dispose() {
    if (!_started) return;
    _started = false;
    agent.removeListener(_onAgent);
    node.removeListener(_onNode);
    background?.removeListener(_onBackground);
  }
}
