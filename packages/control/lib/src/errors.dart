/// Виды отказа команды управления; по ним интерфейс выбирает подсказку.
enum AdminFailure {
  /// Неверные аргументы (код 64).
  usage,

  /// Команда завершилась ошибкой (код 1).
  command,

  /// Нет прав: роль базы или группа ОС (код 77).
  noPermission,

  /// Ошибка настроек администратора (код 78).
  settings,

  /// Сервер ответил не JSON или ответ не той формы.
  protocol,

  /// SSH-соединение не установлено или оборвалось.
  transport,
}

/// Ошибка команды `coordinator admin`, пригодная для показа оператору.
///
/// В сообщение не попадают пароль, ключ и passphrase: их нет ни в
/// аргументах, ни в выводе команды.
final class AdminCommandException implements Exception {
  const new({
    required this.failure,
    required this.message,
    this.exitCode,
    this.stdout = '',
    this.stderr = '',
    this.arguments = const [],
  });

  final AdminFailure failure;

  /// Короткое сообщение для интерфейса.
  final String message;

  /// Код возврата удалённой команды; `null` — соединение не дало ответа.
  final int? exitCode;

  /// Что команда напечатала; показывается в окне вывода.
  final String stdout;
  final String stderr;

  /// Аргументы после `admin` — без пути к программе и файлу настроек.
  final List<String> arguments;

  @override
  String toString() => 'AdminCommandException($failure, $message)';
}

/// Ошибка разбора JSON-ответа координатора.
final class AdminProtocolException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'AdminProtocolException: $message';
}

/// Настройки подключения или файл журнала не читаются.
final class ControlStoreException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'ControlStoreException: $message';
}
