/// Управление координатором Backpeer по SSH.
///
/// Приложение оператора не обращается к базе координатора: оно открывает
/// SSH-соединение с сервером и выполняет те же подкоманды `coordinator admin`,
/// что и человек в консоли ([ADR-019]). Здесь — команды, разбор JSON-ответов,
/// настройки подключения и журнал выполненных команд; интерфейс — в
/// `apps/control`.
library;

export 'src/api.dart';
export 'src/command.dart';
export 'src/docker.dart';
export 'src/errors.dart';
export 'src/history.dart';
export 'src/models.dart';
export 'src/result.dart';
export 'src/settings.dart';
export 'src/ssh_runner.dart';
