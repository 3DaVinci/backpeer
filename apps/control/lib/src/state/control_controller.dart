import 'dart:io';

import 'package:control/control.dart';
import 'package:flutter/foundation.dart';

/// Состояние приложения: настройки, SSH-соединение, API и локальный журнал.
///
/// Пароль и passphrase здесь не хранятся: они передаются в
/// [SshRemoteCommandRunner] на время соединения и исчезают при отключении.
final class ControlController extends ChangeNotifier {
  new({
    required this.settings,
    this.settingsStore,
    this.historyStore,
    List<CommandHistoryEntry> history = const [],
    this.storageError,
    AdminApi? api,
  }) : _history = [...history],
       _api = api,
       _connection = api == null
           ? SshConnectionState.disconnected
           : SshConnectionState.connected;

  /// Загружает настройки и журнал; при ошибке файла приложение всё равно
  /// открывается — оператор увидит сообщение и сможет подключиться.
  // ignore: unnecessary_type_name_in_constructor — языковая версия 3.13.
  factory ControlController.bootstrap({Map<String, String>? environment}) {
    try {
      final file = ControlSettingsStore.defaultFile(environment: environment);
      final settingsStore = ControlSettingsStore(file);
      final historyStore = CommandHistoryStore(
        File('${file.parent.path}/history.json'),
      );
      ControlSettings settings;
      String? storageError;
      try {
        settings = settingsStore.load();
      } on ControlStoreException catch (e) {
        settings = const ControlSettings();
        storageError = e.message;
      }
      List<CommandHistoryEntry> history;
      try {
        history = historyStore.load();
      } on ControlStoreException catch (e) {
        history = const [];
        storageError ??= e.message;
      }
      return ControlController(
        settings: settings,
        settingsStore: settingsStore,
        historyStore: historyStore,
        history: history,
        storageError: storageError,
      );
    } on Object catch (e) {
      return ControlController(
        settings: const ControlSettings(),
        storageError: 'Настройки не загружены: $e',
      );
    }
  }

  final ControlSettingsStore? settingsStore;
  final CommandHistoryStore? historyStore;

  ControlSettings settings;
  List<CommandHistoryEntry> _history;
  String? storageError;

  SshRemoteCommandRunner? _runner;
  AdminApi? _api;
  SshConnectionState _connection;
  String? _connectionError;
  String? _lastFingerprint;
  DateTime? connectedAt;
  List<DockerContainer> _containers = const [];
  bool _containersLoading = false;
  String? _containerError;
  String? _pendingContainer;

  List<CommandHistoryEntry> get history => List.unmodifiable(_history);
  SshConnectionState get connection => _connection;
  String? get connectionError => _connectionError;
  String? get lastFingerprint => _lastFingerprint;
  AdminApi? get api => _api;
  bool get connected =>
      _connection == SshConnectionState.connected && _api != null;
  bool get connecting => _connection == SshConnectionState.connecting;
  bool get choosingContainer =>
      _connection == SshConnectionState.choosingContainer;

  /// Контейнеры, среди которых можно выбрать координатора.
  List<DockerContainer> get containers => List.unmodifiable(_containers);

  /// Список контейнеров запрашивается.
  bool get containersLoading => _containersLoading;

  /// Почему список контейнеров не получен; прямое подключение остаётся.
  String? get containerError => _containerError;

  /// Выбранный в списке контейнер; `null` — прямое подключение.
  String? get pendingContainer => _pendingContainer;

  /// Выбирает контейнер в списке (ещё до продолжения).
  void selectPendingContainer(String? name) {
    if (name == null || name.trim().isEmpty) {
      _pendingContainer = null;
    } else {
      final valid = AdminInput.dockerContainer(name);
      if (!_containers.any((container) => container.name == valid)) return;
      _pendingContainer = valid;
    }
    notifyListeners();
  }

