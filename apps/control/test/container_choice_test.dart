import 'package:backpeer_control/src/theme/app_theme.dart';
import 'package:backpeer_control/src/ui/container_choice_screen.dart';
import 'package:control/control.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('список контейнеров и прямое подключение', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? selected;
    var continued = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: ContainerChoiceScreen(
          host: 'server.example',
          username: 'operator',
          containers: const [
            DockerContainer(
              id: 'abcdef0123456789',
              name: 'backpeer-coordinator-1',
              image: 'backpeer/coordinator:0.0.12',
              status: 'Up 2 hours',
            ),
          ],
          loading: false,
          error: null,
          pending: null,
          onSelect: (value) => selected = value,
          onContinue: () => continued = true,
          onReload: () {},
          onDisconnect: () {},
        ),
      ),
    );
    expect(find.text('Прямое подключение'), findsOneWidget);
    expect(find.text('backpeer-coordinator-1'), findsOneWidget);
    await tester.tap(find.text('backpeer-coordinator-1'));
    expect(selected, 'backpeer-coordinator-1');
    await tester.tap(find.text('Продолжить'));
    expect(continued, isTrue);
  });

  testWidgets('ошибка Docker не убирает прямое подключение', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: ContainerChoiceScreen(
          host: 'server.example',
          username: 'operator',
          containers: const [],
          loading: false,
          error: 'Docker не найден на сервере',
          pending: null,
          onSelect: (_) {},
          onContinue: () {},
          onReload: () {},
          onDisconnect: () {},
        ),
      ),
    );
    expect(find.text('Прямое подключение'), findsOneWidget);
    expect(find.textContaining('Docker не найден'), findsOneWidget);
  });
}
