// Отчёты о сбоях (5.9.3): общий файл согласия и адреса, пределы приёмника.

import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  test('файл согласия: сохраняется, читается, испорченный — выключен', () {
    final dir = Directory.systemTemp.createTempSync('fs-crash-config-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/app/crash-report.json');
    final config = CrashReportConfig(
      enabled: true,
      endpoint: resolveCrashReportUri(
        'https://admin.example.org/api/v1/crash-reports',
      ),
    )..save(file);
    final loaded = CrashReportConfig.load(file);
    expect(loaded.enabled, isTrue);
    expect(loaded.active, isTrue);
    expect(loaded.endpoint, config.endpoint);

    File(file.path).writeAsStringSync('не json');
    final broken = CrashReportConfig.load(file);
    expect(broken.enabled, isFalse);
    expect(broken.endpoint, isNull);
    expect(
      CrashReportConfig.load(File('${dir.path}/нет.json')).active,
      isFalse,
    );
  });

  test('адрес приёмника без пути дополняется; http только для стенда', () {
    expect(
      resolveCrashReportUri('https://admin.example.org')?.toString(),
      'https://admin.example.org/api/v1/crash-reports',
    );
    expect(resolveCrashReportUri('http://admin.example.org'), isNull);
    expect(resolveCrashReportUri('http://127.0.0.1:8092/crash'), isNotNull);
  });

  test('длинный хвост журнала обрезается до пределов приёмника', () async {
    final dir = Directory.systemTemp.createTempSync('fs-crash-limit-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/crash-reports.jsonl');
    await CrashReporter(file: file).captureMessage(
      'хранитель не запустился',
      source: 'node',
      details: 'start_failed\n${'ошибка\n' * 3000}',
      stack: StackTrace.empty,
    );
    final report =
        jsonDecode(file.readAsLinesSync().single) as Map<String, Object?>;
    expect(report['source'], 'node');
    expect((report['error']! as String).length, lessThanOrEqualTo(8000));
    expect(file.readAsStringSync(), contains('хранитель не запустился'));
  });
}
