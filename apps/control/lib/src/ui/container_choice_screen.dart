import 'package:backpeer_control/src/format.dart';
import 'package:backpeer_control/src/theme/brand.dart';
import 'package:backpeer_control/src/ui/widgets.dart';
import 'package:control/control.dart';
import 'package:material_ui/material_ui.dart';

/// Выбор после SSH-входа: координатор в контейнере или на самом сервере.
///
/// Экран не знает, как выполняется команда: он только показывает список,
/// полученный из `docker ps`, и возвращает выбор контроллеру.
final class ContainerChoiceScreen extends StatelessWidget {
  const new({
    required this.host,
    required this.username,
    required this.containers,
    required this.loading,
    required this.error,
    required this.pending,
    required this.onSelect,
    required this.onContinue,
    required this.onReload,
    required this.onDisconnect,
    super.key,
  });

  final String host;
  final String username;
  final List<DockerContainer> containers;
  final bool loading;
  final String? error;

  /// Имя выбранного контейнера; `null` — прямое подключение.
  final String? pending;
  final ValueChanged<String?> onSelect;
  final VoidCallback onContinue;
  final VoidCallback onReload;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    final selected = pending ?? '';
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: p.accentSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.dns_outlined, color: p.accentStrong),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Подключение установлено',
                            style: TextStyle(
                              color: p.text,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '$username@$host',
                            style: TextStyle(
                              color: p.textMuted,
                              fontSize: 12,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Где работает координатор?',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Если координатор запущен в Docker, выберите его '
                          'контейнер. Команды будут выполняться через '
                          'docker exec. Иначе оставьте прямое подключение.',
                          style: TextStyle(color: p.textMuted, fontSize: 12.5),
                        ),
                        const SizedBox(height: 16),
                        _Option(
                          selected: selected.isEmpty,
                          title: 'Прямое подключение',
                          subtitle:
                              'coordinator admin на самом сервере, '
                              'без docker exec',
                          icon: Icons.terminal,
                          onTap: () => onSelect(null),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Контейнеры Docker',
                                style: TextStyle(
                                  color: p.textMuted,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (loading)
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (loading)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            child: Center(
                              child: Text(
                                'Запрашиваю список контейнеров…',
                                style: TextStyle(color: p.textMuted),
                              ),
                            ),
                          )
                        else if (error != null) ...[
                          ErrorBox(
                            message: 'Список контейнеров не получен',
                            details: error,
                            onRetry: onReload,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Можно остаться на прямом подключении — оно '
                            'работает без Docker.',
                            style: TextStyle(
                              color: p.textMuted,
                              fontSize: 11.5,
                            ),
                          ),
                        ] else if (containers.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              'Работающих контейнеров не найдено. Оставьте '
                              'прямое подключение.',
                              style: TextStyle(color: p.textMuted),
                            ),
                          )
                        else
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 330),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: containers.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 6),
                              itemBuilder: (context, index) {
                                final container = containers[index];
                                return _Option(
                                  selected: selected == container.name,
                                  title: container.name,
                                  subtitle:
                                      '${container.image} · '
                                      '${container.status} · '
                                      '${shortId(container.id)}',
                                  icon: Icons.inventory_2_outlined,
                                  onTap: () => onSelect(container.name),
                                );
                              },
                            ),
                          ),
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: p.surface2,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: p.border),
                          ),
                          child: MonoText(
                            selected.isEmpty
                                ? 'coordinator admin …'
                                : 'docker exec $selected coordinator admin …',
                            fontSize: 11.5,
                            color: p.textMuted,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: loading ? null : onContinue,
                              icon: const Icon(Icons.arrow_forward, size: 17),
                              label: const Text('Продолжить'),
                            ),
                            OutlinedButton.icon(
                              onPressed: loading ? null : onReload,
                              icon: const Icon(Icons.refresh, size: 17),
                              label: const Text('Обновить список'),
                            ),
                            TextButton(
                              onPressed: onDisconnect,
                              child: const Text('Отключиться'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Список получен командой docker ps на сервере. Если Docker '
                  'недоступен пользователю SSH, остаётся прямое подключение.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textMuted, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _Option extends StatelessWidget {
  const new({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    return Material(
      color: selected ? p.accentSoft : p.surface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? p.accent : p.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? p.accentStrong : p.textMuted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: p.text,
                        fontWeight: FontWeight.w600,
                        fontFamily: title.contains('/') || title.contains(':')
                            ? 'monospace'
                            : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(color: p.textMuted, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 20,
                color: selected ? p.accentStrong : p.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
