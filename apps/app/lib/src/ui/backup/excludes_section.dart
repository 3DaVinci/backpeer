import 'package:app/l10n/app_localizations.dart';
import 'package:app/src/services/process_link.dart';
import 'package:app/src/ui/screens/backup_screen.dart';
import 'package:app/src/ui/widgets/section.dart';
import 'package:material_ui/material_ui.dart';

/// Готовые наборы исключений агента (`ExcludePreset` в `core`).
const excludePresets = ['temporary', 'caches', 'trash', 'development'];

String presetName(AppLocalizations l10n, String preset) => switch (preset) {
  'temporary' => l10n.presetTemporary,
  'caches' => l10n.presetCaches,
  'trash' => l10n.presetTrash,
  _ => l10n.presetDevelopment,
};

/// Исключения (задача 5.3.1): общие для всех задач бэкапа (5.3.6).
class ExcludesSection extends StatefulWidget {
  const new({required this.agent, required this.settings, super.key});

  final BackgroundProcess agent;
  final Map<String, Object?> settings;

  @override
  State<ExcludesSection> createState() => _ExcludesSectionState();
}

class _ExcludesSectionState extends State<ExcludesSection> {
  List<String> _strings(String key) => [
    for (final v in (widget.settings[key] as List<Object?>?) ?? const []) '$v',
  ];

  Future<void> _addRule() async {
    final rule = await showDialog<String>(
      context: context,
      builder: (context) => const _RuleDialog(),
    );
    final trimmed = rule?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;
    await changeSettings(context, {
      'excludes': [..._strings('excludes'), trimmed],
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final connected = widget.agent.state == LinkState.connected;
    final presets = _strings('excludePresets');
    final rules = _strings('excludes');
    final muted = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Section(
      title: l10n.backupExcludes,
      children: [
        Text(l10n.backupExcludesHint, style: muted),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in excludePresets)
              FilterChip(
                label: Text(presetName(l10n, preset)),
                selected: presets.contains(preset),
                onSelected: connected
                    ? (on) => changeSettings(context, {
                        'excludePresets': [
                          for (final p in excludePresets)
                            if (p == preset ? on : presets.contains(p)) p,
                        ],
                      })
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: Text(l10n.customRules, style: muted)),
            TextButton.icon(
              onPressed: connected ? _addRule : null,
              icon: const Icon(Icons.add),
              label: Text(l10n.addRule),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final rule in rules)
              InputChip(
                label: Text(rule),
                deleteButtonTooltipMessage: l10n.removeRule,
                onDeleted: connected
                    ? () => changeSettings(context, {
                        'excludes': [...rules]..remove(rule),
                      })
                    : null,
              ),
          ],
        ),
      ],
    );
  }
}

/// Новое правило исключения.
class _RuleDialog extends StatefulWidget {
  const new();

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.addRule),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(hintText: l10n.ruleHint),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(l10n.addRule),
        ),
      ],
    );
  }
}
