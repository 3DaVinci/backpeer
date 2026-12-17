// Настройки: раздел «Клиент», автообновление, бета-канал и отчёты о сбоях
// (5.8.2, 5.9.3).

import 'dart:io';

import 'package:app/src/services/preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized()
      ..platformDispatcher.views.first.physicalSize = const Size(1280, 1600)
      ..platformDispatcher.views.first.devicePixelRatio = 1;
  });

  testWidgets('переключатели обновлений и отчётов о сбоях', (tester) async {
    final dir = Directory.systemTemp.createTempSync('fs-app-settings-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final prefs = Preferences.load(File('${dir.path}/preferences.json'))
      ..locale = const Locale('ru');

    await tester.pumpWidget(
      testApp(
        FakeProcess(status: agentStatus()),
        FakeProcess(status: nodeStatus()),
        preferences: prefs,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();

    // По умолчанию: автообновление включено, бета и отчёты — выключены.
    SwitchListTile tile(String key) =>
        tester.widget<SwitchListTile>(find.byKey(ValueKey(key)));
    expect(tile('auto-update').value, isTrue);
    expect(tile('beta-channel').value, isFalse);
    expect(tile('crash-reports').value, isFalse);

    await tester.tap(find.byKey(const ValueKey('auto-update')));
    await tester.tap(find.byKey(const ValueKey('beta-channel')));
    await tester.tap(find.byKey(const ValueKey('crash-reports')));
    await tester.pumpAndSettle();

    expect(prefs.autoUpdate, isFalse);
    expect(prefs.betaChannel, isTrue);
    expect(prefs.crashReports, isTrue);
    expect(prefs.installId, hasLength(16));

    // Настройки сохранились в файл.
    final reloaded = Preferences.load(File('${dir.path}/preferences.json'));
    expect(reloaded.autoUpdate, isFalse);
    expect(reloaded.betaChannel, isTrue);
    expect(reloaded.crashReports, isTrue);
  });

  testWidgets('раздел «Клиент»: подсети, фрагменты и пределы скорости', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('fs-app-client-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final prefs = Preferences.load(File('${dir.path}/preferences.json'))
      ..locale = const Locale('ru');
    final agent = FakeProcess(status: agentStatus());

    await tester.pumpWidget(
      testApp(agent, FakeProcess(status: nodeStatus()), preferences: prefs),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();

    expect(find.text('Клиент'), findsOneWidget);
    expect(find.text('Проверять подсети узлов'), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('subnet-check')))
          .value,
      isTrue,
    );

    // Пределы скорости сети — в том же разделе.
    await tester.tap(
      find.byKey(const ValueKey('network-uploadBytesPerSecond')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('1,0 МиБ/с').last);
    await tester.pumpAndSettle();
    expect(agent.last('settings'), {'uploadBytesPerSecond': 1 << 20});

    // Проверка подсетей выключается только после подтверждения.
    await tester.tap(find.byKey(const ValueKey('subnet-check')));
    await tester.pumpAndSettle();
    expect(find.text('Выключить проверку подсетей?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('subnet-check-off-confirm')));
    await tester.pumpAndSettle();
    expect(agent.last('settings'), {'distinctSubnets': false});

    // Способ хранения фрагментов меняется с подтверждением.
    await tester.tap(find.text('В папки'));
    await tester.pumpAndSettle();
    expect(find.text('Сменить хранение фрагментов?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fragments-change-confirm')));
    await tester.pumpAndSettle();
    expect(agent.last('settings'), {'fragments': 'folders'});

    // В папках проверка подсетей недоступна.
    agent.update(status: agentStatus(settings: {'fragments': 'folders'}));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Проверка подсетей действует только при хранении '
        'фрагментов по сети.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('subnet-check')))
          .onChanged,
      isNull,
    );

    // Учётная запись без сервера: фрагменты только в папках.
    agent.update(status: agentStatus(settings: {'coordinator': null}));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Учётная запись без сервера: фрагменты хранятся в '
        'папках-«узлах» на этом компьютере.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('fragments-mode')), findsNothing);
  });
}
