import 'package:material_ui/material_ui.dart';

ThemeData pixelKitTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(
    seedColor: const Color(0xff6042ad),
    brightness: brightness,
  );
  final scheme = base.copyWith(
    primary: dark ? const Color(0xffd0b9ff) : const Color(0xff6042ad),
    onPrimary: dark ? const Color(0xff332362) : const Color(0xffffffff),
    surface: dark ? const Color(0xff1b1723) : const Color(0xfffaf8ff),
    surfaceContainerLow: dark
        ? const Color(0xff252032)
        : const Color(0xffffffff),
    onSurface: dark ? const Color(0xfff5efff) : const Color(0xff21192e),
    primaryContainer: dark ? const Color(0xff3d2b5b) : const Color(0xffeee5ff),
    onPrimaryContainer: dark
        ? const Color(0xfff5efff)
        : const Color(0xff362170),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(backgroundColor: scheme.surface),
    cardTheme: CardThemeData(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
    ),
  );
}
