import 'package:flutter/painting.dart';
import 'package:material_ui/material_ui.dart'
    show Brightness, BuildContext, Theme;

/// Цвета Backpeer для приложения оператора.
///
/// Палитра та же, что у сайта и веб-панели ([docs/brand/colors.md]);
/// экраны берут цвета из [brandOf], а не из констант напрямую.
final class BrandColors {
  const new({
    required this.background,
    required this.backgroundAlt,
    required this.surface,
    required this.surface2,
    required this.text,
    required this.textMuted,
    required this.border,
    required this.accent,
    required this.accentStrong,
    required this.accentSoft,
    required this.onAccent,
    required this.focus,
    required this.danger,
    required this.dangerSoft,
    required this.warning,
    required this.warningSoft,
    required this.good,
    required this.goodSoft,
    required this.info,
    required this.infoSoft,
  });

  static const light = BrandColors(
    background: Color(0xFFFBFBF9),
    backgroundAlt: Color(0xFFF1F3F0),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFF7F8F6),
    text: Color(0xFF1A1F1C),
    textMuted: Color(0xFF59625D),
    border: Color(0xFFDDE2DE),
    accent: Color(0xFF0F6B5C),
    accentStrong: Color(0xFF0A5246),
    accentSoft: Color(0xFFDCEFEA),
    onAccent: Color(0xFFFFFFFF),
    focus: Color(0xFF1B66D1),
    danger: Color(0xFFB3261E),
    dangerSoft: Color(0xFFFCE8E6),
    warning: Color(0xFF8A5A00),
    warningSoft: Color(0xFFFFF4D6),
    good: Color(0xFF0F6B5C),
    goodSoft: Color(0xFFDCEFEA),
    info: Color(0xFF1B66D1),
    infoSoft: Color(0xFFE8F0FE),
  );

  static const dark = BrandColors(
    background: Color(0xFF111513),
    backgroundAlt: Color(0xFF171C19),
    surface: Color(0xFF1C221F),
    surface2: Color(0xFF202723),
    text: Color(0xFFE7ECE9),
    textMuted: Color(0xFFA3ADA8),
    border: Color(0xFF2D3531),
    accent: Color(0xFF4CC2A9),
    accentStrong: Color(0xFF79D6C2),
    accentSoft: Color(0xFF19332D),
    onAccent: Color(0xFF08201B),
    focus: Color(0xFF7FB0FF),
    danger: Color(0xFFF2B8B5),
    dangerSoft: Color(0xFF3A1D1B),
    warning: Color(0xFFF0C060),
    warningSoft: Color(0xFF33290F),
    good: Color(0xFF4CC2A9),
    goodSoft: Color(0xFF19332D),
    info: Color(0xFF7FB0FF),
    infoSoft: Color(0xFF142A44),
  );

  final Color background;
  final Color backgroundAlt;
  final Color surface;
  final Color surface2;
  final Color text;
  final Color textMuted;
  final Color border;
  final Color accent;
  final Color accentStrong;
  final Color accentSoft;
  final Color onAccent;
  final Color focus;
  final Color danger;
  final Color dangerSoft;
  final Color warning;
  final Color warningSoft;
  final Color good;
  final Color goodSoft;
  final Color info;
  final Color infoSoft;
}

/// Палитра текущей темы.
BrandColors brandOf(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? BrandColors.dark
    : BrandColors.light;
