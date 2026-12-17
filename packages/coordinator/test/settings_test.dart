import 'dart:typed_data';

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
      expect(settings.placement.distinctSubnets, isTrue);
      expect(settings.nodes.heartbeatInterval, const Duration(minutes: 5));
      expect(settings.relay.servers, isEmpty);
    });

    test('переопределения меняют политики без конфига', () {
      final settings = RuntimeSettings.from(const CoordinatorConfig(), const {
        'repair.enabled': false,
        'repair.lazy_hours': 0,
        'repair.max_jobs': 4,
        'audits.enabled': false,
        'limits.ip_per_second': 3.5,
        'limits.ip_burst': 7,
        'placement.distinct_subnets': false,
        'placement.min_availability': 0.8,
        'placement.probation_hours': 24,
        'nodes.heartbeat_seconds': 60,
        'nodes.check_private_addresses': true,
        'accounts.max_devices': 9,
        'channels.max_connections': 42,
        'relay.per_minute': 5,
        'stats.origins': 'https://a.example, https://b.example',
      });
      expect(settings.repair.enabled, isFalse);
      expect(settings.repair.lazyDelay, Duration.zero);
      expect(settings.repair.maxJobs, 4);
      expect(settings.audits.enabled, isFalse);
      expect(settings.limits.ipPerSecond, 3.5);
      expect(settings.limits.ipBurst, 7);
      expect(settings.placement.distinctSubnets, isFalse);
      expect(settings.placement.minAvailability, 0.8);
      expect(settings.placement.probation, const Duration(hours: 24));
      expect(settings.nodes.heartbeatInterval, const Duration(seconds: 60));
      expect(settings.nodes.checkPrivateAddresses, isTrue);
      expect(settings.maxDevices, 9);
      expect(settings.channels.maxConnections, 42);
      expect(settings.relay.perMinute, 5);
      expect(settings.stats.allowedOrigins, [
        'https://a.example',
        'https://b.example',
      ]);
    });

    test('поля запуска relay/rendezvous сохраняются при переопределении', () {
      final base = CoordinatorConfig(
        relay: RelayPolicy(
          servers: [
            RelayServerInfo(
              name: 'r1',
              endpoint: '127.0.0.1:7000',
              publicKey: Uint8List(32),
            ),
          ],
          passKeyFile: '/keys/pass',
        ),
        rendezvous: const RendezvousPolicy(
          publicHost: 'rendezvous.example',
          host: '127.0.0.1',
          port: 9999,
        ),
      );
      final settings = RuntimeSettings.from(base, const {
        'relay.per_minute': 5,
        'rendezvous.per_minute': 7,
      });
      expect(settings.relay.servers.single.name, 'r1');
      expect(settings.relay.passKeyFile, '/keys/pass');
      expect(settings.relay.perMinute, 5);
      expect(settings.rendezvous.publicHost, 'rendezvous.example');
      expect(settings.rendezvous.port, 9999);
      expect(settings.rendezvous.perMinute, 7);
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
