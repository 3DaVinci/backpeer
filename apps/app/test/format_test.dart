// Отображение кредитов: четыре знака после запятой (панель оператора и
// приложение показывают учёт одинаково).
import 'package:app/l10n/app_localizations.dart';
import 'package:app/src/ui/format.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('кредиты: четыре знака после запятой, локаль интерфейса', () async {
    final ru = await AppLocalizations.delegate.load(const Locale('ru'));
    final en = await AppLocalizations.delegate.load(const Locale('en'));

    // Точные значения не теряют нули: баланс и грант видны целиком.
    expect(formatCredits(ru, 600 * 1000000), '600,0000');
    // Дневное списание в доли кредита не превращается в ноль.
    expect(formatCredits(ru, 40000), '0,0400');
    // Пятый знак округляется, а не отбрасывается.
    expect(formatCredits(ru, 1234567), '1,2346');
    expect(formatCredits(ru, -1234567), '-1,2346');
    // Английский интерфейс — точка, русский — запятая.
    expect(formatCredits(en, 1234567), '1.2346');
  });
}
