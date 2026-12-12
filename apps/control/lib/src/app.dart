import 'dart:async';

import 'package:backpeer_control/src/state/control_controller.dart';
import 'package:backpeer_control/src/theme/app_theme.dart';
import 'package:backpeer_control/src/ui/connect_screen.dart';
import 'package:backpeer_control/src/ui/container_choice_screen.dart';
import 'package:backpeer_control/src/ui/shell.dart';
import 'package:material_ui/material_ui.dart';

/// Приложение оператора: подключение по SSH и разделы управления.
final class ControlApp extends StatelessWidget {
  const new({required this.controller, super.key});

  final ControlController controller;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Backpeer — управление координатором',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    home: ControlRoot(controller: controller),
  );
}

/// Переключает экран подключения и рабочие разделы.
final class ControlRoot extends StatelessWidget {
  const new({required this.controller, super.key});

  final ControlController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      if (controller.connected) {
        return ControlShell(controller: controller);
      }
      if (controller.choosingContainer) {
        return ContainerChoiceScreen(
          host: controller.settings.host,
          username: controller.settings.username,
          containers: controller.containers,
          loading: controller.containersLoading,
          error: controller.containerError,
          pending: controller.pendingContainer,
          onSelect: controller.selectPendingContainer,
          onContinue: () => unawaited(controller.chooseContainer()),
          onReload: () => unawaited(controller.reloadContainers()),
          onDisconnect: () => unawaited(controller.disconnect()),
        );
      }
      return ConnectScreen(controller: controller);
    },
  );
}
