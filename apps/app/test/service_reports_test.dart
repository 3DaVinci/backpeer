// Отчёты о сбоях служб (5.9.3): согласие, общий файл для агента и повторы.

import 'dart:io';

import 'package:app/src/services/crash_reporter.dart';
import 'package:app/src/services/preferences.dart';
import 'package:app/src/services/process_link.dart';
import 'package:app/src/services/service_reports.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  late Directory dir;
  late File configFile;
  late Map<String, Object?>? uploaded;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('fs-service-reports-');
    addTearDown(() => dir.deleteSync(recursive: true));
    configFile = File('${dir.path}/app/crash-report.json');
    uploaded = null;
  });

  ServiceReports reportsFor(Preferences preferences) => ServiceReports(
    preferences: preferences,
    reporter: CrashReporter(
      file: File('${dir.path}/app/crash-reports.jsonl'),
      upload: (report) async => uploaded = report,
    ),
    configFile: configFile,
    endpoint: Uri.parse('https://admin.example.org/api/v1/crash-reports'),
  )..start();

  test('без согласия отчёт не отправляется, а для агента записано '
      '«выключено»', () async {
    reportsFor(Preferences()).report('хранитель не запустился', source: 'node');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(uploaded, isNull);
    final config = CrashReportConfig.load(configFile);
    expect(config.enabled, isFalse);
    expect(
      config.endpoint,
      isNotNull,
      reason: 'адрес известен, но нет согласия',
    );
    expect(config.active, isFalse);
  });

  test('с согласием отчёт уходит с источником и хвостом журнала; файл '
      'включает отчёты агента', () async {
    final preferences = Preferences();
    final reports = reportsFor(preferences);
    preferences.crashReports = true;
    expect(CrashReportConfig.load(configFile).active, isTrue);

    reports.report(
      'Хранитель не запустился (node_start_failed)',
      source: 'node',
      details: 'журнал хранителя:\nstart_failed: порт занят',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(uploaded, isNotNull);
    expect(uploaded!['source'], 'node');
    expect(uploaded!['error'], contains('node_start_failed'));
    expect(uploaded!['error'], contains('порт занят'));
  });

  test('повтор той же проблемы не уходит чаще cooldown', () async {
    final preferences = Preferences()..crashReports = true;
    ServiceReports(
        preferences: preferences,
        reporter: CrashReporter(
          file: File('${dir.path}/app/crash-reports.jsonl'),
          upload: (report) async => uploaded = report,
        ),
        configFile: configFile,
        endpoint: Uri.parse('https://admin.example.org/api/v1/crash-reports'),
        cooldown: const Duration(hours: 1),
      )
      ..start()
      ..report('нет связи', source: 'agent', key: 'agent')
      ..report('нет связи', source: 'agent', key: 'agent');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final file = File('${dir.path}/app/crash-reports.jsonl');
    expect(file.readAsLinesSync(), hasLength(1));
  });

  test('пропажа связи с работавшим хранителем — отчёт, первая неудача '
      'запуска агента — только после паузы', () async {
    final preferences = Preferences()..crashReports = true;
    final reports = ServiceReports(
      preferences: preferences,
      reporter: CrashReporter(
        file: File('${dir.path}/app/crash-reports.jsonl'),
        upload: (report) async => uploaded = report,
      ),
      configFile: configFile,
      endpoint: Uri.parse('https://admin.example.org/api/v1/crash-reports'),
    )..start();
    final agent = FakeProcess();
    final node = FakeProcess();
    final watch = ServiceWatch(reports: reports, agent: agent, node: node)
      ..start();
    addTearDown(watch.dispose);

    node.update(state: LinkState.unavailable, problem: 'соединение закрыто');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(uploaded, isNotNull);
    expect(uploaded!['source'], 'node');
    expect(uploaded!['error'], contains('хранителя'));

    // Агент ещё не поднимался: первая неудача — не сбой службы.
    uploaded = null;
    var at = DateTime.utc(2026);
    final lateAgent = FakeProcess(state: LinkState.unavailable);
    final second = ServiceWatch(
      reports: reports,
      agent: lateAgent,
      node: node,
      now: () => at,
    )..start();
    addTearDown(second.dispose);
    lateAgent.update(state: LinkState.unavailable);
    at = at.add(const Duration(seconds: 20));
    lateAgent.update(state: LinkState.unavailable);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(uploaded, isNull);
    at = at.add(const Duration(seconds: 11));
    lateAgent.update(state: LinkState.unavailable);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(uploaded, isNotNull);
    expect(uploaded!['source'], 'agent');
  });
}
