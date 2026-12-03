import 'dart:convert';
import 'dart:io';

import 'package:core/src/build_info.dart';
import 'package:core/src/crash_redaction.dart';

/// Отчёт о сбое (`docs/spec/crash-reports.md`): только тип ошибки,
/// сообщение и стек **после очистки** от путей и ключей.
///
/// Общая реализация для приложения и фоновых служб: приложение ловит
/// сбои интерфейса, агент — ошибки запуска и работы служб. Отправка идёт
/// на приёмник панели оператора, если пользователь дал согласие
/// ([CrashReportConfig]); без согласия отчёт не создаётся.
final class CrashReporter {
  new({this.file, this.upload, this.maxBytes = 256 * 1024});

  /// Куда дописывать отчёт (`crash-reports.jsonl`); `null` — никуда.
  final File? file;

  /// Отправка отчёта на свой сервер; `null` — приёмник не настроен.
  final Future<void> Function(Map<String, Object?> report)? upload;

  /// Предел размера локального журнала отчётов.
  final int maxBytes;

  /// Собирает и сохраняет отчёт об [error] и [stack]; ошибки сохранения и
  /// отправки не влияют на приложение.
  ///
  /// [source] — откуда сбой: `app`, `agent`, `node` (поле `source` и
  /// заголовок `X-Backpeer-Component` для приёмника).
  Future<void> capture(
    Object error,
    StackTrace stack, {
    String source = 'app',
  }) => _capture('$error', '$stack', source);

  /// Отчёт о проблеме службы, у которой нет исключения: например,
  /// «хранитель не ответил после запуска». [details] — хвост журнала или
  /// другая причина; попадает в поле ошибки после очистки.
  Future<void> captureMessage(
    String message, {
    String source = 'app',
    String? details,
    StackTrace? stack,
  }) {
    final text = details == null || details.trim().isEmpty
        ? message
        : '$message\n$details';
    return _capture(text, '${stack ?? StackTrace.current}', source);
  }

  Future<void> _capture(String error, String stack, String source) async {
    final report = <String, Object?>{
      'version': appVersion,
      'os': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'error': _limit(redact(error), 8000),
      'stack': _limit(redact(stack), 64000),
      'at': DateTime.now().toUtc().toIso8601String(),
      'source': _source(source),
    };
    await _store(report);
    try {
      await upload?.call(report);
    } on Object {
      // Отправка не должна влиять на приложение: отчёт остался локально.
    }
  }

  /// Отправляет [report] на приёмник панели оператора
  /// (`CRASH_REPORT_URL/api/v1/crash-reports`). Ошибки сети, таймаут и
  /// не-2xx ответ — `false`; приложение продолжает работу.
  static Future<bool> uploadTo(
    Uri endpoint,
    Map<String, Object?> report, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.postUrl(endpoint).timeout(timeout);
      request.headers.contentType = ContentType.json;
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'backpeer-app/${report['version'] ?? ''}',
      );
      // Приёмник по этому заголовку показывает, какая служба прислала
      // отчёт; без него источник — `app` из User-Agent.
      if (report['source'] case final String source
          when RegExp(_sourcePattern).hasMatch(source)) {
        request.headers.set('X-Backpeer-Component', source);
      }
      request.add(utf8.encode(jsonEncode(report)));
      final response = await request.close().timeout(timeout);
      await response.drain<void>().timeout(timeout);
      return response.statusCode >= 200 && response.statusCode < 300;
    } on Object {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _store(Map<String, Object?> report) async {
    final f = file;
    if (f == null) return;
    try {
      f.parent.createSync(recursive: true);
      final line = '${jsonEncode(report)}\n';
      f.openSync(mode: FileMode.append)
        ..writeStringSync(line)
        ..closeSync();
      _trim();
    } on FileSystemException {
      // Не сохранилось — отчёт пропадает, приложение продолжает.
    }
  }

  void _trim() {
    final f = file;
    if (f == null || !f.existsSync()) return;
    try {
      if (f.lengthSync() <= maxBytes) return;
      final lines = f.readAsLinesSync();
      var keep = lines.length;
      var size = f.lengthSync();
      while (keep > 0 && size > maxBytes) {
        keep--;
        size -= utf8.encode(lines[lines.length - keep]).length + 1;
      }
      f.writeAsStringSync('${lines.sublist(lines.length - keep).join('\n')}\n');
    } on FileSystemException {
      // Не получилось усечь — в следующий раз.
    }
  }

  /// Очищает текст от путей и похожих на секреты последовательностей
  /// (docs/spec/crash-reports.md, раздел 4). Общая реализация — в `core`,
  /// её же использует приёмник панели оператора.
  static String redact(String input) => redactCrashText(input);

  static const _sourcePattern = r'^[a-z][a-z0-9._-]{0,31}$';

  static String _source(String value) {
    final source = value.toLowerCase();
    return RegExp(_sourcePattern).hasMatch(source) ? source : 'app';
  }

  /// Пределы приёмника (`docs/ops/admin.md`): слишком длинный отчёт он
  /// отклонит целиком, поэтому длинный хвост журнала обрезается здесь.
  static String _limit(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max - 1)}…';
}

