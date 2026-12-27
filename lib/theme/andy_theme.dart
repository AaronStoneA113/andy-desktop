import 'package:material_ui/material_ui.dart';

class AndyColors {
  static const bgApp = Color(0xFF000000);
  static const bgSurface = Color(0xFF0A0A0A);
  static const bgUser = Color(0xFF161513);
  static const borderUser = Color(0xFF332E26);
  static const bgAssistant = Color(0xFF0B0C0E);
  static const borderAssistant = Color(0xFF222428);
  static const textUser = Color(0xFFFBF1C7);
  static const textReply = Color(0xFFEBDBB2);
  static const textHeading = Color(0xFFFABD2F);
  static const textBold = Color(0xFFFE8019);
  static const bgCode = Color(0xFF050505);
  static const bgMeta = Color(0xFF0B0B0B);
  static const border = Color(0xFF222222);
  static const textMuted = Color(0xFFA89984);
  static const textDim = Color(0xFF756D65);
  static const accent = Color(0xFFFABD2F);
  static const accentSoft = Color(0x24FABD2F);
  static const accentBorder = Color(0x59FABD2F);
  static const green = Color(0xFFB8BB26);
  static const red = Color(0xFFFB4934);
  static const redSoftBorder = Color(0x59F87171);
  static const diffAddBg = Color(0x1FB8BB26);
  static const diffDelBg = Color(0x1FFB4934);
  static const buttonDarkText = Color(0xFF111216);
}

ThemeData buildAndyTheme() {
  return ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: AndyColors.bgApp,
    canvasColor: AndyColors.bgApp,
    colorScheme: const ColorScheme.dark(
      surface: AndyColors.bgSurface,
      primary: AndyColors.accent,
      secondary: AndyColors.textBold,
      error: AndyColors.red,
      onPrimary: AndyColors.buttonDarkText,
      onSurface: AndyColors.textReply,
    ),
    fontFamily: 'Inter',
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: AndyColors.accent,
      selectionColor: Color(0x44FABD2F),
      selectionHandleColor: AndyColors.accent,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(const Color(0x44756D65)),
      radius: const Radius.circular(6),
      thickness: WidgetStateProperty.all(5),
    ),
  );
}
