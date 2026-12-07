import 'dart:async';

import 'package:app/l10n/app_localizations.dart';
import 'package:app/src/app_scope.dart';
import 'package:app/src/services/process_link.dart';
import 'package:app/src/ui/format.dart';
import 'package:app/src/ui/screens/backup_screen.dart';
import 'package:app/src/ui/screens/overview_screen.dart';
import 'package:app/src/ui/widgets/section.dart';
import 'package:daemon_kit/daemon_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Задачи бэкапа (5.3.6): у каждой свои папки, частота и часы; задач
/// сколько угодно. Расписание выполняет агент, экран только меняет его
/// через `settings.tasks`.
class TasksSection extends StatelessWidget {
  const new({
    required this.agent,
    required this.status,
    required this.settings,
    super.key,
  });

  final BackgroundProcess agent;
  final Map<String, Object?>? status;
  final Map<String, Object?> settings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final muted = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final connected = agent.state == LinkState.connected;
    final tasks = tasksOf(status, settings);
    return Section(
      title: l10n.backupTasks,
      trailing: TextButton.icon(
        onPressed: connected ? () => _addTask(context, tasks) : null,
        icon: const Icon(Icons.add),
        label: Text(l10n.addBackupTask),
      ),
      children: [
        Text(l10n.backupTasksHint, style: muted),
        const SizedBox(height: 8),
        if (tasks.isEmpty) Text(l10n.noFolders),
        for (var i = 0; i < tasks.length; i++)
          _TaskCard(
            key: ValueKey(tasks[i]['id']),
            agent: agent,
            task: tasks[i],
            allTasks: tasks,
            index: i,
            status: status,
          ),
      ],
    );
  }
}

/// Задачи из `status.tasks` (с ходом расписания) или из настроек; старые
/// настройки без задач — одна задача из `paths`.
List<Map<String, Object?>> tasksOf(
  Map<String, Object?>? status,
  Map<String, Object?> settings,
) {
  if (status?['tasks'] case final List<Object?> list) {
    return [
      for (final t in list)
        if (t is Map<String, Object?>) t,
    ];
  }
  if (settings['tasks'] case final List<Object?> list) {
    return [
      for (final t in list)
        if (t is Map<String, Object?>) t,
    ];
  }
  final paths = [
    for (final p in (settings['paths'] as List<Object?>?) ?? const []) '$p',
  ];
  if (paths.isEmpty) return const [];
  return [
    {
      'id': 'default',
      'name': '',
      'paths': paths,
      'intervalMinutes': settings['intervalMinutes'],
      'hours': settings['hours'],
      'enabled': true,
    },
  ];
}

String taskDisplayName(
  AppLocalizations l10n,
  Map<String, Object?> task,
  int index,
) {
  final name = (task['name'] as String? ?? '').trim();
  return name.isEmpty ? l10n.backupTaskName(index + 1) : name;
}

/// Имя задачи по идентификатору (например, у идущего задания).
String? taskDisplayNameById(
  AppLocalizations l10n,
  List<Map<String, Object?>> tasks,
  Object? id,
) {
  if (id is! String) return null;
  final i = tasks.indexWhere((t) => t['id'] == id);
  return i < 0 ? null : taskDisplayName(l10n, tasks[i], i);
}

Map<String, Object?> taskConfig(Map<String, Object?> task) => {
  'id': task['id'],
  'name': task['name'] ?? '',
  'paths': [for (final p in (task['paths'] as List<Object?>?) ?? const []) p],
  'intervalMinutes': task['intervalMinutes'],
  'hours': task['hours'],
  'enabled': task['enabled'] ?? true,
};

Future<void> saveTasks(
  BuildContext context,
  List<Map<String, Object?>> tasks,
) => changeSettings(context, {
  'tasks': [for (final t in tasks) taskConfig(t)],
});

Future<void> _addTask(BuildContext context, List<Map<String, Object?>> tasks) {
  final id = 'task-${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
  return saveTasks(context, [
    ...tasks,
    {
      'id': id,
      'name': '',
      'paths': const <String>[],
      'intervalMinutes': 24 * 60,
      'hours': null,
      'enabled': true,
    },
  ]);
}

