import 'package:backpeer_control/src/app.dart';
import 'package:backpeer_control/src/state/control_controller.dart';
import 'package:control/control.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('экран подключения показывает поля и подсказку', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ControlApp(
        controller: ControlController(settings: const ControlSettings()),
      ),
    );
    expect(find.text('Подключение к серверу'), findsOneWidget);
    expect(find.text('Сервер'), findsOneWidget);
    expect(find.text('Пользователь SSH'), findsOneWidget);
    expect(find.text('Подключиться'), findsOneWidget);
    expect(
      find.textContaining('Пароль и passphrase не сохраняются'),
      findsOneWidget,
    );
  });

  testWidgets('пустой адрес не отправляется на сервер', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ControlApp(
        controller: ControlController(settings: const ControlSettings()),
      ),
    );
    await tester.tap(find.text('Подключиться'));
    await tester.pumpAndSettle();
    expect(find.text('укажите адрес сервера'), findsOneWidget);
  });
}
