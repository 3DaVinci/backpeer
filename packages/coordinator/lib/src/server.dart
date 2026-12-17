import 'dart:async';
import 'dart:io';

import 'package:coordinator/src/audits/audit_service.dart';
import 'package:coordinator/src/auth/key_directory.dart';
import 'package:coordinator/src/auth/request_verifier.dart';
import 'package:coordinator/src/config.dart';
import 'package:coordinator/src/db/database.dart';
import 'package:coordinator/src/db/migrations.dart';
import 'package:coordinator/src/db/postgres_key_directory.dart';
import 'package:coordinator/src/economy/economy_service.dart';
import 'package:coordinator/src/geo/geo_database.dart';
import 'package:coordinator/src/log.dart';
import 'package:coordinator/src/nodes/node_channels.dart';
import 'package:coordinator/src/nodes/rendezvous.dart';
import 'package:coordinator/src/repair/repair_service.dart';
import 'package:coordinator/src/rpc/api_handler.dart';
import 'package:coordinator/src/rpc/database_service.dart';
import 'package:coordinator/src/rpc/methods.dart';
import 'package:coordinator/src/rpc/service.dart';
import 'package:coordinator/src/segments/allocated_gc.dart';
import 'package:coordinator/src/settings/settings_store.dart';
import 'package:coordinator/src/settings/settings_watcher.dart';
import 'package:coordinator/src/signer/ticket_signer.dart';
import 'package:coordinator/src/stats/network_stats.dart';
import 'package:core/core.dart' hide ConfigException;
import 'package:fixnum/fixnum.dart';
import 'package:logging/logging.dart';
import 'package:protocol/protocol.dart' as pb;
import 'package:shelf/shelf_io.dart' as shelf_io;

/// Запущенный координатор: HTTP-сервер поверх базы и канал команд узлов
/// (`GET /api/v1/NodeChannel`, [channels]).
final class CoordinatorServer {
  new _(
    this._http,
    this._db,
    this._signer,
    this.channels,
    this._watch,
    this.rendezvous,
    this.audits,
    this.repair,
    this.economy,
    this.allocatedGc,
    this._settings,
  );