/// Согласие пользователя и адрес приёмника отчётов — общий файл
/// `<каталог программы>/app/crash-report.json`.
///
/// Пишет приложение (адрес вшит в его сборку, согласие — настройка
/// пользователя), читают фоновые службы: так агент может отправить отчёт
/// о сбое запуска хранителя, даже если окно приложения закрыто. В файле
/// нет ключей и путей, только два поля.
final class CrashReportConfig {
  const new({required this.enabled, required this.endpoint});

  /// Файл отсутствует или испорчен — отчёты выключены.
  factory load(File file) {
    try {
      if (!file.existsSync()) return disabled;
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map<String, Object?>) {
        return disabled;
      }
      return CrashReportConfig(
        enabled: json['enabled'] == true,
        endpoint: switch (json['endpoint']) {
          final String value => resolveCrashReportUri(value),
          _ => null,
        },
      );
    } on Object {
      return disabled;
    }
  }

  static const disabled = CrashReportConfig(enabled: false, endpoint: null);

  /// Имя файла в каталоге `app` каталога программы.
  static const fileName = 'crash-report.json';

  /// Файл настроек для каталога программы [homeDir].
  static File fileIn(String homeDir) => File('$homeDir/app/$fileName');

  final bool enabled;

  /// Адрес `POST /api/v1/crash-reports`; `null` — приёмник не настроен.
  final Uri? endpoint;

  /// Отправлять ли отчёты сейчас.
  bool get active => enabled && endpoint != null;

  void save(File file) {
    try {
      file.parent.createSync(recursive: true);
      File('${file.path}.tmp-$pid')
        ..writeAsStringSync(
          jsonEncode({'enabled': enabled, 'endpoint': endpoint?.toString()}),
          flush: true,
        )
        ..renameSync(file.path);
    } on FileSystemException {
      // Настройки не сохранились — службы увидят прежние; приложение
      // продолжает работу.
    }
  }
}

/// Разбирает [value] в адрес приёмника. Пусто — `null`.
///
/// Принимает полный адрес `https://…/api/v1/crash-reports`; если задан
/// только хост или хост с `/`, дописывает путь приёмника. `http` разрешён
/// только для локального стенда (`localhost`, `127.0.0.1`, `[::1]`):
/// отчёт содержит стек, и по открытому каналу его отправлять нельзя.
Uri? resolveCrashReportUri(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  if (uri.hasQuery || uri.hasFragment) return null;
  if (uri.scheme == 'http' && !_isLoopback(uri.host)) return null;
  if (uri.path.isEmpty || uri.path == '/') {
    return uri.replace(path: '/api/v1/crash-reports');
  }
  if (uri.path.endsWith('/')) {
    return uri.replace(path: '${uri.path}api/v1/crash-reports');
  }
  return uri;
}

bool _isLoopback(String host) =>
    host == 'localhost' ||
    host == '127.0.0.1' ||
    host == '::1' ||
    host == '[::1]';
