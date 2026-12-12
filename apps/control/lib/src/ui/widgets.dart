import 'package:backpeer_control/src/format.dart';
import 'package:backpeer_control/src/theme/brand.dart';
import 'package:control/control.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Заголовок страницы с действиями.
final class PageHeader extends StatelessWidget {
  const new({
    required this.title,
    this.subtitle,
    this.actions = const [],
    super.key,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final palette = brandOf(context);
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.headlineMedium
              ?.copyWith(color: palette.text, fontSize: 26),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle!,
            style: TextStyle(color: palette.textMuted, fontSize: 13),
          ),
        ],
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 600;
        if (narrow && actions.isNotEmpty) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading,
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(spacing: 8, runSpacing: 8, children: actions),
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: heading),
              if (actions.isNotEmpty) ...[
                const SizedBox(width: 16),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Белая карточка-панель.
final class Panel extends StatelessWidget {
  const new({
    required this.child,
    this.title,
    this.actions,
    this.fill = false,
    super.key,
  });

  final String? title;
  final List<Widget>? actions;

  /// Растянуть [child] на оставшуюся высоту панели. Нужно для длинных
  /// списков в ограниченном окне, иначе фиксированная высота даёт overflow.
  final bool fill;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null || actions != null) ...[
              Row(
                children: [
                  if (title != null)
                    Expanded(
                      child: Text(
                        title!,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ...?actions,
                ],
              ),
              const SizedBox(height: 14),
            ],
            if (fill) Expanded(child: child) else child,
          ],
        ),
      ),
    );
  }
}

/// Заголовок внутри панели.
final class SectionTitle extends StatelessWidget {
  const new(this.text, {this.trailing, super.key});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: brandOf(context).textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Крупная цифра на «Обзоре».
final class StatTile extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    this.hint,
    this.icon,
    this.tone,
    this.onTap,
    super.key,
  });

  final String label;
  final String value;
  final String? hint;
  final IconData? icon;
  final BadgeTone? tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = brandOf(context);
    final color = switch (tone) {
      BadgeTone.danger => palette.danger,
      BadgeTone.warning => palette.warning,
      BadgeTone.good => palette.good,
      BadgeTone.info => palette.info,
      _ => palette.accent,
    };
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (icon != null)
                    Icon(icon, size: 16, color: palette.textMuted),
                  if (icon != null) const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                value,
                style: TextStyle(
                  color: color,
                  fontSize: 25,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              if (hint != null) ...[
                const SizedBox(height: 3),
                Text(
                  hint!,
                  style: TextStyle(color: palette.textMuted, fontSize: 11.5),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

enum BadgeTone { neutral, accent, good, warning, danger, info }

/// Небольшая цветная метка.
final class StatusBadge extends StatelessWidget {
  const new(this.text, {this.tone = BadgeTone.neutral, super.key});

  final String text;
  final BadgeTone tone;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    final (background, foreground) = switch (tone) {
      BadgeTone.accent => (p.accentSoft, p.accentStrong),
      BadgeTone.good => (p.goodSoft, p.good),
      BadgeTone.warning => (p.warningSoft, p.warning),
      BadgeTone.danger => (p.dangerSoft, p.danger),
      BadgeTone.info => (p.infoSoft, p.info),
      BadgeTone.neutral => (p.surface2, p.textMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: foreground,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Пара «подпись — значение» для карточек.
final class KeyValueGrid extends StatelessWidget {
  const new({required this.items, this.itemWidth = 220, super.key});

  final List<(String, String)> items;
  final double itemWidth;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth < itemWidth
            ? constraints.maxWidth
            : itemWidth;
        return Wrap(
          spacing: 20,
          runSpacing: 14,
          children: [
            for (final (label, value) in items)
              SizedBox(
                width: width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(color: p.textMuted, fontSize: 11.5),
                    ),
                    const SizedBox(height: 2),
                    SelectableText(
                      value,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Подпись моноширинным шрифтом.
final class MonoText extends StatelessWidget {
  const new(this.text, {this.color, this.fontSize = 12.5, super.key});

  final String text;
  final Color? color;
  final double fontSize;

  @override
  Widget build(BuildContext context) => SelectableText(
    text,
    style: TextStyle(
      fontFamily: 'monospace',
      fontSize: fontSize,
      color: color ?? brandOf(context).text,
    ),
  );
}

final class LoadingBox extends StatelessWidget {
  const new({this.label = 'Загрузка…', super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 36),
    child: Center(
      child: Column(
        children: [
          const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(height: 12),
          Text(label, style: TextStyle(color: brandOf(context).textMuted)),
        ],
      ),
    ),
  );
}

final class EmptyBox extends StatelessWidget {
  const new({
    required this.title,
    this.message,
    this.icon = Icons.inbox_outlined,
    this.action,
    super.key,
  });

  final String title;
  final String? message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 30),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            children: [
              Icon(icon, size: 34, color: p.textMuted),
              const SizedBox(height: 10),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: p.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (message != null) ...[
                const SizedBox(height: 4),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textMuted, fontSize: 12.5),
                ),
              ],
              if (action != null) ...[const SizedBox(height: 14), action!],
            ],
          ),
        ),
      ),
    );
  }
}

final class ErrorBox extends StatelessWidget {
  const new({required this.message, this.onRetry, this.details, super.key});

  final String message;
  final VoidCallback? onRetry;
  final String? details;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 260;
        final retry = onRetry == null
            ? null
            : TextButton(onPressed: onRetry, child: const Text('Повторить'));
        final messageRow = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, size: 18, color: p.danger),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: p.danger, fontSize: 13),
              ),
            ),
            if (!narrow && retry != null) retry,
          ],
        );
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: p.dangerSoft,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.danger.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              messageRow,
              if (narrow && retry != null)
                Align(alignment: Alignment.centerRight, child: retry),
              if (details != null && details!.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                MonoText(details!, fontSize: 11.5, color: p.danger),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Показывает ошибку команды с полным выводом; прочие ошибки — сообщением.
Future<void> showFailure(
  BuildContext context,
  Object error, {
  String? title,
}) async {
  if (error is AdminCommandException) {
    await showDialog<void>(
      context: context,
      builder: (context) => CommandOutputDialog(
        title: title ?? 'Команда не выполнена',
        message: error.message,
        exitCode: error.exitCode,
        stdout: error.stdout,
        stderr: error.stderr,
        arguments: error.arguments,
      ),
    );
    return;
  }
  final message = switch (error) {
    AdminProtocolException() => error.message,
    ControlStoreException() => error.message,
    AdminInputException() => error.message,
    _ => '$error',
  };
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// Окно с выводом команды: код возврата, stdout и stderr.
final class CommandOutputDialog extends StatelessWidget {
  const new({
    required this.title,
    required this.message,
    this.exitCode,
    this.stdout = '',
    this.stderr = '',
    this.arguments = const [],
    super.key,
  });

  final String title;
  final String message;
  final int? exitCode;
  final String stdout;
  final String stderr;
  final List<String> arguments;

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    final output = StringBuffer();
    if (stdout.trim().isNotEmpty) output.writeln(stdout.trim());
    if (stderr.trim().isNotEmpty) {
      if (output.isNotEmpty) output.writeln();
      output
        ..writeln('stderr:')
        ..writeln(stderr.trim());
    }
    final available = MediaQuery.sizeOf(context).width - 120;
    final width = available < 680
        ? (available < 320 ? 320.0 : available)
        : 680.0;
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: width,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message, style: TextStyle(color: p.text)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  if (exitCode != null)
                    Text(
                      'код возврата: $exitCode',
                      style: TextStyle(color: p.textMuted, fontSize: 12),
                    ),
                  if (arguments.isNotEmpty)
                    Text(
                      'admin ${arguments.join(' ')}',
                      style: TextStyle(color: p.textMuted, fontSize: 12),
                    ),
                ],
              ),
              if (output.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 360),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.border),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      output.toString().trimRight(),
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () =>
              Clipboard.setData(ClipboardData(text: output.toString())),
          child: const Text('Скопировать вывод'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Закрыть'),
        ),
      ],
    );
  }
}

