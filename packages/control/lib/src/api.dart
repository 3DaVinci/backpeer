import 'dart:convert';

import 'package:control/src/command.dart';
import 'package:control/src/errors.dart';
import 'package:control/src/models.dart';
import 'package:control/src/result.dart';

/// Команды `coordinator admin` с разбором JSON.
///
/// Все методы только вызывают подкоманды CLI и читают их `--json`; своей
/// работы с базой у приложения нет. Изменяющие методы требуют причину,
/// которую координатор запишет в `admin_audit`.
final class AdminApi {
  const new(this.runner, {this.onResult});

  final RemoteCommandRunner runner;

  /// Журнал приложения: вызывается после каждой команды, в том числе
  /// неудачной (если сервер ответил).
  final void Function(AdminCommandResult result)? onResult;

  Future<AdminStats> stats() async => AdminStats.fromJson(
    await _jsonMap(
      const AdminInvocation(
        action: AdminAction.stats,
        title: 'Сводка координатора',
        arguments: ['--json', 'stats'],
      ),
    ),
  );

  Future<AccountListPage> listAccounts({
    int limit = 100,
    int offset = 0,
  }) async {
    final n = _range(limit, 1, 1000, 'записей');
    final o = offset < 0 ? 0 : offset;
    return AccountListPage.fromJson(
      await _jsonMap(
        AdminInvocation(
          action: AdminAction.accountList,
          title: 'Список учётных записей',
          arguments: [
            '--json',
            'account',
            'list',
            '--limit',
            '$n',
            if (o > 0) ...['--offset', '$o'],
          ],
        ),
      ),
    );
  }

  Future<List<AccountSummary>> findAccounts(String query) async {
    final q = AdminInput.accountQuery(query);
    final list = await _jsonList(
      AdminInvocation(
        action: AdminAction.accountFind,
        title: 'Поиск учётной записи',
        arguments: ['--json', 'account', 'find', q],
      ),
    );
    return [for (final item in list) AccountSummary.fromJson(_asMap(item))];
  }

  Future<AccountDetail> showAccount(String query) async {
    final q = AdminInput.accountQuery(query);
    return AccountDetail.fromJson(
      await _jsonMap(
        AdminInvocation(
          action: AdminAction.accountShow,
          title: 'Учётная запись',
          arguments: ['--json', 'account', 'show', q],
        ),
      ),
    );
  }

  Future<MutationOutcome> blockAccount(
    String query, {
    required String reason,
  }) async => await _mutation(
    AdminInvocation(
      action: AdminAction.accountBlock,
      title: 'Блокировка учётной записи',
      arguments: [
        '--json',
        'account',
        'block',
        AdminInput.accountQuery(query),
        '--reason',
        AdminInput.reason(reason),
        '--yes',
      ],
      mutating: true,
    ),
  );

  Future<MutationOutcome> unblockAccount(
    String query, {
    required String reason,
  }) async => await _mutation(
    AdminInvocation(
      action: AdminAction.accountUnblock,
      title: 'Разблокировка учётной записи',
      arguments: [
        '--json',
        'account',
        'unblock',
        AdminInput.accountQuery(query),
        '--reason',
        AdminInput.reason(reason),
        '--yes',
      ],
      mutating: true,
    ),
  );

  Future<AccountDeletionResult> deleteAccount(
    String query, {
    required String reason,
  }) async => AccountDeletionResult.fromJson(
    await _jsonMap(
      AdminInvocation(
        action: AdminAction.accountDelete,
        title: 'Удаление учётной записи',
        arguments: [
          '--json',
          'account',
          'delete',
          AdminInput.accountQuery(query),
          '--reason',
          AdminInput.reason(reason),
          '--yes',
        ],
        mutating: true,
      ),
    ),
  );

