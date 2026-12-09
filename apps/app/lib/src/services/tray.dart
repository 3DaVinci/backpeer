import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Пункт меню значка: `id` — что сделать (`backup`, `pause`, `resume`,
/// `open`, `quit`); `-` — разделитель. Строки состояния — обычные пункты с
/// `enabled: false`.
@immutable
final class TrayItem {
  const new(this.id, this.label, {this.enabled = true});

  const new separator() : id = '-', label = '', enabled = true;

  final String id;
  final String label;
  final bool enabled;

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'enabled': enabled,
  };

  @override
  bool operator ==(Object other) =>
      other is TrayItem &&
      other.id == id &&
      other.label == label &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(id, label, enabled);
}

/// Что показать в значке: картинка состояния, подсказка (StatusNotifierItem
/// Title) и меню. Меню целиком заменяется новым — так проще, чем менять
/// пункты на месте.
@immutable
final class TrayState {
  const new({
    required this.icon,
    required this.title,
    required this.label,
    required this.items,
  });

  /// Имя значка из `data/icons` (`backpeer-tray`, `backpeer-tray-active`,
  /// `backpeer-tray-attention`, `backpeer-tray-paused`).
  final String icon;

  /// Подсказка (StatusNotifierItem Title): состояние служб и скорость.
  final String title;

  /// Короткая подпись рядом со значком (XAyatanaLabel): в Ubuntu GNOME она
  /// видна в панели — скорость обмена, «!» при сбое, «II» на паузе.
  final String label;
  final List<TrayItem> items;

  Map<String, Object?> toJson() => {
    'icon': icon,
    'title': title,
    'label': label,
    'items': [for (final i in items) i.toJson()],
  };

  @override
  bool operator ==(Object other) {
    if (other is! TrayState ||
        other.icon != icon ||
        other.title != title ||
        other.label != label ||
        other.items.length != items.length) {
      return false;
    }
    for (var i = 0; i < items.length; i++) {
      if (other.items[i] != items[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(icon, title, label, Object.hashAll(items));
}

/// Значки состояния (файлы `apps/app/linux/icons/backpeer-tray*.png`).
abstract final class TrayIcons {
  /// Ничего не происходит, службы на связи.
  static const idle = 'backpeer-tray';

  /// Идёт бэкап, восстановление или обмен с узлами.
  static const active = 'backpeer-tray-active';

  /// Нет связи с агентом или сбой службы.
  static const attention = 'backpeer-tray-attention';

  /// Бэкап или хранитель на паузе.
  static const paused = 'backpeer-tray-paused';
}

/// Значок в трее (задача 5.6.2): нативная часть показывает значок и меню,
/// приложение задаёт строки состояния, подсказку, картинку и пункты.
/// «Открыть окно» и «Выйти» нативная часть выполняет сама, остальное
/// приходит в [actions].
abstract interface class TrayHost {
  /// Значок показан и его есть кому отобразить; `false` — трея нет
  /// (GNOME без расширения AppIndicator, другая ОС): тогда закрытие окна
  /// закрывает приложение, как обычно.
  Future<bool> available();

  Future<void> update(TrayState state);

  Stream<String> get actions;
}

/// [TrayHost] через канал `fs/tray` к нативной части: `linux/runner/
/// tray.cc`, `macos/Runner/MainFlutterWindow.swift` и `windows/runner/
/// tray.cc`. На платформе без нативной части значка нет.
final class ChannelTrayHost implements TrayHost {
  new([this._channel = const MethodChannel('fs/tray')]) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'action' && call.arguments is String) {
        _actions.add(call.arguments as String);
      }
    });
  }

  final MethodChannel _channel;
  final _actions = StreamController<String>.broadcast();

  @override
  Stream<String> get actions => _actions.stream;

  @override
  Future<bool> available() async {
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> update(TrayState state) async {
    try {
      await _channel.invokeMethod<void>('update', state.toJson());
    } on MissingPluginException {
      // Значка нет.
    }
  }
}
