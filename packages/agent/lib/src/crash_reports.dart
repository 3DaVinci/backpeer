import 'dart:async';
import 'dart:io';

import 'package:agent/src/paths.dart';
import 'package:core/core.dart';

/// Отчёты о сбоях служб из агента (`docs/spec/crash-reports.md`).
///
/// Агент запускает хранителя сам (при входе, после перезапуска) и знает
/// причину, по которой демон не поднялся, — в том числе когда окно
/// приложения закрыто. Согласие и адрес приёмника приложение пишет в
/// `<каталог программы>/app/crash-report.json`; без согласия отчёт не
/// создаётся.
final class AgentCrashReports {
  new({required this.paths});

  final AgentPaths paths;

  CrashReportConfig get config =>
      CrashReportConfig.load(CrashReportConfig.fileIn(paths.home.dir.path));

  /// Отчёт об ошибке запуска или работы службы. [source] — `agent` или
  /// `node`; [details] — хвост журнала демона.
  Future<void> capture(
    String message, {
    String source = 'agent',
    String? details,
  }) async {
    final settings = config;
    // Отчёты только с согласия пользователя. Адреса может не быть
    // (сборка без приёмника) — тогда отчёт остаётся локальным.
    if (!settings.enabled) return;
    final endpoint = settings.endpoint;
    final reporter = CrashReporter(
      file: File('${paths.dir.path}/crash-reports.jsonl'),
      upload: endpoint == null
          ? null
          : (report) => CrashReporter.uploadTo(endpoint, report),
    );
    await reporter.captureMessage(
      message,
      source: source,
      details: details,
      stack: StackTrace.empty,
    );
  }

  /// То же без ожидания: сбой отчёта не должен задерживать остановку или
  /// ответ локального API.
  void report(String message, {required String source, String? details}) {
    unawaited(capture(message, source: source, details: details));
  }
}