  Future<MutationOutcome> revokeDevice(
    String device, {
    required String reason,
  }) async => await _mutation(
    AdminInvocation(
      action: AdminAction.deviceRevoke,
      title: 'Отзыв устройства',
      arguments: [
        '--json',
        'device',
        'revoke',
        AdminInput.deviceId(device),
        '--reason',
        AdminInput.reason(reason),
        '--yes',
      ],
      mutating: true,
    ),
  );

  Future<List<NodeInfo>> listNodes({String? account}) async {
    final q = account == null || account.trim().isEmpty
        ? null
        : AdminInput.accountQuery(account);
    final list = await _jsonList(
      AdminInvocation(
        action: AdminAction.nodeList,
        title: 'Список хранителей',
        arguments: [
          '--json',
          'node',
          'list',
          if (q != null) ...['--account', q],
        ],
      ),
    );
    return [for (final item in list) NodeInfo.fromJson(_asMap(item))];
  }

  Future<NodeInfo> showNode(String node) async {
    final n = AdminInput.nodeId(node);
    return NodeInfo.fromJson(
      await _jsonMap(
        AdminInvocation(
          action: AdminAction.nodeShow,
          title: 'Хранитель',
          arguments: ['--json', 'node', 'show', n],
        ),
      ),
    );
  }

  Future<MutationOutcome> excludeNode(
    String node, {
    required String reason,
  }) async => await _mutation(
    AdminInvocation(
      action: AdminAction.nodeExclude,
      title: 'Исключение узла',
      arguments: [
        '--json',
        'node',
        'exclude',
        AdminInput.nodeId(node),
        '--reason',
        AdminInput.reason(reason),
        '--yes',
      ],
      mutating: true,
    ),
  );

  Future<MutationOutcome> includeNode(
    String node, {
    required String reason,
  }) async => await _mutation(
    AdminInvocation(
      action: AdminAction.nodeInclude,
      title: 'Возврат узла',
      arguments: [
        '--json',
        'node',
        'include',
        AdminInput.nodeId(node),
        '--reason',
        AdminInput.reason(reason),
        '--yes',
      ],
      mutating: true,
    ),
  );

  Future<RelayStats> relayStats({int days = 7}) async {
    final d = _range(days, 1, 90, 'дней');
    return RelayStats.fromJson(
      await _jsonMap(
        AdminInvocation(
          action: AdminAction.relayStats,
          title: 'Метрики relay',
          arguments: ['--json', 'relay', 'stats', '--days', '$d'],
        ),
      ),
    );
  }

  Future<RepairStats> repairStats({int hours = 24}) async {
    final h = _range(hours, 1, 2160, 'часов');
    return RepairStats.fromJson(
      await _jsonMap(
        AdminInvocation(
          action: AdminAction.repairStats,
          title: 'Метрики ремонта',
          arguments: ['--json', 'repair', 'stats', '--hours', '$h'],
        ),
      ),
    );
  }

  Future<List<RuntimeSettingEntry>> configGet() async {
    final list = await _jsonList(
      const AdminInvocation(
        action: AdminAction.configGet,
        title: 'Настройки координатора',
        arguments: ['--json', 'config', 'get'],
      ),
    );
    return [
      for (final item in list) RuntimeSettingEntry.fromJson(_asMap(item)),
    ];
  }

  Future<MutationOutcome> configSet(
    String key,
    Object value, {
    required String reason,
  }) => _mutation(
    AdminInvocation(
      action: AdminAction.configSet,
      title: 'Изменение настройки',
      arguments: [
        '--json',
        'config',
        'set',
        AdminInput.settingKey(key),
        AdminInput.settingValue(value),
        '--reason',
        AdminInput.reason(reason),
        '--yes',
      ],
      mutating: true,
    ),
  );

  Future<MutationOutcome> configReset(String key, {required String reason}) =>
      _mutation(
        AdminInvocation(
          action: AdminAction.configReset,
          title: 'Сброс настройки',
          arguments: [
            '--json',
            'config',
            'reset',
            AdminInput.settingKey(key),
            '--reason',
            AdminInput.reason(reason),
            '--yes',
          ],
          mutating: true,
        ),
      );

