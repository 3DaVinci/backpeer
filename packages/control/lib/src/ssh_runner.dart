import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:control/src/command.dart';
import 'package:control/src/docker.dart';
import 'package:control/src/errors.dart';
import 'package:control/src/result.dart';
import 'package:control/src/settings.dart';
import 'package:dartssh2/dartssh2.dart';

/// Отпечаток, который показал сервер при первом подключении.
final class HostKeyInfo {
  const new({required this.type, required this.fingerprint});

  /// Например, `ssh-ed25519`.
  final String type;

  /// `SHA256:…` в кодировке OpenSSH.
  final String fingerprint;
}

/// Решение оператора по незнакомому отпечатку. `true` — доверять и
/// сохранить; `false` — прервать подключение.
typedef HostKeyVerifier = Future<bool> Function(HostKeyInfo info);

/// Секреты подключения. Живут только в памяти: на диск не пишутся.
final class SshCredentials {
  const new({this.password, this.privateKeyPem, this.passphrase})
    : assert(
        password == null || privateKeyPem == null,
        'пароль и ключ одновременно не задаются',
      );

  /// Читает закрытый ключ с диска. Passphrase не сохраняется.
  static Future<SshCredentials> keyFromFile(
    String path, {
    String? passphrase,
    Map<String, String>? environment,
  }) async {
    final expanded = _expandHome(path, environment ?? Platform.environment);
    try {
      final pem = await File(expanded).readAsString();
      return SshCredentials(privateKeyPem: pem, passphrase: passphrase);
    } on FileSystemException catch (e) {
      throw AdminCommandException(
        failure: AdminFailure.transport,
        message: 'ключ не читается: ${e.message}',
      );
    }
  }

  final String? password;
  final String? privateKeyPem;
  final String? passphrase;

  /// Раскрывает `~` и `~/…` в домашний каталог пользователя.
  static String _expandHome(String path, Map<String, String> environment) {
    final second = path.length > 1 ? path[1] : '';
    final looksLikeHome =
        path == '~' ||
        (path.startsWith('~') &&
            (second == '/' || second == Platform.pathSeparator));
    if (!looksLikeHome) return path;
    final home = environment['HOME'] ?? environment['USERPROFILE'];
    if (home == null || home.isEmpty) return path;
    return '$home${path.substring(1)}';
  }
}

