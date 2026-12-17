import 'package:coordinator/coordinator.dart';
import 'package:test/test.dart';

void main() {
  group('RuntimeSettings', () {
    test('значения по умолчанию совпадают с политиками', () {
      final settings = RuntimeSettings.from(
        const CoordinatorConfig(),
        const {},
      );
      expect(settings.repair.enabled, isTrue);
      expect(settings.repair.lazyDelay, const Duration(hours: 12));
      expect(settings.audits.enabled, isTrue);
      expect(settings.limits.ipPerSecond, 50);
    });

    test('переопределения меняют политики без конфига', () {
      final settings = RuntimeSettings.from(const CoordinatorConfig(), const {
        'repair.enabled': false,
        'repair.lazy_hours': 0,
        'repair.max_jobs': 4,
        'audits.enabled': false,
        'limits.ip_per_second': 3.5,
        'limits.ip_burst': 7,
      });
      expect(settings.repair.enabled, isFalse);
      expect(settings.repair.lazyDelay, Duration.zero);
      expect(settings.repair.maxJobs, 4);
      expect(settings.audits.enabled, isFalse);
      expect(settings.limits.ipPerSecond, 3.5);
      expect(settings.limits.ipBurst, 7);
    });

    test('неизвестный ключ и неверный диапазон отклоняются', () {
      expect(
        () => RuntimeSettings.from(const CoordinatorConfig(), {'no.such': 1}),
        throwsA(isA<RuntimeSettingsException>()),
      );
      expect(
        () => RuntimeSettings.from(const CoordinatorConfig(), {
          'repair.lazy_hours': -1,
        }),
        throwsA(isA<RuntimeSettingsException>()),
      );
      expect(
        () => RuntimeSettings.from(const CoordinatorConfig(), {
          'audits.window': 10,
          'audits.exclude_failures': 11,
        }),
        throwsA(isA<RuntimeSettingsException>()),
      );
    });
  });
}
