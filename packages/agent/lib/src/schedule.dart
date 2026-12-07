import 'package:agent/src/settings.dart';
import 'package:agent/src/state.dart';

/// Когда пора бэкапить задачу и какая это задача.
final class TaskSchedule {
  const new(this.task, this.at);

  final BackupTask task;

  /// Время, когда задача должна запуститься; в прошлом — пора.
  final DateTime at;
}

/// Когда следующий бэкап по расписанию; `null` — не по расписанию (нет
/// задач с папками или все — только вручную).
///
/// - незаконченный бэкап ([AgentState.interrupted]) — сразу;
/// - бэкапа задачи ещё не было — сразу;
/// - последний не удался — через `retryMinutes`, но не позже интервала;
/// - иначе — через интервал после начала последнего: длинный бэкап не
///   сдвигает расписание.
///
/// Затем время сдвигается в разрешённые часы задачи ([BackupTask.hours]).
///
/// Остановленный пользователем бэкап считается неудачным: при отметке
/// незаконченного он всё равно продолжится сразу после снятия паузы.
TaskSchedule? nextScheduledBackup(
  AgentSettings settings,
  AgentState state, {
  DateTime? now,
  bool retrySoon = false,
}) {
  final at = now ?? DateTime.now();
  if (state.interrupted != null) {
    // Неоконченный бэкап продолжается первым: он уже начат.
    final interrupted = state.interruptedTask;
    for (final task in settings.tasks) {
      if (interrupted != null && task.id != interrupted) continue;
      if (interrupted == null && settings.tasks.length != 1) continue;
      final next = nextTaskBackup(
        settings,
        state,
        task,
        now: at,
        retrySoon: retrySoon,
      );
      if (next != null) return next;
    }
  }
  TaskSchedule? best;
  for (final task in settings.tasks) {
    final next = nextTaskBackup(
      settings,
      state,
      task,
      now: at,
      retrySoon: retrySoon,
    );
    if (next != null && (best == null || next.at.isBefore(best.at))) {
      best = next;
    }
  }
  return best;
}

/// Когда следующий бэкап [task]; `null` — задача выключена, без папок или
/// только вручную.
TaskSchedule? nextTaskBackup(
  AgentSettings settings,
  AgentState state,
  BackupTask task, {
  DateTime? now,
  bool retrySoon = false,
}) {
  final at = now ?? DateTime.now();
  if (!task.enabled || task.paths.isEmpty) return null;
  final interrupted =
      state.interrupted != null &&
      (state.interruptedTask == task.id ||
          // Старое состояние без задачи: она была одна.
          (state.interruptedTask == null && settings.tasks.length == 1));
  if (interrupted) {
    return TaskSchedule(task, fitHours(state.interrupted!, task.hours, at));
  }
  final interval = task.intervalMinutes;
  if (interval == null) return null;
  final last = _lastBackup(state, task.id);
  final DateTime due;
  if (last == null) {
    due = DateTime.fromMillisecondsSinceEpoch(0);
  } else if (last.outcome == JobOutcome.ok ||
      last.outcome == JobOutcome.partial) {
    due = last.startedAt.add(Duration(minutes: interval));
  } else {
    final retry = settings.retryMinutes < interval
        ? settings.retryMinutes
        : interval;
    due = retrySoon ? at : last.finishedAt.add(Duration(minutes: retry));
  }
  return TaskSchedule(task, fitHours(due, task.hours, at));
}

/// Последний бэкап задачи. В старом состоянии (до задач) он один на всех.
JobRecord? _lastBackup(AgentState state, String taskId) =>
    state.taskBackups[taskId] ??
    (state.taskBackups.isEmpty ? state.lastBackup : null);

/// Когда следующая проверка по расписанию; `null` — проверки только
/// вручную, удачного бэкапа ещё не было или бэкап не закончен. Первая
/// проверка — через `verifyIntervalHours` после первого удачного бэкапа,
/// дальше — через столько же после начала предыдущей (узлы уходят и без
/// новых бэкапов); тоже в разрешённые часы проверки.
DateTime? nextScheduledVerify(
  AgentSettings settings,
  AgentState state, {
  DateTime? now,
}) {
  final hours = settings.verifyIntervalHours;
  final ok = state.lastOkBackupAt;
  if (hours == null || ok == null || state.interrupted != null) return null;
  final at = switch (state.lastVerify) {
    final v? => v.startedAt.add(Duration(hours: hours)),
    null => ok.add(Duration(hours: hours)),
  };
  return fitHours(at, settings.verifyHours, now ?? DateTime.now());
}

/// Ближайшее время не раньше [at], когда местный час входит в [hours].
/// Время уже прошло и сейчас разрешённый час — [at] как есть (пора).
DateTime fitHours(DateTime at, BackupHours? hours, DateTime now) {
  if (hours == null) return at;
  final from = (at.isBefore(now) ? now : at).toLocal();
  if (hours.contains(from.hour)) return at;
  var start = DateTime(from.year, from.month, from.day, hours.from);
  if (!start.isAfter(from)) {
    start = DateTime(from.year, from.month, from.day + 1, hours.from);
  }
  return start;
}
