/// Telegram-бот поддержки Backpeer (`docs/ops/support.md`): принимает
/// обращения клиентов, хранит их в своём SQLite и отдаёт панели оператора
/// через локальный HTTP API с общим токеном.
///
/// Устройство `lib/src/`:
///
/// - `config.dart` — настройки, YAML и `FS_SUPPORT_*`, чтение секретов;
/// - `store.dart` — обращения, сообщения и состояние опроса в SQLite;
/// - `telegram.dart` — клиент Bot API и разбиение длинного текста;
/// - `bot.dart` — команды и приём сообщений, ответы оператора;
/// - `server.dart` — HTTP API для панели (только локальная сеть);
/// - `service.dart` — запуск и остановка службы, фоновая проверка.
library;

export 'src/bot.dart';
export 'src/config.dart';
export 'src/log.dart';
export 'src/server.dart';
export 'src/service.dart';
export 'src/store.dart';
export 'src/telegram.dart';