  /// Открывает базу, проверяет версию схемы и начинает слушать порт.
  /// Схема должна быть актуальной (`coordinator migrate`), если не задан
  /// [migrate]. Ключ пропусков relay читается из `relay.pass_key_file`.
  static Future<CoordinatorServer> start(
    CoordinatorConfig config, {
    required CryptoProvider crypto,
    CoordinatorService Function(Database db)? service,
    bool migrate = false,
  }) async {
    final relayPassKey = switch (config.relay.passKeyFile) {
      final path? when service == null => await Ed25519KeyFile.load(
        path,
        crypto,
      ),
      _ => null,
    };
    final db = Database.open(config.database);
    final socket = config.signerSocket;
    final signer = socket == null ? null : SocketTicketSigner(socket);
    RendezvousService? rendezvous;
    AuditService? audits;
    RepairService? repair;
    EconomyService? economy;
    AllocatedSegmentGc? allocatedGc;
    SettingsWatcher? settingsWatch;
    try {
      final migrator = Migrator(db);
      final version = migrate
          ? await migrator.migrate()
          : await migrator.currentVersion();
      if (version != migrator.latestVersion) {
        throw MigrationException(
          'схема базы версии $version, нужна ${migrator.latestVersion}: '
          'выполните coordinator migrate',
        );
      }
      final limits = config.limits;
      // Справочник geoip: без него узлы остаются без места, а карта на
      // сайте пуста. Ошибка в файле — отказ запуска, а не тихие пустые
      // города.
      GeoDatabase? geo;
      final geoDirectory = config.geoIpDirectory;
      if (service == null && geoDirectory != null) {
        try {
          geo = await GeoDatabase.open(geoDirectory);
        } on GeoDatabaseException catch (e) {
          throw ConfigException('geoip.dir: ${e.message}');
        }
        if (geo == null) {
          _log.warning(LogEvent('geoip_empty', {'dir': geoDirectory}));
        }
      }
      final coordinatorService =
          service?.call(db) ??
          DatabaseCoordinatorService(
            db: db,
            crypto: crypto,
            config: config,
            signer: signer,
            relayPassKey: relayPassKey,
            geo: geo,
          );
      final verifier = RequestVerifier(
        crypto: crypto,
        keys: RelayKeyDirectory(PostgresKeyDirectory(db), [
          for (final r in config.relay.servers) r.publicKey,
        ]),
      );
      final ipLimiter = RateLimiter(
        perSecond: limits.ipPerSecond,
        burst: limits.ipBurst,
      );
      final keyLimiter = RateLimiter(
        perSecond: limits.keyPerSecond,
        burst: limits.keyBurst,
      );
      final statsLimiter = RateLimiter(
        perSecond: config.stats.perMinute / 60,
        burst: config.stats.perMinute.clamp(1, 1 << 30),
      );
      final stats = NetworkStatsService(
        db,
        policy: config.stats,
        onlineWindow: config.nodes.onlineWindow,
      );
      if (config.stats.enabled && config.stats.allowedOrigins.isEmpty) {
        _log.warning(
          const LogEvent('stats_no_origins', {
            'note': 'сводка о сети недоступна браузеру: задайте stats.origins',
          }),
        );
      }
      final handler = ApiHandler(
        methods: coordinatorMethods(coordinatorService),
        verifier: verifier,
        ipLimiter: ipLimiter,
        keyLimiter: keyLimiter,
        healthCheck: db.ping,
        stats: stats,
        statsLimiter: statsLimiter,
        trustForwardedFor: config.trustForwardedFor,
      );
      final channels = NodeChannels(
        service: coordinatorService,
        verifier: verifier,
        keys: verifier.keys,
        ipLimiter: ipLimiter,
        keyLimiter: keyLimiter,
        policy: config.channels,
        trustForwardedFor: config.trustForwardedFor,
      );
      if (coordinatorService case final DatabaseCoordinatorService s) {
        await SettingsStore.syncBase(db, config);
        rendezvous = s.rendezvousService..channels = channels;
        await rendezvous.start();
        audits = (s.audits..channels = channels)..start();
        repair = (s.repair..channels = channels)..start();
        economy = s.economy..start();
        allocatedGc = s.allocatedGc..start();
        settingsWatch = SettingsWatcher(
          db: db,
          base: config,
          onApply: (settings) {
            final limits = settings.limits;
            ipLimiter.update(
              perSecond: limits.ipPerSecond,
              burst: limits.ipBurst,
            );
            keyLimiter.update(
              perSecond: limits.keyPerSecond,
              burst: limits.keyBurst,
            );
            s.login.updateIpLimit(
              perSecond: limits.loginPerMinute / 60,
              burst: limits.loginBurst,
            );
            handler.trustForwardedFor = settings.trustForwardedFor;
            channels.trustForwardedFor = settings.trustForwardedFor;
            s.accounts.maxDevices = settings.maxDevices;
            s.objects.maxAccountBytes = settings.maxObjectBytes;
            s.nodes.applyPolicy(
              settings.nodes,
              probation: settings.placement.probation,
            );
            s.segments.applyPolicy(settings.placement);
            s.health.applyPolicy(settings.nodes);
            s.pairing.policy = settings.pairing;
            s.relay.applyPolicy(settings.relay);
            s.rendezvousService.applyPolicy(settings.rendezvous);
            s.economy.policy = settings.economy;
            s.allocatedGc.applyPolicy(settings.allocated);
            channels.policy = settings.channels;
            stats.applyPolicy(
              settings.stats,
              onlineWindow: settings.nodes.onlineWindow,
            );
            statsLimiter.update(
              perSecond: settings.stats.perMinute / 60,
              burst: settings.stats.perMinute.clamp(1, 1 << 30),
            );
            repair?.applyPolicy(settings.repair);
            audits?.applyPolicy(settings.audits);
          },
        )..start();
      }
      // Новый отзыв устройства — узлы в канале дочитывают ListRevocations
      // сразу, не дожидаясь heartbeat.
      // ignore: cancel_subscriptions — отменяется в close.
      final watch = switch (coordinatorService) {
        final DatabaseCoordinatorService s => s.accounts.revocations.listen(
          (sequence) => channels.broadcast(
            pb.CoordinatorChannelMessage(
              syncRevocations: pb.SyncRevocationsCommand(
                sequence: Int64(sequence),
              ),
            ),
          ),
        ),
        _ => null,
      };
      final context = _tls(config);
      final http = context == null
          ? await HttpServer.bind(config.host, config.port)
          : await HttpServer.bindSecure(config.host, config.port, context);
      shelf_io.serveRequests(
        http.where((request) {
          if (!channels.handles(request)) return true;
          unawaited(channels.handle(request));
          return false;
        }),
        handler.call,
        poweredByHeader: null,
      );
      // Сервер сам ограничивает тело; простаивающие соединения закрываем.
      http
        ..idleTimeout = const Duration(seconds: 60)
        ..autoCompress = false;
      _log.info(
        LogEvent('listening', {
          'port': http.port,
          'tls': config.tlsCertificate != null,
          'schema': version,
          'signer': signer != null,
          'rendezvous': ?rendezvous?.ports,
          'relays': config.relay.servers.length,
          'audits': audits != null && config.audits.enabled,
          'repair': repair != null && config.repair.enabled,
          'geo': geo?.ranges,
          'stats': stats.policy.enabled,
          'forwarded_for': config.trustForwardedFor,
        }),
      );
      if (!config.placement.distinctSubnets) {
        _log.warning(
          const LogEvent('placement_subnets_not_distinct', {
            'note': 'только для локального стенда',
          }),
        );
      }
      return CoordinatorServer._(
        http,
        db,
        signer,
        channels,
        watch,
        rendezvous,
        audits,
        repair,
        economy,
        allocatedGc,
        settingsWatch,
      );
    } on Object {
      await settingsWatch?.close();
      await allocatedGc?.close();
      await economy?.close();
      await repair?.close();
      await audits?.close();
      await rendezvous?.close();
      await signer?.close();
      await db.close();
      rethrow;
    }
  }

