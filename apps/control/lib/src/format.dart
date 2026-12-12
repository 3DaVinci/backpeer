/// Форматы чисел и дат для интерфейса оператора.
String formatBytes(int bytes) {
  if (bytes < 0) return '—';
  const units = ['Б', 'КиБ', 'МиБ', 'ГиБ', 'ТиБ'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 100 || unit == 0 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

String formatInt(int value) {
  final text = value.abs().toString();
  final buffer = StringBuffer(value < 0 ? '−' : '');
  for (var i = 0; i < text.length; i++) {
    if (i > 0 && (text.length - i) % 3 == 0) buffer.write(' ');
    buffer.write(text[i]);
  }
  return buffer.toString();
}

String formatPercent(double value, {int digits = 1}) =>
    '${(value * 100).toStringAsFixed(digits)} %';

String formatDate(DateTime? value) {
  if (value == null) return '—';
  final v = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(v.day)}.${two(v.month)}.${v.year} '
      '${two(v.hour)}:${two(v.minute)}';
}

String formatRelative(DateTime? value) {
  if (value == null) return '—';
  final diff = DateTime.now().difference(value);
  if (diff.isNegative) return formatDate(value);
  if (diff.inMinutes < 1) return 'только что';
  if (diff.inMinutes < 60) return '${diff.inMinutes} мин назад';
  if (diff.inHours < 24) return '${diff.inHours} ч назад';
  if (diff.inDays < 30) return '${diff.inDays} дн назад';
  return formatDate(value);
}

String formatDuration(Duration value) {
  if (value.inMilliseconds < 1000) return '${value.inMilliseconds} мс';
  return '${(value.inMilliseconds / 1000).toStringAsFixed(1)} с';
}

/// Короткий идентификатор: начало и конец hex-строки.
String shortId(String value, {int head = 10, int tail = 6}) {
  if (value.length <= head + tail + 1) return value;
  return '${value.substring(0, head)}…${value.substring(value.length - tail)}';
}

String plural(int count, String one, String few, String many) {
  final mod10 = count % 10;
  final mod100 = count % 100;
  if (mod10 == 1 && mod100 != 11) return '$count $one';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return '$count $few';
  }
  return '$count $many';
}

String segmentStateName(String state) => switch (state) {
  'allocated' => 'выделяется',
  'stored' => 'сохранён',
  'needsRepair' => 'нужен ремонт',
  _ => state,
};

String revocationSourceName(String? value) => switch (value) {
  'account' => 'учётной записью',
  'operator' => 'оператором',
  _ => '—',
};
