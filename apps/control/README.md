# Backpeer Control

Настольное приложение оператора: подключается к серверу координатора по SSH
и выполняет подкоманды `coordinator admin` из интерфейса, повторяющего
веб-панель. Своего доступа к базе и HTTP-сервера у приложения нет.

Инструкция — [`docs/ops/control.md`](../../docs/ops/control.md), решение —
[ADR-019](../../ADR/ADR-019%20-%20Приложение%20управления%20координатором%20по%20SSH.md).

```sh
export PATH=$PWD/.fvm/flutter_sdk/bin:$PATH
cd apps/control
flutter pub get
flutter run -d linux
```

Тесты: `flutter test apps/control`, тесты клиента — `dart test packages/control`.