/// Спрашивает причину изменения. Возвращает очищенную причину или `null`.
Future<String?> askReason(
  BuildContext context, {
  required String title,
  required String target,
  required String action,
  required String warning,
  bool danger = true,
}) => showDialog<String>(
  context: context,
  builder: (context) => _ReasonDialog(
    title: title,
    target: target,
    action: action,
    warning: warning,
    danger: danger,
  ),
);

final class _ReasonDialog extends StatefulWidget {
  const new({
    required this.title,
    required this.target,
    required this.action,
    required this.warning,
    required this.danger,
  });

  final String title;
  final String target;
  final String action;
  final String warning;
  final bool danger;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

final class _ReasonDialogState extends State<_ReasonDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      final reason = AdminInput.reason(_controller.text);
      Navigator.of(context).pop(reason);
    } on AdminInputException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = brandOf(context);
    final available = MediaQuery.sizeOf(context).width - 120;
    final width = available < 520
        ? (available < 320 ? 320.0 : available)
        : 520.0;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.target,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: widget.danger ? p.dangerSoft : p.warningSoft,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    widget.danger
                        ? Icons.warning_amber_rounded
                        : Icons.info_outline,
                    size: 18,
                    color: widget.danger ? p.danger : p.warning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.warning,
                      style: TextStyle(
                        color: widget.danger ? p.danger : p.warning,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              autofocus: true,
              maxLength: 500,
              minLines: 2,
              maxLines: 4,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Причина',
                hintText: 'почему это нужно сделать',
                errorText: _error,
              ),
            ),
            Text(
              'Причина попадёт в журнал администратора координатора.',
              style: TextStyle(color: p.textMuted, fontSize: 11.5),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          style: widget.danger
              ? FilledButton.styleFrom(backgroundColor: p.danger)
              : null,
          onPressed: _submit,
          child: Text(widget.action),
        ),
      ],
    );
  }
}

/// Карточка с горизонтально прокручиваемой таблицей.
final class TablePanel extends StatelessWidget {
  const new({
    required this.child,
    this.title,
    this.actions,
    this.fill = false,
    super.key,
  });

  final String? title;
  final List<Widget>? actions;

  /// Растянуть [child] на оставшуюся высоту панели. Нужно для длинных
  /// списков в ограниченном окне, иначе фиксированная высота даёт overflow.
  final bool fill;
  final Widget child;

  @override
  Widget build(BuildContext context) => Panel(
    title: title,
    actions: actions,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: child,
    ),
  );
}

String bytesOrDash(int value) => value <= 0 ? '—' : formatBytes(value);
