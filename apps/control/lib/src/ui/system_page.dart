import 'dart:async';

import 'package:backpeer_control/src/format.dart';
import 'package:backpeer_control/src/state/control_controller.dart';
import 'package:backpeer_control/src/theme/brand.dart';
import 'package:backpeer_control/src/ui/widgets.dart';
import 'package:control/control.dart';
import 'package:core/core.dart' show appVersion;
import 'package:material_ui/material_ui.dart';

/// «Система»: подключение, настройки, локальный журнал и справка команд.
final class SystemPage extends StatefulWidget {
  const new({required this.controller, super.key});

  final ControlController controller;

  @override
  State<SystemPage> createState() => _SystemPageState();
}

final class _SystemPageState extends State<SystemPage> {
  bool _checking = false;

  Future<void> _check() async {
    setState(() => _checking = true);
    try {
      await widget.controller.api!.stats();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Связь с координатором есть')),
      );
    } on Object catch (e) {
      if (!mounted) return;
      await showFailure(context, e, title: 'Проверка связи');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    final controller = widget.controller;
    final settings = controller.settings;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        PageHeader(
          title: 'Система',
          subtitle: 'SSH-подключение, настройки и локальный журнал команд',
          actions: [
            OutlinedButton.icon(
              onPressed: _checking ? null : _check,
              icon: const Icon(Icons.network_check, size: 17),
              label: const Text('Проверить связь'),
            ),
            OutlinedButton.icon(
              onPressed: () => unawaited(controller.disconnect()),
              icon: const Icon(Icons.logout, size: 17),
              label: const Text('Отключиться'),
            ),
          ],
        ),
        if (controller.storageError != null) ...[
          ErrorBox(
            message: 'Файлы приложения',
            details: controller.storageError,
          ),
          const SizedBox(height: 16),
        ],
        Panel(
          title: 'Подключение',
          child: KeyValueGrid(
            items: [
              ('Сервер', '${settings.host}:${settings.port}'),
              ('Пользователь SSH', settings.username),
              (
                'Способ входа',
                settings.authMode == SshAuthMode.key ? 'ключ' : 'пароль',
              ),
              (
                'Ключ',
                settings.privateKeyPath.isEmpty ? '—' : settings.privateKeyPath,
              ),
              (
                'Отпечаток сервера',
                settings.hostKeyFingerprint.isEmpty
                    ? 'не сохранён'
                    : settings.hostKeyFingerprint,
              ),
              ('Программа', settings.executable),
              (
                'Настройки администратора',
                settings.configPath.isEmpty ? '—' : settings.configPath,
              ),
              ('Таймаут', '${settings.timeoutSeconds} с'),
              (
                'Координатор',
                settings.dockerContainer.isEmpty
                    ? 'напрямую на сервере'
                    : 'контейнер ${settings.dockerContainer}',
              ),
              ('Подключено', formatDate(controller.connectedAt)),
              (
                'Состояние',
                switch (controller.connection) {
                  SshConnectionState.connected => 'соединение есть',
                  SshConnectionState.connecting => 'подключение…',
                  SshConnectionState.choosingContainer => 'выбор контейнера',
                  SshConnectionState.error => 'ошибка',
                  SshConnectionState.disconnected => 'нет связи',
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'Локальный журнал команд',
          actions: [
            if (controller.history.isNotEmpty)
              TextButton(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Очистить журнал приложения?'),
                      content: const Text(
                        'Журнал координатора admin_audit не меняется — '
                        'здесь только локальная история этого приложения.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(false),
                          child: const Text('Отмена'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.of(context).pop(true),
                          child: const Text('Очистить'),
                        ),
                      ],
                    ),
                  );
                  if (ok == true) await controller.clearHistory();
                },
                child: const Text('Очистить'),
              ),
          ],
          child: controller.history.isEmpty
              ? Text('Команд ещё не было', style: TextStyle(color: p.textMuted))
              : TablePanel(
                  child: DataTable(
                    columns: const [
                      DataColumn(label: Text('Когда')),
                      DataColumn(label: Text('Команда')),
                      DataColumn(label: Text('Код')),
                      DataColumn(label: Text('Время')),
                      DataColumn(label: Text('Ошибка')),
                    ],
                    rows: [
                      for (final entry in controller.history.take(30))
                        DataRow(
                          cells: [
                            DataCell(Text(formatDate(entry.at))),
                            DataCell(Text(entry.title)),
                            DataCell(
                              Text(
                                entry.exitCode == null
                                    ? '—'
                                    : '${entry.exitCode}',
                              ),
                            ),
                            DataCell(Text(formatDuration(entry.duration))),
                            DataCell(
                              SizedBox(
                                width: 280,
                                child: Text(
                                  entry.error ?? '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: entry.ok ? p.textMuted : p.danger,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'Команды coordinator admin',
          child: Column(
            children: [
              for (final action in AdminAction.values)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 260,
                        child: Row(
                          children: [
                            Expanded(
                              child: MonoText(action.name, fontSize: 12),
                            ),
                            if (action.mutating)
                              const StatusBadge(
                                'изменяет',
                                tone: BadgeTone.warning,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '${action.title}. ${action.description}',
                          style: TextStyle(color: p.textMuted, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Panel(
          title: 'О приложении',
          child: KeyValueGrid(
            items: [
              ('Приложение', 'backpeer-control $appVersion'),
              ('Протокол', 'SSH, команды coordinator admin --json'),
              (
                'Секреты',
                'пароль и passphrase не сохраняются; ключ читается на месте',
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Все изменения выполняются на сервере координатора и попадают в '
          'admin_audit. Приложение не подключается к базе и не расширяет '
          'доступ оператора. Инструкция — docs/ops/control.md.',
          style: TextStyle(color: p.textMuted, fontSize: 11.5),
        ),
      ],
    );
  }
}
