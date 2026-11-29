import 'package:flutter/material.dart';

ThemeData notebookTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors =
      ColorScheme.fromSeed(
        seedColor: const Color(0xffb94c15),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xffffae7c) : const Color(0xffa44516),
        onPrimary: dark ? const Color(0xff3a1a08) : Colors.white,
        primaryContainer: dark
            ? const Color(0xff53301e)
            : const Color(0xffffe2d1),
        onPrimaryContainer: dark
            ? const Color(0xffffd0b1)
            : const Color(0xff55240b),
        secondaryContainer: dark
            ? const Color(0xff392d2b)
            : const Color(0xfff9eae1),
        onSecondaryContainer: dark
            ? const Color(0xffffd9c2)
            : const Color(0xff703219),
        surface: dark ? const Color(0xff232329) : const Color(0xfffffefd),
        surfaceContainerLow: dark
            ? const Color(0xff1f2025)
            : const Color(0xfffaf9f8),
        surfaceContainer: dark
            ? const Color(0xff1a1b20)
            : const Color(0xfff0eff2),
        surfaceContainerHigh: dark
            ? const Color(0xff2c2d34)
            : const Color(0xffecebef),
        onSurface: dark ? const Color(0xfff2f0f4) : const Color(0xff201f25),
        onSurfaceVariant: dark
            ? const Color(0xffb5b2bf)
            : const Color(0xff605d69),
        outline: dark ? const Color(0xff888491) : const Color(0xff74717d),
        outlineVariant: dark
            ? const Color(0xff363640)
            : const Color(0xffe4e1e7),
      );
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(8)),
  );
  final theme = ThemeData(
    colorScheme: colors,
    brightness: brightness,
    fontFamilyFallback: const [
      'MiSans',
      'Microsoft YaHei UI',
      'PingFang SC',
      'Noto Sans CJK SC',
    ],
    scaffoldBackgroundColor: colors.surfaceContainer,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.primary,
      selectionColor: colors.primary.withValues(alpha: .26),
    ),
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
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: const BorderRadius.all(Radius.circular(17)),
      ),
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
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
      labelLarge: theme.textTheme.labelLarge?.copyWith(
        letterSpacing: 0,
        fontWeight: FontWeight.w600,
      ),
      titleMedium: theme.textTheme.titleMedium?.copyWith(letterSpacing: 0),
    ),
  );
}
