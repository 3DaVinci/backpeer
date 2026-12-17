import 'package:backpeer_control/src/state/control_controller.dart';
import 'package:backpeer_control/src/theme/brand.dart';
import 'package:backpeer_control/src/ui/widgets.dart';
import 'package:control/control.dart';
import 'package:material_ui/material_ui.dart';

/// Экран подключения: адрес сервера, пользователь, ключ или пароль.
///
/// Пароль и passphrase вводятся каждый раз и не сохраняются. Отпечаток
/// сервера сохраняется после первого подтверждения.
final class ConnectScreen extends StatefulWidget {
  const new({required this.controller, super.key});

  final ControlController controller;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

final class _ConnectScreenState extends State<ConnectScreen> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _user;
  late final TextEditingController _keyPath;
  late final TextEditingController _passphrase;
  late final TextEditingController _password;
  late final TextEditingController _fingerprint;
  late final TextEditingController _executable;
  late final TextEditingController _config;
  late final TextEditingController _timeout;
  late SshAuthMode _mode;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final s = widget.controller.settings;
    _host = TextEditingController(text: s.host);
    _port = TextEditingController(text: '${s.port}');
    _user = TextEditingController(text: s.username);
    _keyPath = TextEditingController(text: s.privateKeyPath);
    _passphrase = TextEditingController();
    _password = TextEditingController();
    _fingerprint = TextEditingController(text: s.hostKeyFingerprint);
    _executable = TextEditingController(text: s.executable);
    _config = TextEditingController(text: s.configPath);
    _timeout = TextEditingController(text: '${s.timeoutSeconds}');
    _mode = s.authMode;
  }

  @override
  void dispose() {
    for (final c in [
      _host,
      _port,
      _user,
      _keyPath,
      _passphrase,
      _password,
      _fingerprint,
      _executable,
      _config,
      _timeout,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _connect() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final target = ControlSettings(
        host: AdminInput.host(_host.text),
        port: AdminInput.port(_port.text),
        username: AdminInput.username(_user.text),
        authMode: _mode,
        privateKeyPath: AdminInput.optionalPath(_keyPath.text),
        hostKeyFingerprint: AdminInput.fingerprint(_fingerprint.text),
        executable: AdminInput.executable(_executable.text),
        configPath: AdminInput.optionalPath(_config.text),
        timeoutSeconds: AdminInput.timeoutSeconds(_timeout.text),
        dockerContainer: widget.controller.settings.dockerContainer,
      );
      final problem = target.validate();
      if (problem != null) throw AdminInputException(problem);

      final SshCredentials credentials;
      if (_mode == SshAuthMode.key) {
        if (target.privateKeyPath.isEmpty) {
          throw const AdminInputException('укажите файл закрытого ключа');
        }
        credentials = await SshCredentials.keyFromFile(
          target.privateKeyPath,
          passphrase: _passphrase.text.isEmpty ? null : _passphrase.text,
        );
      } else {
        if (_password.text.isEmpty) {
          throw const AdminInputException('введите пароль SSH');
        }
        credentials = SshCredentials(password: _password.text);
      }

      await widget.controller.connect(
        target: target,
        credentials: credentials,
        onUnknownHostKey: _confirmFingerprint,
      );
      if (!mounted) return;
      if (!widget.controller.connected) {
        setState(() {
          _error =
              widget.controller.connectionError ?? 'Подключение не удалось';
        });
      }
    } on AdminInputException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on AdminCommandException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object catch (e) {
      if (mounted) setState(() => _error = 'Ошибка подключения: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmFingerprint(HostKeyInfo info) async {
    if (!mounted) return false;
    final p = brandOf(context);
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Новый сервер'),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Сервер показал ключ, которого нет в настройках. Сверьте '
                'отпечаток с тем, что печатает администратор сервера. Если '
                'отпечаток другой — подключение может перехватываться.',
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: p.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      info.type,
                      style: TextStyle(color: p.textMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      info.fingerprint,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'После подтверждения отпечаток сохранится в настройках. '
                'При следующем подключении другой ключ будет отвергнут.',
                style: TextStyle(color: p.textMuted, fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отклонить'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Доверять и сохранить'),
          ),
        ],
      ),
    );
    return accepted ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    final storageError = widget.controller.storageError;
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
                      child: Icon(
                        Icons.admin_panel_settings_outlined,
                        color: p.accentStrong,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Backpeer',
                          style: TextStyle(
                            color: p.text,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                        ),
                        Text(
                          'управление координатором',
                          style: TextStyle(color: p.textMuted, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Подключение к серверу',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Приложение открывает SSH-соединение и выполняет '
                          'подкоманды coordinator admin. Своего доступа к базе '
                          'у него нет.',
                          style: TextStyle(color: p.textMuted, fontSize: 12.5),
                        ),
                        if (storageError != null) ...[
                          const SizedBox(height: 14),
                          ErrorBox(
                            message: storageError,
                            details:
                                'Настройки можно задать заново; при '
                                'следующем запуске они не сохранятся.',
                          ),
                        ],
                        const SizedBox(height: 20),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: _host,
                                decoration: const InputDecoration(
                                  labelText: 'Сервер',
                                  hintText: 'coordinator.example.org',
                                ),
                                textInputAction: TextInputAction.next,
                              ),
                            ),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 110,
                              child: TextField(
                                controller: _port,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Порт',
                                ),
                                textInputAction: TextInputAction.next,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _user,
                          decoration: const InputDecoration(
                            labelText: 'Пользователь SSH',
                            hintText: 'operator',
                            helperText:
                                'Это имя попадёт в журнал координатора '
                                'как оператор',
                            helperMaxLines: 2,
                          ),
                          textInputAction: TextInputAction.next,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Способ входа',
                          style: TextStyle(color: p.textMuted, fontSize: 12),
                        ),
                        const SizedBox(height: 6),
                        SegmentedButton<SshAuthMode>(
                          segments: const [
                            ButtonSegment(
                              value: SshAuthMode.key,
                              label: Text('Ключ'),
                              icon: Icon(Icons.key_outlined, size: 16),
                            ),
                            ButtonSegment(
                              value: SshAuthMode.password,
                              label: Text('Пароль'),
                              icon: Icon(Icons.password_outlined, size: 16),
                            ),
                          ],
                          selected: {_mode},
                          onSelectionChanged: (value) =>
                              setState(() => _mode = value.first),
                        ),
                        const SizedBox(height: 14),
                        if (_mode == SshAuthMode.key) ...[
                          TextField(
                            controller: _keyPath,
                            decoration: const InputDecoration(
                              labelText: 'Закрытый ключ',
                              hintText: '~/.ssh/id_ed25519',
                            ),
                            textInputAction: TextInputAction.next,
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _passphrase,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'Passphrase ключа (если есть)',
                            ),
                            textInputAction: TextInputAction.next,
                          ),
                        ] else
                          TextField(
                            controller: _password,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'Пароль SSH',
                            ),
                            onSubmitted: (_) => _connect(),
                          ),
                        const SizedBox(height: 8),
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: const EdgeInsets.only(top: 8),
                          title: Text(
                            'Дополнительно',
                            style: TextStyle(color: p.textMuted, fontSize: 12),
                          ),
                          children: [
                            TextField(
                              controller: _fingerprint,
                              decoration: const InputDecoration(
                                labelText: 'Отпечаток сервера',
                                hintText:
                                    'SHA256:… (пусто — спросить при '
                                    'первом подключении)',
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _executable,
                                    decoration: const InputDecoration(
                                      labelText: 'Программа coordinator',
                                      hintText: 'coordinator или /opt/…/bin/coordinator',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                SizedBox(
                                  width: 130,
                                  child: TextField(
                                    controller: _timeout,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Таймаут, с',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _config,
                              decoration: const InputDecoration(
                                labelText: 'Файл настроек администратора',
                                hintText: '/etc/fs-coordinator/admin.yaml',
                              ),
                            ),
                          ],
                        ),
                        if (_error != null ||
                            widget.controller.connectionError != null) ...[
                          const SizedBox(height: 14),
                          ErrorBox(
                            message:
                                _error ??
                                widget.controller.connectionError ??
                                'Не удалось подключиться',
                          ),
                        ],
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            FilledButton.icon(
                              onPressed: _busy ? null : _connect,
                              icon: _busy
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.terminal, size: 18),
                              label: Text(
                                _busy ? 'Подключение…' : 'Подключиться',
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                'Пароль и passphrase не сохраняются. Все '
                                'изменения пишутся в журнал координатора.',
                                style: TextStyle(
                                  color: p.textMuted,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Нужен пользователь ОС из группы администраторов на сервере '
                  'и роль базы fs_admin. Команды — docs/ops/control.md.',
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
