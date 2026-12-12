import 'package:control/src/command.dart' show AdminInvocation;

/// Результат одной удалённой команды.
final class AdminCommandResult {
  const new({
    required this.invocation,
    required this.command,
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    required this.duration,
    this.truncated = false,
  });

  final AdminInvocation invocation;

  /// Полная строка, отправленная в SSH (без секретов: их в команде нет).
  final String command;

  final int exitCode;
  final String stdout;
  final String stderr;
  final Duration duration;

  /// Вывод обрезан по пределу; команда при этом остановлена.
  final bool truncated;

  bool get ok => exitCode == 0 && !truncated;

  /// Аргументы после `admin`.
  List<String> get arguments => invocation.arguments;
}

/// Выполняет `coordinator admin` на сервере. В тестах подменяется.
abstract interface class RemoteCommandRunner {
  Future<AdminCommandResult> run(AdminInvocation invocation);
}
