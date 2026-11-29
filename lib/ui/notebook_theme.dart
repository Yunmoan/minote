import 'package:flutter/material.dart';

ThemeData notebookTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors =
      ColorScheme.fromSeed(
        seedColor: const Color(0xff315f50),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xffa0d2bb) : const Color(0xff285d49),
        onPrimary: dark ? const Color(0xff10271e) : Colors.white,
        secondaryContainer: dark
            ? const Color(0xff2b4037)
            : const Color(0xffe3eee7),
        onSecondaryContainer: dark
            ? const Color(0xffd1eadc)
            : const Color(0xff244c3d),
        surface: dark ? const Color(0xff1c1f1e) : const Color(0xfffefefd),
        surfaceContainer: dark
            ? const Color(0xff232725)
            : const Color(0xfff5f6f3),
        surfaceContainerHigh: dark
            ? const Color(0xff2b302d)
            : const Color(0xffeeefec),
        onSurface: dark ? const Color(0xffedf0ec) : const Color(0xff202722),
        onSurfaceVariant: dark
            ? const Color(0xffa7b2aa)
            : const Color(0xff56635a),
        outline: dark ? const Color(0xff77867d) : const Color(0xff6c796f),
        outlineVariant: dark
            ? const Color(0xff383f3a)
            : const Color(0xffdce0da),
      );
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(5)),
  );
  final theme = ThemeData(
    colorScheme: colors,
    brightness: brightness,
    fontFamilyFallback: const [
      'Microsoft YaHei UI',
      'PingFang SC',
      'Noto Sans CJK SC',
    ],
    scaffoldBackgroundColor: colors.surface,
    dividerTheme: DividerThemeData(
      color: colors.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        side: BorderSide(color: colors.outlineVariant),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: shape,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
    ),
    dialogTheme: DialogThemeData(
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)),
      ),
      backgroundColor: colors.surface,
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: shape,
      color: colors.surface,
      surfaceTintColor: Colors.transparent,
    ),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 400),
    ),
  );
  return theme.copyWith(
    textTheme: theme.textTheme.copyWith(
      bodySmall: theme.textTheme.bodySmall?.copyWith(
        color: colors.onSurfaceVariant,
        letterSpacing: 0,
      ),
      bodyMedium: theme.textTheme.bodyMedium?.copyWith(letterSpacing: 0),
      labelLarge: theme.textTheme.labelLarge?.copyWith(letterSpacing: 0),
    ),
  );
}