  Future<List<AuditEntry>> audit({int limit = 50}) async {
    final n = _range(limit, 1, 10000, 'записей');
    final list = await _jsonList(
      AdminInvocation(
        action: AdminAction.audit,
        title: 'Журнал администратора',
        arguments: ['--json', 'audit', '--limit', '$n'],
      ),
    );
    return [for (final item in list) AuditEntry.fromJson(_asMap(item))];
  }

  Future<MutationOutcome> _mutation(AdminInvocation invocation) async =>
      MutationOutcome.fromJson(await _jsonMap(invocation));

  Future<Map<String, Object?>> _jsonMap(AdminInvocation invocation) async =>
      _asMap(await _json(invocation));

  Future<List<Object?>> _jsonList(AdminInvocation invocation) async {
    final value = await _json(invocation);
    if (value is List<Object?>) return value;
    if (value is List) return value.cast<Object?>();
    throw const AdminProtocolException('ответ: ожидался массив');
  }

  Future<Object?> _json(AdminInvocation invocation) async {
    final result = await runner.run(invocation);
    onResult?.call(result);
    if (result.truncated) {
      throw AdminCommandException(
        failure: AdminFailure.command,
        message: 'вывод команды больше предела и был обрезан',
        exitCode: result.exitCode,
        stdout: result.stdout,
        stderr: result.stderr,
        arguments: invocation.arguments,
      );
    }
    if (result.exitCode != 0) {
      throw AdminCommandException(
        failure: _failure(result.exitCode),
        message: _message(result),
        exitCode: result.exitCode,
        stdout: result.stdout,
        stderr: result.stderr,
        arguments: invocation.arguments,
      );
    }
    final text = result.stdout.trim();
    if (text.isEmpty) {
      throw AdminProtocolException(
        '${invocation.title}: сервер не вернул JSON',
      );
    }
    try {
      return jsonDecode(text);
    } on FormatException catch (e) {
      throw AdminProtocolException(
        '${invocation.title}: ответ не JSON (${e.message})',
      );
    }
  }

  static AdminFailure _failure(int code) => switch (code) {
    64 => AdminFailure.usage,
    77 => AdminFailure.noPermission,
    78 => AdminFailure.settings,
    _ => AdminFailure.command,
  };

  static String _message(AdminCommandResult result) {
    final raw = '${result.stderr}\n${result.stdout}';
    if (raw.contains('Could not find an option named "--offset"') ||
        raw.contains("Could not find an option named '--offset'")) {
      return 'координатор на сервере не поддерживает постраничный список '
          '(--offset): обновите coordinator admin';
    }
    if (raw.contains('неизвестная команда') ||
        raw.contains('Could not find a command named "list"')) {
      return 'координатор на сервере не знает команду account list: '
          'обновите coordinator admin';
    }
    final first = result.stderr
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    return switch (result.exitCode) {
      64 => first.isEmpty ? 'неверные аргументы команды' : first,
      77 =>
        'нет прав: пользователь сервера должен входить в группу '
            'администраторов и роль fs_admin. '
            '${first.isEmpty ? '' : first}',
      78 =>
        first.isEmpty
            ? 'ошибка настроек администратора на сервере'
            : 'настройки администратора: $first',
      -1 => 'команда не сообщила код возврата',
      final code => first.isEmpty ? 'команда завершилась с кодом $code' : first,
    };
  }

  static Map<String, Object?> _asMap(Object? value) {
    if (value is Map<String, Object?>) return value;
    if (value is Map) return value.cast<String, Object?>();
    throw const AdminProtocolException('ответ: ожидался объект');
  }

  static int _range(int value, int min, int max, String what) {
    if (value < min || value > max) {
      throw AdminInputException('$what — от $min до $max');
    }
    return value;
  }
}
