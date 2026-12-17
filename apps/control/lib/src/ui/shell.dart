import 'dart:async';

import 'package:backpeer_control/src/state/control_controller.dart';
import 'package:backpeer_control/src/theme/brand.dart';
import 'package:backpeer_control/src/ui/accounts_page.dart';
import 'package:backpeer_control/src/ui/dashboard_page.dart';
import 'package:backpeer_control/src/ui/journal_page.dart';
import 'package:backpeer_control/src/ui/navigation.dart';
import 'package:backpeer_control/src/ui/network_page.dart';
import 'package:backpeer_control/src/ui/nodes_page.dart';
import 'package:backpeer_control/src/ui/settings_page.dart';
import 'package:backpeer_control/src/ui/system_page.dart';
import 'package:backpeer_control/src/ui/widgets.dart';
import 'package:core/core.dart' show appVersion;
import 'package:material_ui/material_ui.dart';

/// Каркас приложения: боковое меню, верхняя строка и раздел.
final class ControlShell extends StatefulWidget {
  const new({required this.controller, super.key});

  final ControlController controller;

  @override
  State<ControlShell> createState() => _ControlShellState();
}

final class _ControlShellState extends State<ControlShell> {
  ControlPage _page = ControlPage.dashboard;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    final api = widget.controller.api;
    if (api == null) {
      return const Scaffold(body: Center(child: Text('Нет подключения')));
    }
    return Scaffold(
      body: Row(
        children: [
          _Sidebar(
            page: _page,
            controller: widget.controller,
            onSelect: (page) => setState(() => _page = page),
          ),
          Expanded(
            child: Column(
              children: [
                _TopBar(page: _page, controller: widget.controller),
                Expanded(
                  child: ColoredBox(
                    color: p.background,
                    child: switch (_page) {
                      ControlPage.dashboard => DashboardPage(
                        api: api,
                        controller: widget.controller,
                        onNavigate: (page) => setState(() => _page = page),
                      ),
                      ControlPage.accounts => AccountsPage(api: api),
                      ControlPage.nodes => NodesPage(api: api),
                      ControlPage.network => NetworkPage(api: api),
                      ControlPage.settings => SettingsPage(api: api),
                      ControlPage.journal => JournalPage(api: api),
                      ControlPage.system => SystemPage(
                        controller: widget.controller,
                      ),
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final class _Sidebar extends StatelessWidget {
  const new({
    required this.page,
    required this.controller,
    required this.onSelect,
  });

  final ControlPage page;
  final ControlController controller;
  final ValueChanged<ControlPage> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    return Container(
      width: 248,
      decoration: BoxDecoration(
        color: p.backgroundAlt,
        border: Border(right: BorderSide(color: p.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: p.accentSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.admin_panel_settings_outlined,
                    color: p.accentStrong,
                    size: 21,
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Backpeer',
                      style: TextStyle(
                        color: p.text,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    Text(
                      'управление',
                      style: TextStyle(color: p.textMuted, fontSize: 11.5),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  Icon(Icons.terminal, size: 14, color: p.accentStrong),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${controller.settings.username}@'
                      '${controller.settings.host}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textMuted,
                        fontSize: 11.5,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (controller.settings.dockerContainer.isNotEmpty) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  Icon(
                    Icons.inventory_2_outlined,
                    size: 12,
                    color: p.textMuted,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      'docker: ${controller.settings.dockerContainer}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textMuted,
                        fontSize: 10.5,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                for (final item in ControlPage.values)
                  _NavItem(
                    page: item,
                    active: item == page,
                    onTap: () => onSelect(item),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      controller.connected
                          ? Icons.circle
                          : Icons.circle_outlined,
                      size: 9,
                      color: controller.connected ? p.good : p.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        controller.connected
                            ? 'SSH подключён'
                            : 'нет соединения',
                        style: TextStyle(color: p.textMuted, fontSize: 11.5),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Отключиться',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => unawaited(controller.disconnect()),
                      icon: const Icon(Icons.logout, size: 17),
                    ),
                  ],
                ),
                Text(
                  'backpeer-control $appVersion',
                  style: TextStyle(color: p.textMuted, fontSize: 10.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final class _NavItem extends StatelessWidget {
  const new({required this.page, required this.active, required this.onTap});

  final ControlPage page;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: active ? p.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              children: [
                Icon(
                  page.icon,
                  size: 18,
                  color: active ? p.accentStrong : p.textMuted,
                ),
                const SizedBox(width: 10),
                Text(
                  page.label,
                  style: TextStyle(
                    color: active ? p.accentStrong : p.text,
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _TopBar extends StatelessWidget {
  const new({required this.page, required this.controller});

  final ControlPage page;
  final ControlController controller;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                if (MediaQuery.sizeOf(context).width >= 1000) ...[
                  Text(
                    'Панель',
                    style: TextStyle(color: p.textMuted, fontSize: 12.5),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(
                      Icons.chevron_right,
                      size: 15,
                      color: p.textMuted,
                    ),
                  ),
                ],
                Flexible(
                  child: Text(
                    page.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (controller.connecting)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          if (controller.connecting) const SizedBox(width: 8),
          StatusBadge(
            controller.connected ? 'соединение есть' : 'нет связи',
            tone: controller.connected ? BadgeTone.good : BadgeTone.danger,
          ),
          const SizedBox(width: 16),
          Icon(Icons.person_outline, size: 15, color: p.textMuted),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              controller.settings.username,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.text, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}