class _TaskCard extends StatefulWidget {
  const new({
    required this.agent,
    required this.task,
    required this.allTasks,
    required this.index,
    required this.status,
    super.key,
  });

  final BackgroundProcess agent;
  final Map<String, Object?> task;
  final List<Map<String, Object?>> allTasks;
  final int index;
  final Map<String, Object?>? status;

  @override
  State<_TaskCard> createState() => _TaskCardState();
}

class _TaskCardState extends State<_TaskCard> {
  Map<String, Object?>? _estimate;
  String? _error;
  var _estimating = false;

  static const _hour = 60;
  static const int _day = 24 * 60;
  static const int _week = 7 * 24 * 60;

  List<String> get _paths => [
    for (final p in (widget.task['paths'] as List<Object?>?) ?? const []) '$p',
  ];

  int? get _interval => widget.task['intervalMinutes'] as int?;

  Map<String, Object?>? get _hours =>
      widget.task['hours'] as Map<String, Object?>?;

  bool get _enabled => widget.task['enabled'] != false;

  bool get _connected => widget.agent.state == LinkState.connected;

  @override
  void didUpdateWidget(covariant _TaskCard old) {
    super.didUpdateWidget(old);
    if ('${old.task['paths']}' != '${widget.task['paths']}') {
      _estimate = null;
    }
  }

  bool get _busy {
    final job = widget.status?['job'];
    final paused = widget.status?['status'] == 'paused';
    return job != null || paused;
  }

  void _update(BuildContext context, Map<String, Object?> changes) {
    final tasks = [for (final t in widget.allTasks) t];
    final i = tasks.indexWhere((t) => t['id'] == widget.task['id']);
    if (i < 0) return;
    tasks[i] = {...tasks[i], ...changes};
    unawaited(saveTasks(context, tasks));
  }