  /// Открывает SSH и создаёт [AdminApi]. Незнакомый отпечаток сервера
  /// передаётся в [onUnknownHostKey]; при согласии он сохраняется.
  Future<void> connect({
    required ControlSettings target,
    required SshCredentials credentials,
    required HostKeyVerifier onUnknownHostKey,
  }) async {
    if (connecting) return;
    _connection = SshConnectionState.connecting;
    _connectionError = null;
    settings = target;
    notifyListeners();
    await _persistSettings(target);

    final runner = SshRemoteCommandRunner(
      settings: target,
      credentials: credentials,
      verifyHostKey: (info) async {
        final accepted = await onUnknownHostKey(info);
        if (accepted) {
          settings = settings.copyWith(hostKeyFingerprint: info.fingerprint);
          await _persistSettings(settings);
        }
        return accepted;
      },
    );
    try {
      await runner.connect();
      _runner = runner;
      _api = AdminApi(runner, onResult: _recordResult);
      _lastFingerprint = runner.lastFingerprint;
      connectedAt = DateTime.now();
      if (_lastFingerprint != null &&
          settings.hostKeyFingerprint.isEmpty &&
          _lastFingerprint! != '') {
        // Отпечаток мог быть показан, но не сохранён (старые настройки).
        settings = settings.copyWith(hostKeyFingerprint: _lastFingerprint);
      }
      _connection = SshConnectionState.choosingContainer;
      _containers = const [];
      _pendingContainer = null;
      _containerError = null;
      notifyListeners();
      await _loadContainers(initial: true);
    } on AdminCommandException catch (e) {
      await runner.close();
      _connection = SshConnectionState.error;
      _connectionError = e.message;
      notifyListeners();
    } on Object catch (e) {
      await runner.close();
      _connection = SshConnectionState.error;
      _connectionError = 'Не удалось подключиться: $e';
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    final runner = _runner;
    _runner = null;
    _api = null;
    _connection = SshConnectionState.disconnected;
    _connectionError = null;
    connectedAt = null;
    _containers = const [];
    _containersLoading = false;
    _containerError = null;
    _pendingContainer = null;
    await runner?.close();
    notifyListeners();
  }

  /// Перечитывает список контейнеров, не меняя выбранный.
  Future<void> reloadContainers() => _loadContainers();

  /// Завершает выбор: подключается к выбранному контейнеру или напрямую.
  Future<void> chooseContainer() async {
    final runner = _runner;
    if (runner == null) return;
    final name = _pendingContainer;
    runner.selectContainer(name);
    settings = settings.copyWith(dockerContainer: name ?? '');
    await _persistSettings(settings);
    _connection = SshConnectionState.connected;
    notifyListeners();
  }

  Future<void> _loadContainers({bool initial = false}) async {
    final runner = _runner;
    if (runner == null) return;
    _containersLoading = true;
    _containerError = null;
    notifyListeners();
    try {
      final list = await runner.listContainers();
      _containers = list;
      final names = {for (final container in list) container.name};
      if (initial) {
        final saved = settings.dockerContainer.trim();
        if (saved.isNotEmpty && names.contains(saved)) {
          _pendingContainer = saved;
        }
      }
      if (_pendingContainer != null && !names.contains(_pendingContainer)) {
        _pendingContainer = null;
      }
    } on AdminCommandException catch (e) {
      _containers = const [];
      _containerError = e.message;
      _pendingContainer = null;
    } on Object catch (e) {
      _containers = const [];
      _containerError = 'Список контейнеров не получен: $e';
      _pendingContainer = null;
    } finally {
      _containersLoading = false;
      notifyListeners();
    }
  }

  /// Перечитывает настройки с диска (после ручной правки файла).
  void reloadSettings() {
    final store = settingsStore;
    if (store == null) return;
    try {
      settings = store.load();
      storageError = null;
    } on ControlStoreException catch (e) {
      storageError = e.message;
    }
    notifyListeners();
  }

  Future<void> saveSettings(ControlSettings value) async {
    settings = value;
    notifyListeners();
    await _persistSettings(value);
  }

  Future<void> _persistSettings(ControlSettings value) async {
    final store = settingsStore;
    if (store == null) return;
    try {
      store.save(value);
      storageError = null;
    } on ControlStoreException catch (e) {
      storageError = e.message;
      notifyListeners();
    }
  }

  void _recordResult(AdminCommandResult result) {
    final firstError = result.stderr
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    final entry = CommandHistoryEntry(
      at: DateTime.now(),
      action: result.invocation.action,
      title: result.invocation.title,
      arguments: result.arguments,
      exitCode: result.exitCode,
      duration: result.duration,
      error: result.ok
          ? null
          : (firstError.isEmpty ? 'код ${result.exitCode}' : firstError),
      truncated: result.truncated,
    );
    _history = [entry, ..._history].take(100).toList();
    try {
      historyStore?.append(entry);
    } on ControlStoreException catch (e) {
      storageError = e.message;
    }
    notifyListeners();
  }

  Future<void> clearHistory() async {
    _history = [];
    final store = historyStore;
    if (store != null) {
      try {
        if (store.file.existsSync()) store.file.deleteSync();
      } on FileSystemException catch (e) {
        storageError = 'Журнал не удалён: ${e.message}';
      }
    }
    notifyListeners();
  }
}

/// Состояние SSH-соединения.
enum SshConnectionState {
  disconnected,
  connecting,
  choosingContainer,
  connected,
  error,
}
