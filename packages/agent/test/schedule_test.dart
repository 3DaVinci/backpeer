import 'dart:io';

import 'package:agent/agent.dart';
import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  final t0 = DateTime.utc(2026, 10, 27, 12);

  JobRecord record(JobOutcome outcome, {int minutes = 5}) => JobRecord(
    startedAt: t0,
    finishedAt: t0.add(Duration(minutes: minutes)),
    outcome: outcome,
  );

  DateTime? nextAt(
    AgentSettings settings,
    AgentState state, {
    DateTime? now,
    bool retrySoon = false,
  }) =>
      nextScheduledBackup(settings, state, now: now, retrySoon: retrySoon)?.at;

  group('расписание', () {
    final settings = AgentSettings(paths: ['/data']);

    test('нет папок или только вручную — не по расписанию', () {
      expect(nextAt(AgentSettings(), AgentState()), isNull);
      expect(
        nextAt(
          AgentSettings(paths: ['/data'], intervalMinutes: null),
          AgentState(lastBackup: record(JobOutcome.ok)),
        ),
        isNull,
      );
    });

    test('первый бэкап — сразу', () {
      final next = nextAt(settings, AgentState())!;
      expect(next.isBefore(DateTime.now()), isTrue);
    });

    test('после удачного — интервал от начала', () {
      for (final outcome in [JobOutcome.ok, JobOutcome.partial]) {
        expect(
          nextAt(settings, AgentState(lastBackup: record(outcome))),
          t0.add(const Duration(minutes: 60)),
        );
      }
    });

    test(
      'после неудачного — повтор через retryMinutes, не позже интервала',
      () {
        expect(
          nextAt(settings, AgentState(lastBackup: record(JobOutcome.failed))),
          t0.add(const Duration(minutes: 15)),
        );
        expect(
          nextAt(
            AgentSettings(paths: ['/d'], intervalMinutes: 3),
            AgentState(lastBackup: record(JobOutcome.failed)),
          ),
          t0.add(const Duration(minutes: 8)),
        );
      },
    );

    test('незаконченный бэкап — сразу, даже при ручном режиме', () {
      final started = t0.add(const Duration(hours: 1));
      expect(
        nextAt(
          AgentSettings(paths: ['/d'], intervalMinutes: null),
          AgentState(lastBackup: record(JobOutcome.ok), interrupted: started),
        ),
        started,
      );
    });
  });

  group('часы и проверка', () {
    test('разрешённые часы: внутри — как есть, вне — начало окна', () {
      const night = BackupHours(22, 7);
      expect(night.contains(23), isTrue);
      expect(night.contains(3), isTrue);
      expect(night.contains(7), isFalse);
      expect(night.contains(12), isFalse);
      const day = BackupHours(9, 18);
      expect(day.contains(9), isTrue);
      expect(day.contains(18), isFalse);

      final noon = DateTime(2026, 10, 27, 12);
      // Пора было час назад, сейчас полдень: ждать 22:00.
      expect(
        fitHours(noon.subtract(const Duration(hours: 1)), night, noon),
        DateTime(2026, 10, 27, 22),
      );
      // Пора в 3 ночи завтра — в окне.
      final early = DateTime(2026, 10, 28, 3);
      expect(fitHours(early, night, noon), early);
      // Пора в 19:00, окно 9–18: завтра в 9.
      expect(
        fitHours(DateTime(2026, 10, 27, 19), day, noon),
        DateTime(2026, 10, 28, 9),
      );
      // Пора в 7:30, окно 9–18: сегодня в 9.
      expect(
        fitHours(DateTime(2026, 10, 27, 7, 30), day, DateTime(2026, 10, 27, 6)),
        DateTime(2026, 10, 27, 9),
      );
      expect(fitHours(early, null, noon), early);
      final past = DateTime(2026, 10, 27, 10);
      expect(fitHours(past, day, noon), past, reason: 'пора и окно открыто');
    });

    test('бэкап по расписанию — в разрешённые часы', () {
      final noon = DateTime(2026, 10, 27, 12);
      final s = AgentSettings(paths: ['/d'], hours: const BackupHours(1, 5));
      expect(nextAt(s, AgentState(), now: noon), DateTime(2026, 10, 28, 1));
      // Незаконченный бэкап тоже ждёт окна.
      expect(
        nextAt(s, AgentState(interrupted: noon), now: noon),
        DateTime(2026, 10, 28, 1),
      );
    });

    test('проверка: через интервал после удачного бэкапа и проверки', () {
      final settings = AgentSettings(paths: ['/d']);
      expect(nextScheduledVerify(settings, AgentState()), isNull);
      final state = AgentState(lastOkBackupAt: t0);
      expect(
        nextScheduledVerify(settings, state),
        t0.add(const Duration(hours: 24)),
      );
      state.record('verify', record(JobOutcome.ok));
      expect(
        nextScheduledVerify(settings, state),
        t0.add(const Duration(hours: 24)),
      );
      expect(
        nextScheduledVerify(
          AgentSettings(paths: ['/d'], verifyIntervalHours: null),
          state,
        ),
        isNull,
      );
      state.interrupted = t0;
      expect(nextScheduledVerify(settings, state), isNull);
    });

    test('история: последние 100, удачный бэкап запоминается', () {
      final state = AgentState();
      for (var i = 0; i < 120; i++) {
        state.record(
          'backup',
          record(i.isEven ? JobOutcome.ok : JobOutcome.failed),
        );
      }
      expect(state.history, hasLength(AgentState.historyLimit));
      expect(state.lastBackup!.outcome, JobOutcome.failed);
      expect(state.lastOkBackupAt, t0.add(const Duration(minutes: 5)));
    });
  });

  group('здоровье', () {
    final settings = AgentSettings(paths: ['/d']);
    final now = t0.add(const Duration(hours: 1));

    HealthReport health(AgentState state) =>
        assessHealth(settings, state, now: now);

    JobRecord verify(Map<String, Object?> result) => JobRecord(
      startedAt: t0,
      finishedAt: t0,
      outcome: JobOutcome.ok,
      result: result,
    );

    test('нет бэкапа — неизвестно; удачный — в порядке', () {
      expect(health(AgentState()).state, HealthState.unknown);
      final ok = AgentState()..record('backup', record(JobOutcome.ok));
      final report = health(ok);
      expect(report.state, HealthState.ok);
      expect(report.reasons.single.code, 'never_verified');
    });

    test('требует внимания: бэкап не удался, давно не было, риск', () {
      final failed = AgentState()
        ..record('backup', record(JobOutcome.ok))
        ..record('backup', record(JobOutcome.failed));
      expect(health(failed).state, HealthState.attention);
      expect(health(failed).reasons.first.code, 'backup_failed');

      final stale = AgentState()..record('backup', record(JobOutcome.ok));
      final later = assessHealth(
        settings,
        stale,
        now: t0.add(const Duration(days: 3)),
      );
      expect(later.state, HealthState.attention);
      expect(later.reasons.first.code, 'backup_stale');

      for (final (result, code, state) in [
        ({'unrecoverable': 2}, 'unrecoverable', HealthState.attention),
        ({'atRisk': 1}, 'at_risk', HealthState.attention),
        // Не удалось связаться с узлами: проверка неполная, но это не
        // потеря данных и не повод для тревоги.
        ({'unchecked': 4}, 'verify_failed', HealthState.ok),
        ({'problems': 3}, 'fragments_missing', HealthState.ok),
      ]) {
        final s = AgentState()
          ..record('backup', record(JobOutcome.ok))
          ..record('verify', verify(result));
        expect(health(s).state, state, reason: code);
        expect(health(s).reasons.single.code, code);
      }
      final a = AgentState()
        ..record('backup', record(JobOutcome.ok))
        ..record('verify', verify({'atRisk': 1}));
      final b = AgentState()
        ..record('backup', record(JobOutcome.ok))
        ..record('verify', verify({'unrecoverable': 1}));
      expect(health(a).signature, isNot(health(b).signature));
    });
  });

  group('настройки и состояние', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('fs-agent-set-'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('по умолчанию, слияние, сохранение', () {
      final file = File('${dir.path}/settings.json');
      final defaults = AgentSettings.load(file);
      expect(defaults.paths, isEmpty);
      expect(defaults.intervalMinutes, 60);
      expect(defaults.excludePresets, ExcludePreset.defaults);
      expect(defaults.hours, isNull);
      expect(defaults.onlyOnAcPower, isFalse);
      final next = defaults.merge({
        'paths': ['/a', '/b'],
        'intervalMinutes': null,
        'excludePresets': ['development'],
        'hours': {'from': 22, 'to': 6},
        'onlyOnAcPower': true,
      })..save(file);
      final loaded = AgentSettings.load(file);
      expect(loaded.paths, ['/a', '/b']);
      expect(loaded.intervalMinutes, isNull);
      expect(loaded.excludePresets, [ExcludePreset.development]);
      expect(loaded.hours!.from, 22);
      expect(loaded.onlyOnAcPower, isTrue);
      expect(loaded.excludeRulesList, contains('node_modules/'));
      expect(next.toJson(), loaded.toJson());
    });

    test('неверные значения — ConfigException', () {
      for (final bad in [
        {'paths': '/a'},
        {
          'paths': [1],
        },
        {'intervalMinutes': 0},
        {'intervalMinutes': 'час'},
        {
          'excludePresets': ['нет такого'],
        },
        {
          'hours': {'from': 5, 'to': 5},
        },
        {
          'hours': {'from': 24, 'to': 5},
        },
        {'onlyOnAcPower': 'да'},
        {'verifyIntervalHours': 0},
      ]) {
        expect(
          () => AgentSettings().merge(bad),
          throwsA(isA<ConfigException>()),
          reason: '$bad',
        );
      }
    });

    test('состояние переживает перезапуск; испорченный файл — пустое', () {
      final file = File('${dir.path}/state.json');
      AgentState(
        lastBackup: JobRecord(
          startedAt: t0,
          finishedAt: t0,
          outcome: JobOutcome.partial,
          result: const {'files': 3},
        ),
        interrupted: t0,
      ).save(file);
      final state = AgentState.load(file);
      expect(state.lastBackup!.outcome, JobOutcome.partial);
      expect(state.lastBackup!.result, {'files': 3});
      expect(state.interrupted, t0);
      file.writeAsStringSync('{"lastBackup": {"startedAt": 1}}');
      expect(AgentState.load(file).lastBackup, isNull);
      file.writeAsStringSync('не json');
      expect(AgentState.load(file).interrupted, isNull);
    });
  });

  group('задачи бэкапа', () {
    JobRecord taskRecord(String id, JobOutcome outcome, {int minutes = 5}) =>
        JobRecord(
          startedAt: t0,
          finishedAt: t0.add(Duration(minutes: minutes)),
          outcome: outcome,
          result: {'taskId': id},
        );

    const docs = BackupTask(
      id: 'docs',
      name: 'Документы',
      paths: ['/data/docs'],
    );
    const photo = BackupTask(
      id: 'photo',
      name: 'Фото',
      paths: ['/data/photo'],
      intervalMinutes: 24 * 60,
    );

    test('ближайшая задача и разные интервалы', () {
      final settings = AgentSettings(tasks: [docs, photo]);
      // Обе ещё не запускались — первая в списке.
      expect(nextScheduledBackup(settings, AgentState())!.task.id, 'docs');

      // Документы сделаны, фото — нет: фото ждёт с самого начала.
      final state = AgentState()
        ..record('backup', taskRecord('docs', JobOutcome.ok));
      expect(state.taskBackups['docs']!.outcome, JobOutcome.ok);
      expect(nextScheduledBackup(settings, state)!.task.id, 'photo');

      // Обе сделаны: документы раньше (интервал 1 ч против 24 ч).
      state.record('backup', taskRecord('photo', JobOutcome.ok));
      final next = nextScheduledBackup(settings, state)!;
      expect(next.task.id, 'docs');
      expect(next.at, t0.add(const Duration(minutes: 60)));
    });

    test('выключенная задача и задача без папок не запускаются', () {
      final off = docs.copyWith(enabled: false);
      final empty = photo.copyWith(paths: const []);
      expect(
        nextScheduledBackup(AgentSettings(tasks: [off, empty]), AgentState()),
        isNull,
      );
      expect(
        nextScheduledBackup(
          AgentSettings(tasks: [off, photo]),
          AgentState(),
        )!.task.id,
        'photo',
      );
    });

    test('свои часы задачи', () {
      final night = docs.copyWith(hours: const BackupHours(1, 5));
      final noon = DateTime(2026, 10, 27, 12);
      expect(
        nextScheduledBackup(
          AgentSettings(tasks: [night]),
          AgentState(),
          now: noon,
        )!.at,
        DateTime(2026, 10, 28, 1),
      );
      // Часы другой задачи не мешают.
      final day = photo.copyWith(hours: const BackupHours(9, 18));
      expect(
        nextScheduledBackup(
          AgentSettings(tasks: [day]),
          AgentState(),
          now: noon,
        )!.at.isAfter(noon),
        isFalse,
        reason: 'сейчас в окне — пора',
      );
    });

    test('повтор после сбоя — сразу по пробуждению сети', () {
      final state = AgentState()
        ..record('backup', taskRecord('docs', JobOutcome.failed));
      final normal = nextScheduledBackup(AgentSettings(tasks: [docs]), state)!;
      expect(normal.at, t0.add(const Duration(minutes: 15)));
      final soon = nextScheduledBackup(
        AgentSettings(tasks: [docs]),
        state,
        retrySoon: true,
      )!;
      expect(soon.at.isBefore(DateTime.now()), isTrue);
    });

    test('незаконченная задача — сразу, даже при ручном режиме', () {
      final manual = docs.copyWith(intervalMinutes: null);
      final started = t0.add(const Duration(hours: 1));
      final next = nextScheduledBackup(
        AgentSettings(tasks: [manual, photo]),
        AgentState(interrupted: started, interruptedTask: 'docs'),
      )!;
      expect(next.task.id, 'docs');
      expect(next.at, started);
    });

    test('итог задания обновляет последний бэкап задачи', () {
      final state = AgentState()
        ..record(
          'backup',
          JobRecord(
            startedAt: t0,
            finishedAt: t0,
            outcome: JobOutcome.ok,
            result: const {
              'taskIds': ['docs', 'photo'],
            },
          ),
        );
      expect(state.taskBackups['docs']!.outcome, JobOutcome.ok);
      expect(state.taskBackups['photo']!.outcome, JobOutcome.ok);
    });
  });

  group('настройки задач', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('fs-agent-tasks-'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('задачи сохраняются, старые поля — одна задача', () {
      final file = File('${dir.path}/settings.json');
      final settings = AgentSettings(
        tasks: const [
          BackupTask(
            id: 'docs',
            name: 'Документы',
            paths: ['/a', '/b'],
            intervalMinutes: null,
            hours: BackupHours(22, 6),
          ),
          BackupTask(id: 'photo', paths: ['/c']),
        ],
        verifyHours: const BackupHours(1, 5),
      )..save(file);
      final loaded = AgentSettings.load(file);
      expect(loaded.tasks, hasLength(2));
      expect(loaded.tasks.first.id, 'docs');
      expect(loaded.tasks.first.paths, ['/a', '/b']);
      expect(loaded.tasks.first.intervalMinutes, isNull);
      expect(loaded.tasks.first.hours!.from, 22);
      expect(loaded.tasks.last.enabled, isTrue);
      expect(loaded.verifyHours!.to, 5);
      expect(loaded.toJson(), settings.toJson());

      file.writeAsStringSync(
        '{"paths": ["/old"], "intervalMinutes": 5, "hours": {"from": 1, "to": 4}}',
      );
      final legacy = AgentSettings.load(file);
      expect(legacy.tasks.single.id, 'default');
      expect(legacy.tasks.single.paths, ['/old']);
      expect(legacy.tasks.single.intervalMinutes, 5);
      expect(legacy.verifyHours!.from, 1);
    });

    test('неверные задачи — ConfigException', () {
      for (final bad in <Object?>[
        {'tasks': 'нет'},
        {
          'tasks': [
            {
              'id': '',
              'paths': ['/a'],
            },
          ],
        },
        {
          'tasks': [
            {
              'id': 'a',
              'paths': ['/a'],
            },
            {
              'id': 'a',
              'paths': ['/b'],
            },
          ],
        },
        {
          'tasks': [
            {
              'id': 'a',
              'paths': ['относительный'],
            },
          ],
        },
        {
          'tasks': [
            {
              'id': 'a',
              'paths': ['/a'],
              'intervalMinutes': 0,
            },
          ],
        },
        {
          'tasks': [
            {
              'id': 'a',
              'paths': ['/a'],
              'enabled': 'да',
            },
          ],
        },
      ]) {
        expect(
          () => AgentSettings.fromJson(bad! as Map<String, Object?>),
          throwsA(isA<ConfigException>()),
          reason: '$bad',
        );
      }
    });
  });
}