final class _RawCommandResult {
  const new({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    required this.duration,
    required this.truncated,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final Duration duration;
  final bool truncated;
}

/// SSH-клиент к серверу координатора. Держит одно соединение и открывает
/// отдельный канал на каждую команду; после обрыва переподключается сам.
final class SshRemoteCommandRunner implements RemoteCommandRunner {
  new({
    required this.settings,
    required this.credentials,
    this.verifyHostKey,
    this.connectTimeout = const Duration(seconds: 20),
    this.maxOutputBytes = 2 << 20,
  });

  final ControlSettings settings;
  final SshCredentials credentials;
  final HostKeyVerifier? verifyHostKey;
  final Duration connectTimeout;
  final int maxOutputBytes;

  SSHClient? _client;
  Future<void>? _connecting;
  String? _lastFingerprint;
  String? _hostKeyMismatch;
  String? _container;

  /// Контейнер, в котором выполняется `coordinator admin`; `null` — прямое
  /// подключение на сервере.
  String? get container => _container;

  /// Выбирает контейнер для следующих команд; `null` — прямое подключение.
  void selectContainer(String? name) {
    _container = name == null || name.trim().isEmpty
        ? null
        : AdminInput.dockerContainer(name);
  }

  /// Последний показанный сервером отпечаток (для сохранения в настройках).
  String? get lastFingerprint => _lastFingerprint;

  /// Подключение установлено и не закрыто.
  bool get connected => _client != null && !_client!.isClosed;

  Future<void> connect() {
    if (connected) return Future.value();
    return _connecting ??= _doConnect().whenComplete(() => _connecting = null);
  }

  Future<void> _doConnect() async {
    final problem = settings.validate();
    if (problem != null) {
      throw AdminCommandException(
        failure: AdminFailure.settings,
        message: problem,
      );
    }
    final identities = <SSHKeyPair>[];
    if (credentials.privateKeyPem != null) {
      try {
        identities.addAll(
          SSHKeyPair.fromPem(
            credentials.privateKeyPem!,
            credentials.passphrase,
          ),
        );
      } on SSHKeyDecodeError catch (e) {
        throw AdminCommandException(
          failure: AdminFailure.transport,
          message: 'закрытый ключ не разбирается: ${e.message}',
        );
      } on Object catch (e) {
        throw AdminCommandException(
          failure: AdminFailure.transport,
          message: 'ключ не разбирается: $e',
        );
      }
    }
    final password = credentials.password;
    final socket = await _connectSocket();
    final client = SSHClient(
      socket,
      username: settings.username,
      identities: identities.isEmpty ? null : identities,
      onPasswordRequest: password == null ? null : () => password,
      onUserInfoRequest: password == null
          ? null
          : (request) => request.prompts.length == 1 ? [password] : null,
      onVerifyHostKey: _verifyHostKey,
      keepAliveInterval: const Duration(seconds: 15),
      handshakeTimeout: connectTimeout,
      authTimeout: connectTimeout,
    );
    try {
      await client.authenticated.timeout(connectTimeout);
    } on TimeoutException {
      unawaited(client.close());
      throw const AdminCommandException(
        failure: AdminFailure.transport,
        message: 'сервер не ответил на вход за отведённое время',
      );
    } on SSHAuthFailError catch (e) {
      unawaited(client.close());
      throw AdminCommandException(
        failure: AdminFailure.transport,
        message:
            _hostKeyMismatch ??
            'SSH не пустил: ${e.message}. Проверьте пользователя, ключ и '
                'права на сервере',
      );
    } on SSHError catch (e) {
      unawaited(client.close());
      throw AdminCommandException(
        failure: AdminFailure.transport,
        message: _hostKeyMismatch ?? 'SSH-соединение не установлено: $e',
      );
    } on Object catch (e) {
      unawaited(client.close());
      throw AdminCommandException(
        failure: AdminFailure.transport,
        message: _hostKeyMismatch ?? 'SSH-соединение не установлено: $e',
      );
    }
    _client = client;
  }

  Future<SSHSocket> _connectSocket() async {
    try {
      return await SSHSocket.connect(
        settings.host,
        settings.port,
        timeout: connectTimeout,
      );
    } on SocketException catch (e) {
      throw AdminCommandException(
        failure: AdminFailure.transport,
        message: 'нет связи с ${settings.host}:${settings.port}: ${e.message}',
      );
    } on TimeoutException {
      throw AdminCommandException(
        failure: AdminFailure.transport,
        message: '${settings.host}:${settings.port} не ответил вовремя',
      );
    } on Object catch (e) {
      throw AdminCommandException(
        failure: AdminFailure.transport,
        message:
            'не удалось подключиться к ${settings.host}:${settings.port}: '
            '$e',
      );
    }
  }

  Future<bool> _verifyHostKey(String type, Uint8List fingerprint) async {
    final text = utf8.decode(fingerprint, allowMalformed: true);
    _lastFingerprint = text;
    final pinned = settings.hostKeyFingerprint.trim();
    if (pinned.isNotEmpty) {
      if (text != pinned) {
        _hostKeyMismatch =
            'отпечаток сервера не совпал: ожидался $pinned, получен $text. '
            'Соединение прервано';
        return false;
      }
      return true;
    }
    final verifier = verifyHostKey;
    if (verifier == null) {
      _hostKeyMismatch =
          'сервер показал отпечаток $text, но проверять его некому. '
          'Задайте отпечаток в настройках';
      return false;
    }
    final accepted = await verifier(HostKeyInfo(type: type, fingerprint: text));
    if (!accepted) {
      _hostKeyMismatch = 'отпечаток сервера $text отклонён оператором';
      return false;
    }
    return true;
  }

  @override
  Future<AdminCommandResult> run(AdminInvocation invocation) async {
    final command = buildRemoteCommand(
      executable: settings.executable,
      configPath: settings.configPath,
      arguments: invocation.arguments,
      dockerContainer: _container,
      operator: settings.username,
    );
    final raw = await _execute(command, arguments: invocation.arguments);
    return AdminCommandResult(
      invocation: invocation,
      command: command,
      exitCode: raw.exitCode,
      stdout: raw.stdout,
      stderr: raw.stderr,
      duration: raw.duration,
      truncated: raw.truncated,
    );
  }

  /// Список работающих контейнеров Docker на сервере.
  ///
  /// Выполняется на самом сервере, а не внутри контейнера: это нужно до
  /// выбора, где запускать `coordinator admin`.
  Future<List<DockerContainer>> listContainers() async {
    const docker = 'docker';
    final command = [
      docker,
      'ps',
      '--format',
      '{{json .}}',
    ].map(shellQuote).join(' ');
    final raw = await _execute(command, arguments: const ['docker', 'ps']);
    if (raw.truncated) {
      throw AdminCommandException(
        failure: AdminFailure.command,
        message: 'вывод docker ps больше предела и был обрезан',
        exitCode: raw.exitCode,
        stdout: raw.stdout,
        stderr: raw.stderr,
        arguments: const ['docker', 'ps'],
      );
    }
    if (raw.exitCode != 0) {
      throw AdminCommandException(
        failure: AdminFailure.command,
        message: _dockerMessage(raw),
        exitCode: raw.exitCode,
        stdout: raw.stdout,
        stderr: raw.stderr,
        arguments: const ['docker', 'ps'],
      );
    }
    return parseDockerContainers(raw.stdout);
  }

  static String _dockerMessage(_RawCommandResult result) {
    final text = result.stderr.trim();
    if (result.exitCode == 127 || text.contains('command not found')) {
      return 'Docker не найден на сервере: можно остаться на прямом '
          'подключении';
    }
    if (text.toLowerCase().contains('permission denied')) {
      return 'нет доступа к Docker: пользователь SSH не входит в группу '
          'docker. Можно остаться на прямом подключении';
    }
    final first = text
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    return first.isEmpty
        ? 'docker ps завершился с кодом ${result.exitCode}'
        : 'docker ps: $first';
  }

  Future<_RawCommandResult> _execute(
    String command, {
    required List<String> arguments,
  }) async {
    if (!connected) await connect();
    final client = _client;
    if (client == null || client.isClosed) {
      throw const AdminCommandException(
        failure: AdminFailure.transport,
        message: 'SSH-соединение закрыто',
      );
    }
    final stopwatch = Stopwatch()..start();
    final SSHSession session;
    try {
      session = await client.execute(command);
    } on SSHError catch (e) {
      throw AdminCommandException(
        failure: AdminFailure.transport,
        message: 'команда не запущена: $e',
        arguments: arguments,
      );
    }
    final out = BytesBuilder(copy: false);
    final err = BytesBuilder(copy: false);
    var truncated = false;
    final outDone = Completer<void>();
    final errDone = Completer<void>();

    void add(BytesBuilder target, List<int> data, Completer<void> done) {
      if (out.length + err.length + data.length > maxOutputBytes) {
        truncated = true;
        session.kill(SSHSignal.KILL);
        if (!done.isCompleted) done.complete();
        return;
      }
      target.add(data);
    }

    final outSub = session.stdout.listen(
      (data) => add(out, data, outDone),
      onDone: () {
        if (!outDone.isCompleted) outDone.complete();
      },
      onError: (Object e, StackTrace s) {
        if (!outDone.isCompleted) outDone.completeError(e, s);
      },
      cancelOnError: true,
    );
    final errSub = session.stderr.listen(
      (data) => add(err, data, errDone),
      onDone: () {
        if (!errDone.isCompleted) errDone.complete();
      },
      onError: (Object e, StackTrace s) {
        if (!errDone.isCompleted) errDone.completeError(e, s);
      },
      cancelOnError: true,
    );

    Timer? timer;
    Object? failure;
    try {
      timer = Timer(settings.timeout, () {
        failure = TimeoutException(null, settings.timeout);
        session
          ..kill(SSHSignal.KILL)
          ..close();
      });
      await session.done;
      await Future.wait<void>([outDone.future, errDone.future]);
    } on TimeoutException {
      failure = TimeoutException(null, settings.timeout);
    } on SSHError catch (e) {
      failure = e;
    } finally {
      timer?.cancel();
      await outSub.cancel();
      await errSub.cancel();
      stopwatch.stop();
    }
    if (failure is TimeoutException) {
      throw AdminCommandException(
        failure: AdminFailure.transport,
        message:
            'команда не успела за ${settings.timeoutSeconds} с и была '
            'остановлена',
        stdout: _decode(out),
        stderr: _decode(err),
        arguments: arguments,
      );
    }
    if (failure != null) {
      throw AdminCommandException(
        failure: AdminFailure.transport,
        message: 'SSH оборвал выполнение: $failure',
        stdout: _decode(out),
        stderr: _decode(err),
        arguments: arguments,
      );
    }
    return _RawCommandResult(
      exitCode: session.exitCode ?? -1,
      stdout: _decode(out),
      stderr: _decode(err),
      duration: stopwatch.elapsed,
      truncated: truncated,
    );
  }

  String _decode(BytesBuilder builder) =>
      utf8.decode(builder.takeBytes(), allowMalformed: true);

  Future<void> close() async {
    await _client?.close();
    _client = null;
  }
}
