import 'package:material_ui/material_ui.dart';

/// Разделы приложения. Порядок повторяет веб-панель оператора.
enum ControlPage {
  dashboard('Обзор', Icons.dashboard_outlined),
  accounts('Пользователи', Icons.people_outline),
  nodes('Хранители', Icons.dns_outlined),
  network('Сеть и данные', Icons.hub_outlined),
  settings('Настройки', Icons.tune_outlined),
  journal('Журнал', Icons.history),
  system('Система', Icons.settings_outlined);

  // ignore: unnecessary_type_name_in_constructor — языковая версия 3.13.
  ControlPage(this.label, this.icon);

  final String label;
  final IconData icon;
}
