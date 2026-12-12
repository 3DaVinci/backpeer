import 'dart:convert';
import 'dart:io';

import 'package:control/src/errors.dart';

/// Способ входа на сервер. Пароль и passphrase не сохраняются на диск:
/// приложение спрашивает их при подключении.
enum SshAuthMode { key, password }

/// Настройки подключения к серверу координатора.
///
/// В файл попадают адрес, пользователь, путь к ключу, отпечаток сервера,
/// путь к `coordinator` и `admin.yaml`. Пароля, passphrase и содержимого
/// ключа здесь нет и быть не должно.
final class ControlSettings {
  const new({
    this.host = '',
    this.port = 22,
    this.username = '',
    this.authMode = SshAuthMode.key,
    this.privateKeyPath = '',
    this.hostKeyFingerprint = '',
    this.executable = 'coordinator',
    this.configPath = '/etc/fs-coordinator/admin.yaml',
    this.timeoutSeconds = 30,
    this.dockerContainer = '',
  });

  factory fromJson(Map<String, Object?> json) {
    String str(String key, String fallback) {
      final value = json[key];
      if (value == null) return fallback;
      if (value is! String) {
        throw ControlStoreException('настройка «$key» должна быть строкой');
      }
      return value;
    }

    int number(String key, int fallback) {
      final value = json[key];
      if (value == null) return fallback;
      if (value is! int) {
        throw ControlStoreException('настройка «$key» должна быть числом');
      }
      return value;
    }

    final auth = switch (str('authMode', 'key')) {
      'key' => SshAuthMode.key,
      'password' => SshAuthMode.password,
      final other => throw ControlStoreException(
        'неизвестный способ входа: $other',
      ),
    };
    return ControlSettings(
      host: str('host', ''),
      port: number('port', 22),
      username: str('username', ''),
      authMode: auth,
      privateKeyPath: str('privateKeyPath', ''),
      hostKeyFingerprint: str('hostKeyFingerprint', ''),
      executable: str('executable', 'coordinator'),
      configPath: str('configPath', '/etc/fs-coordinator/admin.yaml'),
      timeoutSeconds: number('timeoutSeconds', 30),
      dockerContainer: str('dockerContainer', ''),
    );
  }

  final String host;
  final int port;
  final String username;
  final SshAuthMode authMode;

  /// Путь к закрытому ключу на компьютере оператора. Сам ключ приложение
  /// читает при подключении и не копирует.
  final String privateKeyPath;

  /// `SHA256:…` сервера. Пусто — при первом подключении приложение спросит
  /// и сохранит отпечаток (TOFU); несовпадение — отказ.
  final String hostKeyFingerprint;

  /// Программа координатора на сервере: `coordinator` или абсолютный путь.
  final String executable;

  /// Файл настроек администратора (`--config`). Пусто — не передавать:
  /// тогда действуют переменные `FS_COORDINATOR_*` сервера.
  final String configPath;

  /// Таймаут одной команды.
  final int timeoutSeconds;

  /// Последний выбранный контейнер Docker; пусто — прямое подключение.
  /// Это не секрет и не гарантия: контейнер может исчезнуть.
  final String dockerContainer;

  Duration get timeout => Duration(seconds: timeoutSeconds);

  bool get isConfigured => host.isNotEmpty && username.isNotEmpty;

  ControlSettings copyWith({
    String? host,
    int? port,
    String? username,
    SshAuthMode? authMode,
    String? privateKeyPath,
    String? hostKeyFingerprint,
    String? executable,
    String? configPath,
    int? timeoutSeconds,
    String? dockerContainer,
  }) => ControlSettings(
    host: host ?? this.host,
    port: port ?? this.port,
    username: username ?? this.username,
    authMode: authMode ?? this.authMode,
    privateKeyPath: privateKeyPath ?? this.privateKeyPath,
    hostKeyFingerprint: hostKeyFingerprint ?? this.hostKeyFingerprint,
    executable: executable ?? this.executable,
    configPath: configPath ?? this.configPath,
    timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    dockerContainer: dockerContainer ?? this.dockerContainer,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'host': host,
    'port': port,
    'username': username,
    'authMode': authMode.name,
    'privateKeyPath': privateKeyPath,
    'hostKeyFingerprint': hostKeyFingerprint,
    'executable': executable,
    'configPath': configPath,
    'timeoutSeconds': timeoutSeconds,
    'dockerContainer': dockerContainer,
  };

  /// Первая ошибка настроек или `null`.
  String? validate() {
    try {
      if (host.trim().isEmpty) return 'укажите адрес сервера';
      if (username.trim().isEmpty) return 'укажите пользователя SSH';
      if (port < 1 || port > 65535) return 'порт — от 1 до 65535';
      if (timeoutSeconds < 5 || timeoutSeconds > 600) {
        return 'таймаут — от 5 до 600 секунд';
      }
      if (executable.trim().isEmpty) return 'укажите программу coordinator';
      if (authMode == SshAuthMode.key && privateKeyPath.trim().isEmpty) {
        return 'укажите файл закрытого ключа';
      }
      return null;
    } on Object {
      return 'настройки не читаются';
    }
  }
}

/// Файл настроек в каталоге пользователя.
///
/// Linux — `$XDG_CONFIG_HOME/backpeer-control/settings.json`,
/// macOS — `~/Library/Application Support/backpeer-control`,
/// Windows — `%APPDATA%\backpeer-control`.
final class ControlSettingsStore {
  const new(this.file);

  final File file;

  static File defaultFile({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final String dir;
    if (Platform.isWindows) {
      final appData = env['APPDATA'];
      if (appData == null || appData.isEmpty) {
        throw const ControlStoreException(
          'не задан APPDATA: некуда сохранить настройки',
        );
      }
      dir = '$appData\\backpeer-control';
    } else if (Platform.isMacOS) {
      final home = env['HOME'];
      if (home == null || home.isEmpty) {
        throw const ControlStoreException('не задан HOME');
      }
      dir = '$home/Library/Application Support/backpeer-control';
    } else {
      final home = env['HOME'];
      final config = env['XDG_CONFIG_HOME'];
      if ((config == null || config.isEmpty) &&
          (home == null || home.isEmpty)) {
        throw const ControlStoreException('не заданы HOME и XDG_CONFIG_HOME');
      }
      dir =
          '${config?.isNotEmpty == true ? config : '$home/.config'}'
          '/backpeer-control';
    }
    return File('$dir/settings.json');
  }

  ControlSettings load() {
    if (!file.existsSync()) return const ControlSettings();
    final String text;
    try {
      text = file.readAsStringSync();
    } on FileSystemException catch (e) {
      throw ControlStoreException('файл настроек не читается: ${e.message}');
    }
    final Object? doc;
    try {
      doc = jsonDecode(text);
    } on FormatException catch (e) {
      throw ControlStoreException('файл настроек не JSON: ${e.message}');
    }
    if (doc is! Map<String, Object?>) {
      throw const ControlStoreException('файл настроек должен быть объектом');
    }
    return ControlSettings.fromJson(doc);
  }

  /// Атомарная запись: временный файл рядом, затем переименование.
  void save(ControlSettings settings) {
    final dir = file.parent;
    try {
      if (!dir.existsSync()) dir.createSync(recursive: true);
      File('${file.path}.tmp')
        ..writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(settings.toJson()),
          flush: true,
        )
        ..renameSync(file.path);
    } on FileSystemException catch (e) {
      throw ControlStoreException('настройки не сохраняются: ${e.message}');
    }
  }
}
