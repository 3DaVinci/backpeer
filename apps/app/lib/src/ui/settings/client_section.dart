import 'package:app/l10n/app_localizations.dart';
import 'package:app/src/app_scope.dart';
import 'package:app/src/services/process_link.dart';
import 'package:app/src/ui/format.dart';
import 'package:app/src/ui/screens/overview_screen.dart';
import 'package:app/src/ui/widgets/section.dart';
import 'package:material_ui/material_ui.dart';

/// Пределы скорости на выбор для сети клиента, байт в секунду;
/// 0 — без предела.
const List<int> networkSpeedChoices = [
  0,
  128 << 10,
  512 << 10,
  1 << 20,
  5 << 20,
  20 << 20,
];

/// Раздел «Клиент» в «Настройках»: общие настройки этого компьютера из
/// `config.json` — способ хранения фрагментов (`fragments`), проверка
/// подсетей узлов (`distinctSubnets`) и пределы скорости сети
/// (`uploadBytesPerSecond`, `downloadBytesPerSecond`). Общие с CLI
/// (`cli config --fragments`, `--subnet-check`, `--upload-limit`,
/// `--download-limit`), меняются методом агента `settings` и действуют на
/// следующее задание.
class ClientSection extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final agent = AppScope.of(context).agent;
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: agent,
      builder: (context, _) {
        final settings =
            (agent.status?['settings'] as Map<String, Object?>?) ??
            const <String, Object?>{};
        final connected = agent.state == LinkState.connected;
        final coordinator = settings['coordinator'] as String?;
        final fragments = settings['fragments'] == 'network'
            ? 'network'
            : 'folders';
        final subnetCheck = settings['distinctSubnets'] as bool? ?? true;
        final network = coordinator != null && fragments == 'network';
        final scheme = Theme.of(context).colorScheme;
        final muted = TextStyle(color: scheme.onSurfaceVariant);
        int speedValue(String key) => settings[key] as int? ?? 0;
        Widget speed(String label, String key) {
          final current = speedValue(key);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(width: 220, child: Text(label)),
                DropdownButton<int>(
                  key: ValueKey('network-$key'),
                  value: networkSpeedChoices.contains(current) ? current : 0,
                  onChanged: connected
                      ? (v) => _change(context, {key: v})
                      : null,
                  items: [
                    for (final v in networkSpeedChoices)
                      DropdownMenuItem(
                        value: v,
                        child: Text(
                          v == 0
                              ? l10n.speedUnlimited
                              : l10n.speedValue(formatSize(l10n, v)),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        }

        return Section(
          title: l10n.clientSection,
          children: [
            Text(l10n.clientExplain, style: muted),
            const SizedBox(height: 16),
            if (coordinator != null) ...[
              Text(
                l10n.fragmentsTitle,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              SegmentedButton<String>(
                key: const ValueKey('fragments-mode'),
                segments: [
                  ButtonSegment(
                    value: 'network',
                    label: Text(l10n.fragmentsNetwork),
                  ),
                  ButtonSegment(
                    value: 'folders',
                    label: Text(l10n.fragmentsFolders),
                  ),
                ],
                selected: {fragments},
                onSelectionChanged: connected
                    ? (v) => _changeFragments(context, v.single)
                    : null,
              ),
              const SizedBox(height: 4),
              Text(l10n.fragmentsHint, style: muted),
              const SizedBox(height: 12),
              SwitchListTile(
                key: const ValueKey('subnet-check'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.subnetCheckTitle),
                subtitle: Text(l10n.subnetCheckHint),
                value: subnetCheck,
                onChanged: connected && network
                    ? (v) => _setSubnetCheck(context, v)
                    : null,
              ),
              if (!network)
                Text(l10n.subnetCheckOnlyNetwork, style: muted)
              else if (!subnetCheck)
                Text(
                  l10n.subnetCheckOffNotice,
                  style: TextStyle(color: scheme.error),
                ),
            ] else
              Text(l10n.fragmentsNoServer, style: muted),
            const SizedBox(height: 16),
            Text(
              l10n.networkSection,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            speed(l10n.networkUpload, 'uploadBytesPerSecond'),
            speed(l10n.networkDownload, 'downloadBytesPerSecond'),
            const SizedBox(height: 8),
            Text(l10n.networkLimitsHint, style: muted),
          ],
        );
      },
    );
  }
}

Future<void> _change(BuildContext context, Map<String, Object?> patch) =>
    runAction(
      context,
      () => AppScope.of(context).agent.call('settings', patch),
    );

Future<void> _changeFragments(BuildContext context, String mode) async {
  final l10n = AppLocalizations.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.fragmentsChangeTitle),
      content: SizedBox(
        width: 420,
        child: Text(
          mode == 'folders'
              ? l10n.fragmentsChangeFolders
              : l10n.fragmentsChangeNetwork,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('fragments-change-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.fragmentsChangeAction),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  await _change(context, {'fragments': mode});
}

Future<void> _setSubnetCheck(BuildContext context, bool value) async {
  final l10n = AppLocalizations.of(context);
  if (!value) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.subnetCheckOffTitle),
        content: SizedBox(width: 420, child: Text(l10n.subnetCheckOffBody)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('subnet-check-off-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.subnetCheckOffAction),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
  }
  await _change(context, {'distinctSubnets': value});
}
