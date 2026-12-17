import 'dart:async';

import 'package:coordinator/src/log.dart';
import 'package:coordinator/src/segments/segment_service.dart';
import 'package:logging/logging.dart';

/// Настройки уборки размещённых, но не подтверждённых сегментов:
/// бэкап упал между `AllocateSegment` и `CommitSegment` —
/// у координатора остались `segments.state = 0` и строки `fragments`, а
/// клиент о них уже не знает (недописанные сегменты он отбрасывает).
/// Узлы не считают такие фрагменты сиротами: координатор всё ещё отдаёт
/// их в `fragments`, поэтому карантин 4.4.3 их не трогает.
///
/// Срок [ttl] с момента размещения — запас на долгую загрузку; после него
/// сегмент удаляется, место освобождается, узлам назначается сверка.
final class AllocatedSegmentPolicy {
  const new({
    this.enabled = true,
    this.ttl = const Duration(hours: 24),
    this.tick = const Duration(minutes: 10),
    this.batch = 100,
  });

  final bool enabled;

  /// Сколько сегмент может ждать подтверждения.
  final Duration ttl;

  /// Период прохода.
  final Duration tick;

  /// Сколько сегментов удалять за проход.
  final int batch;
}

/// Периодическая уборка `segments.state = 0`.
///
/// Нужна как страховка на стороне координатора: клиент может упасть,
/// закрыться или потерять связь после `AllocateSegment`, и тогда никто не
/// вызовет `DeleteSegment`. Клиентская уборка (`releasePendingSegments` в
/// пакете `core`) уменьшает число таких сегментов, но не покрывает обрыв.
final class AllocatedSegmentGc {
  new({required this.segments, this.policy = const AllocatedSegmentPolicy()});

  final SegmentService segments;
  AllocatedSegmentPolicy policy;

  static final _log = Logger('segments.gc');

  Timer? _timer;
  Future<int>? _round;
  bool _closed = false;

  /// Запускает проход сразу и дальше по [AllocatedSegmentPolicy.tick].
  void start() {
    if (!policy.enabled || _timer != null || _closed) return;
    _timer = Timer.periodic(policy.tick, (_) => unawaited(runOnce()));
    unawaited(runOnce());
  }

  /// Меняет срок, период и размер пачки уборки без перезапуска.
  void applyPolicy(AllocatedSegmentPolicy next) {
    final oldTick = policy.tick;
    policy = next;
    if (_closed) return;
    if (!policy.enabled) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer == null || oldTick != policy.tick) {
      _timer?.cancel();
      _timer = null;
      start();
    }
  }

  /// Один проход; одновременные вызовы ждут текущий.
  Future<int> runOnce() {
    final current = _round;
    if (current != null) return current;
    final round = segments
        .purgeAllocated(ttl: policy.ttl, limit: policy.batch)
        .then((removed) {
          if (removed > 0) {
            _log.info(
              LogEvent('allocated_segments_purged', {'segments': removed}),
            );
          }
          return removed;
        })
        .catchError((Object e, StackTrace stack) {
          _log.severe(const LogEvent('allocated_gc_failed'), e, stack);
          return 0;
        })
        .whenComplete(() => _round = null);
    _round = round;
    return round;
  }

  Future<void> close() async {
    _closed = true;
    _timer?.cancel();
    _timer = null;
    await _round;
  }
}