  static final _log = Logger('coordinator');

  final HttpServer _http;
  final Database _db;
  final TicketSigner? _signer;
  final StreamSubscription<int>? _watch;

  /// Открытые каналы команд узлов.
  final NodeChannels channels;

  /// Сведение узлов; `null` — сервис без базы (тесты).
  final RendezvousService? rendezvous;

  /// Аудиты хранения; `null` — сервис без базы (тесты).
  final AuditService? audits;

  /// Ремонт сегментов; `null` — сервис без базы (тесты).
  final RepairService? repair;

  /// Ежедневный расчёт кредитов; `null` — сервис без базы (тесты).
  final EconomyService? economy;

  /// Уборка размещённых, но не подтверждённых сегментов.
  final AllocatedSegmentGc? allocatedGc;

  /// Слежение за изменяемыми настройками; `null` — сервис без базы.
  final SettingsWatcher? _settings;

  int get port => _http.port;

  Future<void> close() async {
    await _watch?.cancel();
    await _settings?.close();
    await allocatedGc?.close();
    await economy?.close();
    await repair?.close();
    await audits?.close();
    await channels.close();
    await rendezvous?.close();
    await _http.close();
    await _signer?.close();
    await _db.close();
    _log.info(const LogEvent('stopped'));
  }

  static SecurityContext? _tls(CoordinatorConfig config) {
    final cert = config.tlsCertificate;
    final key = config.tlsPrivateKey;
    if (cert == null || key == null) return null;
    return SecurityContext()
      ..useCertificateChain(cert)
      ..usePrivateKey(key);
  }
}