  Future<void> _addFolder() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final String? folder;
    try {
      folder = await AppScope.of(context)
          .pickFolder(initialDirectory: _paths.isEmpty ? null : _paths.last);
    } on Exception {
      messenger.showSnackBar(SnackBar(content: Text(l10n.folderPickerFailed)));
      return;
    }
    if (folder == null || _paths.contains(folder) || !mounted) return;
    _update(context, {
      'paths': [..._paths, folder],
    });
  }

  Future<void> _rename() async {
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController(
      text: taskDisplayName(l10n, widget.task, widget.index),
    );
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.backupTaskRename),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 100,
          decoration: InputDecoration(hintText: l10n.backupTaskNameHint),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(l10n.backupTaskRename),
          ),
        ],
      ),
    );
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;
    _update(context, {'name': trimmed});
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final name = taskDisplayName(l10n, widget.task, widget.index);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.backupTaskRemove),
        content: Text(l10n.backupTaskRemoveConfirm(name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.backupTaskRemove),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await saveTasks(context, [
      for (final t in widget.allTasks)
        if (t['id'] != widget.task['id']) t,
    ]);
  }

  Future<void> _estimateTask() async {
    setState(() {
      _estimating = true;
      _error = null;
    });
    try {
      final result = await widget.agent.call('estimate', {
        'taskId': widget.task['id'],
      }, const Duration(minutes: 10));
      if (mounted) setState(() => _estimate = result);
    } on ControlException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _estimating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final muted = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final name = taskDisplayName(l10n, widget.task, widget.index);
    final hours = _hours;
    final last = widget.task['lastBackup'] as Map<String, Object?>?;
    final nextAt = widget.task['nextBackupAt'];
    final frequencies = <int?, String>{
      _hour: l10n.frequencyHourly,
      _day: l10n.frequencyDaily,
      _week: l10n.frequencyWeekly,
      null: l10n.manualOnly,
      if (_interval != null && ![_hour, _day, _week].contains(_interval))
        _interval: l10n.everyMinutes(_interval!),
    };
    Widget hourMenu(String label, String key, int value) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        const SizedBox(width: 8),
        DropdownButton<int>(
          value: value,
          onChanged: _connected
              ? (v) => _update(context, {
                  'hours': {...?hours, key: v},
                })
              : null,
          items: [
            for (var h = 0; h < 24; h++)
              DropdownMenuItem(value: h, child: Text(l10n.hourValue(h))),
          ],
        ),
      ],
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        leading: Icon(
          _enabled ? Icons.folder_copy_outlined : Icons.folder_off_outlined,
          color: _enabled ? null : Theme.of(context).colorScheme.outline,
        ),
        title: Text(name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _paths.isEmpty ? l10n.backupTaskNoPathsShort : _paths.join(', '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: muted,
            ),
            if (nextAt is String)
              Text(
                '${l10n.backupTaskNext}: '
                '${formatDateTime(l10n, nextAt) ?? ''}',
                style: muted,
              ),
            Text(
              last == null
                  ? '${l10n.backupTaskLast}: ${l10n.backupTaskNever}'
                  : '${l10n.backupTaskLast}: '
                        '${formatDateTime(l10n, last['finishedAt']) ?? ''} — '
                        '${outcomeName(l10n, last['outcome'])}',
              style: muted,
            ),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.backupTaskEnabled),
            value: _enabled,
            onChanged: _connected
                ? (on) => _update(context, {'enabled': on})
                : null,
          ),
          if (_paths.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(l10n.backupTaskNoPaths),
            ),
          for (final path in _paths)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.folder_outlined),
              title: Text(path),
              trailing: IconButton(
                tooltip: l10n.removeFolder,
                onPressed: _connected
                    ? () => _update(context, {
                        'paths': [..._paths]..remove(path),
                      })
                    : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _connected ? _addFolder : null,
              icon: const Icon(Icons.create_new_folder_outlined),
              label: Text(l10n.addFolder),
            ),
          ),
          const SizedBox(height: 8),
          _Row(
            label: l10n.frequency,
            child: DropdownButton<int?>(
              value: _interval,
              onChanged: _connected
                  ? (v) => _update(context, {'intervalMinutes': v})
                  : null,
              items: [
                for (final MapEntry(:key, :value) in frequencies.entries)
                  DropdownMenuItem(value: key, child: Text(value)),
              ],
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.onlyHours),
            value: hours != null,
            onChanged: _connected
                ? (on) => _update(context, {
                    'hours': on ? {'from': 22, 'to': 7} : null,
                  })
                : null,
          ),
          if (hours != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 24,
                runSpacing: 8,
                children: [
                  hourMenu(l10n.hoursFrom, 'from', hours['from']! as int),
                  hourMenu(l10n.hoursTo, 'to', hours['to']! as int),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _connected && _paths.isNotEmpty && !_estimating
                    ? _estimateTask
                    : null,
                icon: const Icon(Icons.data_usage),
                label: Text(l10n.estimate),
              ),
              const SizedBox(width: 12),
              if (_estimating)
                const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (_error case final error?)
            Text(l10n.failed(error))
          else if (_estimate case final estimate?) ...[
            const SizedBox(height: 4),
            Text(
              l10n.estimateResult(
                l10n.filesCount(estimate['files']! as int),
                formatSize(l10n, estimate['bytes']! as int),
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (estimate['excluded'] case final int n when n > 0)
              Text(l10n.estimateExcluded(n)),
            if (estimate['skipped'] case final int n when n > 0)
              Text(l10n.estimateSkipped(n)),
            if (estimate['truncated'] == true) Text(l10n.estimateTruncated),
            Text(l10n.estimateNetwork, style: muted),
          ] else
            Text(l10n.estimateHint, style: muted),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _connected && !_busy && _paths.isNotEmpty
                    ? () => runAction(
                        context,
                        () => widget.agent.call('backup', {
                          'taskId': widget.task['id'],
                        }),
                      )
                    : null,
                icon: const Icon(Icons.backup_outlined),
                label: Text(l10n.backupTaskRun),
              ),
              OutlinedButton.icon(
                onPressed: _connected ? _rename : null,
                icon: const Icon(Icons.edit_outlined),
                label: Text(l10n.backupTaskRename),
              ),
              TextButton.icon(
                onPressed: _connected ? _delete : null,
                icon: const Icon(Icons.delete_outline),
                label: Text(l10n.backupTaskRemove),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const new({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 180, child: Text(label)),
      child,
    ],
  );
}
