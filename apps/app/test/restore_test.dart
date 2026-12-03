// Экран «Восстановление» (задачи 5.4.1, 5.4.2) на подделке агента: дерево
// снимка постранично, поиск, версии файла, выбор места и поведения с
// существующими файлами, ожидание узлов.

import 'package:app/src/services/preferences.dart';
import 'package:app/src/ui/restore/snapshot_browser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

const _id = 'a1b2c3d4e5f6';
const _other = 'ffeeddccbbaa';
const _root = '/home/user/Документы';

Map<String, Object?> _snapshot() => {
  'id': _id,
  'sequence': 3,
  'createdAt': '2026-10-27T10:00:00Z',
  'hostname': 'laptop',
  'paths': [_root],
  'files': 1000000,
  'bytes': 40 << 30,
};

Map<String, Object?> _otherSnapshot() => {
  'id': _other,
  'sequence': 2,
  'createdAt': '2026-10-26T10:00:00Z',
  'hostname': 'laptop',
  'paths': [_root],
  'files': 10,
  'bytes': 1 << 20,
};

/// Каталог `big` на миллион файлов, остальное — маленькое.
Map<String, Object?> _tree(Map<String, Object?> params) {
  final path = params['path']! as List<Object?>;
  final offset = params['offset']! as int;
  final limit = params['limit']! as int;
  Map<String, Object?> file(String name, [int size = 2048]) => {
    'name': name,
    'type': 'file',
    'size': size,
    'mtime': '2026-10-20T08:00:00Z',
  };
  if (path.isEmpty) {
    return {
      'total': 1,
      'entries': [
        {'name': _root, 'type': 'directory', 'size': 0, 'mtime': null},
      ],
    };
  }
  if (path.length == 1) {
    return {
      'total': 2,
      'entries': [
        {'name': 'big', 'type': 'directory', 'size': 0, 'mtime': null},
        file('отчёт.odt'),
      ],
    };
  }
  const total = 1000000;
  return {
    'total': total,
    'entries': [
      for (var i = offset; i < total && i < offset + limit; i++)
        file('file-$i.txt'),
    ],
  };
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized()
      ..platformDispatcher.views.first.physicalSize = const Size(1280, 1600)
      ..platformDispatcher.views.first.devicePixelRatio = 1;
  });

  FakeProcess agent({Map<String, Object?>? status}) => FakeProcess(
    status: status ?? agentStatus(),
    answer: (method, params) async => switch (method) {
      'snapshots' => {
        'snapshots': [_snapshot()],
        'warnings': <Object?>[],
      },
      'tree' => _tree(params),
      'search' => {
        'matches': [
          {
            'path': [_root, 'отчёт.odt'],
            'name': 'отчёт.odt',
            'type': 'file',
            'size': 2048,
            'mtime': '2026-10-20T08:00:00Z',
          },
        ],
        'truncated': false,
        'scanned': 1000003,
      },
      'versions' => {
        'versions': [
          {
            'snapshot': 'old0001',
            'createdAt': '2026-10-01T10:00:00Z',
            'present': true,
            'changed': true,
            'size': 1000,
          },
          {
            'snapshot': 'mid0002',
            'createdAt': '2026-10-10T10:00:00Z',
            'present': false,
            'changed': false,
          },
          {
            'snapshot': _id,
            'createdAt': '2026-10-27T10:00:00Z',
            'present': true,
            'changed': true,
            'size': 2048,
          },
        ],
      },
      'restore' => {'started': true},
      _ => const {},
    },
  );

  Future<void> openRestore(
    WidgetTester tester,
    FakeProcess agent, {
    String? picked,
  }) async {
    await tester.pumpWidget(
      testApp(
        agent,
        FakeProcess(status: nodeStatus()),
        preferences: Preferences()..locale = const Locale('ru'),
        pickFolder: ({initialDirectory}) async => picked,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Восстановление').first);
    await tester.pumpAndSettle();
  }

  test('путь в исходном виде', () {
    expect(sourcePath(['/home/u']), '/home/u');
    expect(sourcePath(['/home/u', 'a', 'b.txt']), '/home/u/a/b.txt');
    expect(sourcePath(['/', 'etc']), '/etc');
    expect(sourcePath([r'C:\Users\u', 'a']), r'C:\Users\u/a');
  });

  testWidgets('удаление блокирует корзины других снимков', (tester) async {
    final a = FakeProcess(
      status: agentStatus(),
      answer: (method, params) async => switch (method) {
        'snapshots' => {
          'snapshots': [_snapshot(), _otherSnapshot()],
          'warnings': <Object?>[],
        },
        'forget' => {'started': true},
        _ => const {},
      },
    );
    await openRestore(tester, a);
    await tester.tap(find.byKey(const ValueKey('snapshot-delete-$_id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('snapshot-delete-confirm')));
    // Не pumpAndSettle: индикатор хода в строке анимируется вечно.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(a.last('forget'), {'snapshot': _id});
    expect(a.calls.where((c) => c.$1 == 'forget'), hasLength(1));

    // Удаляемая строка показывает ход, у другого снимка корзина заблокирована
    // сразу, не дожидаясь `job` в status.
    expect(find.byKey(const ValueKey('snapshot-deleting')), findsOneWidget);
    final other = tester.widget<IconButton>(
      find.byKey(const ValueKey('snapshot-delete-$_other')),
    );
    expect(other.onPressed, isNull);

    // Задание закончилось — корзины снова доступны.
    a.emit('job_finished', {'kind': 'forget'});
    await tester.pumpAndSettle();
    final again = tester.widget<IconButton>(
      find.byKey(const ValueKey('snapshot-delete-$_other')),
    );
    expect(again.onPressed, isNotNull);
  });

  testWidgets('удаление снимка: подтверждение и метод forget', (tester) async {
    final a = agent();
    await openRestore(tester, a);
    await tester.tap(find.byKey(const ValueKey('snapshot-delete-$_id')));
    await tester.pumpAndSettle();
    expect(find.text('Удалить снимок?'), findsOneWidget);
    expect(find.textContaining('Восстановить их не получится'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('snapshot-delete-confirm')));
    await tester.pumpAndSettle();
    expect(a.last('forget'), {'snapshot': _id});
  });

  testWidgets('каталог на миллион файлов читается постранично', (tester) async {
    final a = agent();
    await openRestore(tester, a);
    await tester.tap(find.byKey(const ValueKey('snapshot-$_id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_root));
    await tester.pumpAndSettle();
    await tester.tap(find.text('big'));
    await tester.pumpAndSettle();
    expect(find.text('file-0.txt'), findsOneWidget);
    final pages = [
      for (final c in a.calls)
        if (c.$1 == 'tree' && (c.$2['path']! as List).length == 2) c.$2,
    ];
    // Открыт один каталог — одна страница, а не миллион строк.
    expect(pages, hasLength(1));
    expect(pages.single['limit'], SnapshotBrowser.pageSize);

    // Прокрутка вниз подгружает следующие страницы, а не всё сразу.
    await tester.drag(find.byType(ListView).last, const Offset(0, -40000));
    await tester.pumpAndSettle();
    final offsets = {
      for (final c in a.calls)
        if (c.$1 == 'tree' && (c.$2['path']! as List).length == 2)
          c.$2['offset'],
    };
    expect(offsets.length, greaterThan(1));
    expect(offsets.length, lessThan(10));

    // Назад по «хлебным крошкам».
    await tester.tap(find.widgetWithText(TextButton, _root));
    await tester.pumpAndSettle();
    expect(find.text('отчёт.odt'), findsOneWidget);
  });

  testWidgets('поиск, выбор и восстановление на исходное место', (
    tester,
  ) async {
    final a = agent();
    await openRestore(tester, a);
    await tester.tap(find.byKey(const ValueKey('snapshot-$_id')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('search')), 'отчёт');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(a.last('search'), {'snapshot': _id, 'query': 'отчёт', 'limit': 500});
    expect(find.text('Найдено: 1'), findsOneWidget);
    expect(find.textContaining('$_root/отчёт.odt'), findsOneWidget);

    await tester.tap(find.text('отчёт.odt'));
    await tester.pumpAndSettle();
    expect(find.text('Выбрано: 1'), findsOneWidget);
    await tester.tap(find.text('Восстановить выбранное'));
    await tester.pumpAndSettle();
    expect(find.text('Что: $_root/отчёт.odt'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('restore-start')));
    await tester.pumpAndSettle();
    expect(a.last('restore'), {
      'snapshot': _id,
      'paths': ['$_root/отчёт.odt'],
      'originalLocation': true,
      'existing': 'keepBoth',
      'renameSuffix': 'восстановлено',
      'waitMinutes': 60,
    });
    expect(find.textContaining('Восстановление началось'), findsOneWidget);
  });

  testWidgets('отдельный файл из дерева: восстанавливается только он', (
    tester,
  ) async {
    final a = agent();
    await openRestore(tester, a);
    await tester.tap(find.byKey(const ValueKey('snapshot-$_id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_root));
    await tester.pumpAndSettle();
    // Файл в папке — флажок на строке, а не «всё».
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'отчёт.odt'),
        matching: find.byType(Checkbox),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Выбрано: 1'), findsOneWidget);
    await tester.tap(find.text('Восстановить выбранное'));
    await tester.pumpAndSettle();
    expect(find.text('Что: $_root/отчёт.odt'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('restore-start')));
    await tester.pumpAndSettle();
    expect(a.last('restore')['paths'], ['$_root/отчёт.odt']);
  });

  testWidgets('выделение не теряется при обновлении состояния агента', (
    tester,
  ) async {
    final a = agent();
    await openRestore(tester, a);
    await tester.tap(find.byKey(const ValueKey('snapshot-$_id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_root));
    await tester.pumpAndSettle();
    await tester.tap(find.text('отчёт.odt'));
    await tester.pumpAndSettle();
    expect(find.text('Выбрано: 1'), findsOneWidget);

    // Над деревом появляется карточка текущего задания — выделение остаётся.
    a.update(
      status: agentStatus(
        status: 'working',
        job: {
          'kind': 'restore',
          'trigger': 'manual',
          'progress': {'files': 1},
        },
      ),
    );
    // Не pumpAndSettle: индикатор в карточке задания анимируется вечно.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Выбрано: 1'), findsOneWidget);
    expect(find.text('Восстановить выбранное'), findsOneWidget);
  });

  testWidgets('общая галочка: выбрать всё в папке и снять', (tester) async {
    final a = agent();
    await openRestore(tester, a);
    await tester.tap(find.byKey(const ValueKey('snapshot-$_id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_root));
    await tester.pumpAndSettle();

    final selectAll = find.byKey(const ValueKey('select-all'));
    expect(tester.widget<Checkbox>(selectAll).value, isFalse);
    // Галочка — внутри окна выбора и говорит, что выбирает всё в этой папке.
    expect(
      find.ancestor(of: selectAll, matching: find.byType(Card)),
      findsOneWidget,
    );
    expect(find.text('Выбрать всё в этой папке'), findsOneWidget);

    // Отмечен один файл — общая галочка в промежуточном состоянии.
    await tester.tap(find.text('отчёт.odt'));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(selectAll).value, isNull);

    // Она отмечает весь каталог; восстанавливается он сам, а не миллион
    // строк по одной.
    await tester.tap(selectAll);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(selectAll).value, isTrue);
    expect(find.text('Выбрано: 1'), findsOneWidget);
    // Все пункты в окне помечены галочкой. Снять их по одному нельзя: они
    // отмечены как части папки, которая уходит в восстановление одной записью.
    List<Checkbox> rows() => tester
        .widgetList<Checkbox>(
          find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Checkbox),
          ),
        )
        .toList();
    expect(rows(), isNotEmpty);
    expect(rows().every((c) => c.value == true), isTrue);
    expect(rows().every((c) => c.onChanged == null), isTrue);
    await tester.tap(find.text('Восстановить выбранное'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('restore-start')));
    await tester.pumpAndSettle();
    expect(a.last('restore')['paths'], [_root]);

    // Повторное нажатие снимает выделение — и галочки в окне тоже.
    await tester.tap(selectAll);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(selectAll).value, isFalse);
    expect(rows().every((c) => c.value == false), isTrue);
    expect(find.text('Восстановить всё'), findsOneWidget);
  });

  testWidgets('общая галочка в корне снимка и в поиске', (tester) async {
    final a = agent();
    await openRestore(tester, a);
    await tester.tap(find.byKey(const ValueKey('snapshot-$_id')));
    await tester.pumpAndSettle();

    // Корень: отмечены все корни бэкапа.
    await tester.tap(find.byKey(const ValueKey('select-all')));
    await tester.pumpAndSettle();
    expect(find.text('Выбрано: 1'), findsOneWidget);
    await tester.tap(find.text('Восстановить выбранное'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('restore-start')));
    await tester.pumpAndSettle();
    expect(a.last('restore')['paths'], [_root]);
    // Дать снекбару «Восстановление началось» уйти: он закрывает кнопку внизу.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Снимаем выделение (кнопка внизу под снекбаром — берём галочку в окне
    // выбора), затем поиск: отмечается всё найденное.
    await tester.tap(find.byKey(const ValueKey('select-all')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('search')), 'отчёт');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    // В поиске галочка означает все найденные, а не папку.
    expect(find.text('Выбрать все найденные'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('select-all')));
    await tester.pumpAndSettle();
    expect(find.text('Выбрано: 1'), findsOneWidget);
    await tester.tap(find.text('Восстановить выбранное'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('restore-start')));
    await tester.pumpAndSettle();
    expect(a.last('restore')['paths'], ['$_root/отчёт.odt']);
  });

  testWidgets('версии файла: восстановить старую в другую папку с заменой', (
    tester,
  ) async {
    final a = agent();
    await openRestore(tester, a, picked: '/tmp/Старые');
    await tester.tap(find.byKey(const ValueKey('snapshot-$_id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_root));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Версии файла'));
    await tester.pumpAndSettle();
    expect(a.last('versions'), {
      'path': [_root, 'отчёт.odt'],
    });
    expect(find.text('нет в этом снимке'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('version-old0001')),
        matching: find.text('Восстановить'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('where-folder')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Выбрать папку'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('existing-overwrite')));
    await tester.tap(find.byKey(const ValueKey('wait')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Не ждать — восстановить то, что доступно').last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('restore-start')));
    await tester.pumpAndSettle();
    expect(a.last('restore'), {
      'snapshot': 'old0001',
      'paths': ['$_root/отчёт.odt'],
      'target': '/tmp/Старые',
      'existing': 'overwrite',
      'renameSuffix': 'восстановлено',
      'waitMinutes': 0,
    });
  });

  testWidgets('ожидание узлов: сколько файлов, какие, сколько ещё ждём', (
    tester,
  ) async {
    final a = agent(
      status: agentStatus(
        status: 'working',
        job: {
          'kind': 'restore',
          'trigger': 'manual',
          'progress': {
            'files': 120,
            'bytes': 300 << 20,
            'totalBytes': 1 << 30,
            'waitingFiles': 7,
            'waitingPaths': ['$_root/big/file-1.txt', '$_root/big/file-2.txt'],
            'waitingReason': 'у сегмента 8 фрагментов из нужных 10',
            'nextRetryMs': 9000,
            'waitLeftMs': 50 * 60000,
          },
        },
      ),
    );
    await openRestore(tester, a);
    expect(find.text('Текущее восстановление'), findsOneWidget);
    expect(find.byKey(const ValueKey('restore-waiting')), findsOneWidget);
    expect(find.text('7 файлов ждут хранителей'), findsOneWidget);
    expect(find.text('• $_root/big/file-1.txt'), findsOneWidget);
    expect(find.text('и ещё 5'), findsOneWidget);
    expect(find.text('Следующая попытка — в течение минуты'), findsOneWidget);
    expect(find.text('Ждём ещё не дольше 50 минут'), findsOneWidget);
    expect(find.textContaining('8 фрагментов из нужных 10'), findsOneWidget);
    expect(find.textContaining('300,0 МиБ из 1,0 ГиБ'), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(a.calls.last.$1, 'cancel');
  });

  testWidgets('итог последнего восстановления', (tester) async {
    final status = agentStatus()
      ..['lastRestore'] = {
        'kind': 'restore',
        'outcome': 'partial',
        'finishedAt': '2026-10-27T11:00:00Z',
        'result': {
          'originalLocation': true,
          'files': 10,
          'bytes': 4096,
          'skippedExisting': 2,
          'renamedCount': 3,
          'errors': [
            {'path': '$_root/b.txt', 'reason': 'нет фрагментов'},
          ],
        },
      };
    await openRestore(tester, agent(status: status));
    expect(find.text('Последнее восстановление'), findsOneWidget);
    expect(find.text('На исходное место'), findsOneWidget);
    expect(find.text('• $_root/b.txt — нет фрагментов'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('окончание восстановления: сообщение и снятые галочки', (
    tester,
  ) async {
    final a = agent();
    await openRestore(tester, a);
    await tester.tap(find.byKey(const ValueKey('snapshot-$_id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_root));
    await tester.pumpAndSettle();
    await tester.tap(find.text('отчёт.odt'));
    await tester.pumpAndSettle();
    expect(find.text('Выбрано: 1'), findsOneWidget);

    await tester.tap(find.text('Восстановить выбранное'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('restore-start')));
    await tester.pumpAndSettle();
    expect(a.last('restore')['paths'], ['$_root/отчёт.odt']);

    // Задание закончилось успешно: внизу — итог, галочки сняты.
    a.emit('job_finished', {
      'kind': 'restore',
      'outcome': 'ok',
      'finishedAt': '2026-10-27T11:00:00Z',
      'result': {'originalLocation': true, 'files': 10, 'bytes': 4096},
    });
    await tester.pumpAndSettle();
    expect(
      find.text('Восстановление завершено: 10 файлов · 4,0 КиБ'),
      findsOneWidget,
    );
    expect(find.text('Выбрано: 1'), findsNothing);
    expect(find.text('Восстановить всё'), findsOneWidget);
    expect(
      tester.widget<Checkbox>(find.byKey(const ValueKey('select-all'))).value,
      isFalse,
    );

    // Агент отдал итог в status — под деревом остаётся карточка с итогом.
    a.update(
      status: agentStatus()
        ..['lastRestore'] = {
          'kind': 'restore',
          'outcome': 'ok',
          'finishedAt': '2026-10-27T11:00:00Z',
          'result': {'originalLocation': true, 'files': 10, 'bytes': 4096},
        },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Последнее восстановление'), findsOneWidget);
  });

  testWidgets('ошибка восстановления — сообщение внизу экрана', (tester) async {
    final a = agent();
    await openRestore(tester, a);
    await tester.tap(find.byKey(const ValueKey('snapshot-$_id')));
    await tester.pumpAndSettle();

    a.emit('job_finished', {
      'kind': 'restore',
      'outcome': 'failed',
      'error': 'нет доступа к папке',
    });
    await tester.pumpAndSettle();
    expect(
      find.text('Восстановление не удалось: нет доступа к папке'),
      findsOneWidget,
    );
  });
}
