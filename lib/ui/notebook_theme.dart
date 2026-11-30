import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import 'notebook_preferences.dart';

ThemeData notebookTheme(
  Brightness brightness, [
  NotebookPreferences preferences = const NotebookPreferences(),
]) {
  final dark = brightness == Brightness.dark;
  final (accentLight, accentDark) = switch (preferences.accent) {
    NotebookAccent.copper => (const Color(0xffa44516), const Color(0xffffae7c)),
    NotebookAccent.blue => (const Color(0xff21599b), const Color(0xffa4c9ff)),
    NotebookAccent.green => (const Color(0xff27634e), const Color(0xff9ed9c2)),
  };
  final accent = dark ? accentDark : accentLight;
  final copper = preferences.accent == NotebookAccent.copper;
  final base = dark ? const Color(0xff232329) : const Color(0xfffffefd);
  final colors =
      ColorScheme.fromSeed(
        seedColor: accentLight,
        brightness: brightness,
      ).copyWith(
        primary: accent,
        onPrimary: dark ? const Color(0xff18181e) : Colors.white,
        primaryContainer: dark
            ? const Color(0xff53301e)
            : const Color(0xffffe2d1),
        onPrimaryContainer: dark
            ? const Color(0xffffd0b1)
            : const Color(0xff55240b),
        secondaryContainer: Color.alphaBlend(
          accent.withValues(alpha: dark ? .13 : .13),
          base,
        ),
        onSecondaryContainer: copper
            ? (dark ? const Color(0xffffd9c2) : const Color(0xff703219))
            : accent,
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
      bodyLarge: theme.textTheme.bodyLarge?.copyWith(
        fontSize: preferences.fontSize,
      ),
      labelLarge: theme.textTheme.labelLarge?.copyWith(
        letterSpacing: 0,
        fontWeight: FontWeight.w600,
      ),
      titleMedium: theme.textTheme.titleMedium?.copyWith(letterSpacing: 0),
    ),
  );
}

FThemeData notebookComponents(ThemeData theme) {
  final palette = theme.colorScheme;
  final base = palette.brightness == Brightness.dark
      ? FTheme.neutral.dark.desktop
      : FTheme.neutral.light.desktop;
  return FThemeData(
    touch: false,
    colors: base.colors.copyWith(
      background: palette.surface,
      foreground: palette.onSurface,
      card: palette.surface,
      primary: palette.primary,
      primaryForeground: palette.onPrimary,
      secondary: palette.secondaryContainer,
      secondaryForeground: palette.onSecondaryContainer,
      muted: palette.surfaceContainer,
      mutedForeground: palette.onSurfaceVariant,
      border: palette.outlineVariant,
      barrier: Colors.black.withValues(alpha: .48),
    ),
  );
}
