import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Canonical tokens from the approved RobotAI UI master v1.1.
class RobotColors {
  const RobotColors(this.dark);
  final bool dark;
  static RobotColors of(BuildContext context) =>
      RobotColors(Theme.of(context).brightness == Brightness.dark);
  Color get background => Color(dark ? 0xff0a0e1a : 0xfff1f5fb);
  Color get surface => Color(dark ? 0xff121a2a : 0xffffffff);
  Color get raised => Color(dark ? 0xff182439 : 0xffe5edf9);
  Color get line => Color(dark ? 0xff334259 : 0xffaabbd0);
  Color get ink => Color(dark ? 0xfff5f7ff : 0xff17233b);
  Color get muted => Color(dark ? 0xffaebad1 : 0xff42536e);
  Color get accent => Color(dark ? 0xff90f6e7 : 0xff00766d);
  Color get onAccent => Color(dark ? 0xff09211f : 0xffffffff);
  Color get accentSurface => Color(dark ? 0xff173b3d : 0xffd8f2ed);
  Color get secondary => Color(dark ? 0xff90c7fa : 0xff245790);
  Color get violet => Color(dark ? 0xffd2bbff : 0xff6243a4);
  Color get warning => Color(dark ? 0xffffda9f : 0xff845909);
  Color get error => Color(dark ? 0xffffad9f : 0xffa93545);
}

class AppTheme {
  static final lightTheme = _theme(false);
  static final darkTheme = _theme(true);
  static ThemeData _theme(bool dark) {
    final c = RobotColors(dark);
    final scheme = ColorScheme.fromSeed(
      seedColor: c.accent,
      brightness: dark ? Brightness.dark : Brightness.light,
    ).copyWith(
      primary: c.accent,
      onPrimary: c.onAccent,
      secondary: c.secondary,
      surface: c.surface,
      surfaceContainer: c.raised,
      surfaceContainerHighest: c.raised,
      onSurface: c.ink,
      onSurfaceVariant: c.muted,
      outline: c.line,
      outlineVariant: c.line,
      primaryContainer: c.accentSurface,
      onPrimaryContainer: c.ink,
      error: c.error,
    );
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: c.line),
    );
    final button = ButtonStyle(
      minimumSize: WidgetStateProperty.all(const Size(48, 48)),
      padding: WidgetStateProperty.all(
        const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      shape: WidgetStateProperty.all(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: scheme.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.background,
      visualDensity: VisualDensity.standard,
      textTheme: Typography.material2021().black
          .apply(bodyColor: c.ink, displayColor: c.ink)
          .copyWith(
            titleLarge: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
            titleMedium: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: c.ink,
            ),
            bodyLarge: TextStyle(fontSize: 16, height: 1.5, color: c.ink),
            bodyMedium: TextStyle(fontSize: 14, height: 1.5, color: c.ink),
            bodySmall: TextStyle(fontSize: 12, height: 1.4, color: c.muted),
          ),
      appBarTheme: AppBarTheme(
        backgroundColor: c.background,
        foregroundColor: c.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: c.ink,
        ),
        systemOverlayStyle: (dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark)
            .copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: c.background,
            ),
      ),
      dividerTheme: DividerThemeData(color: c.line, thickness: 1, space: 1),
      cardTheme: CardThemeData(
        color: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: c.line),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        border: outline,
        enabledBorder: outline,
        focusedBorder: outline.copyWith(
          borderSide: BorderSide(color: c.accent, width: 2),
        ),
        contentPadding: const EdgeInsets.all(14),
        hintStyle: TextStyle(color: c.muted),
        errorMaxLines: 3,
      ),
      filledButtonTheme: FilledButtonThemeData(style: button),
      elevatedButtonTheme: ElevatedButtonThemeData(style: button),
      outlinedButtonTheme: OutlinedButtonThemeData(style: button),
      textButtonTheme: TextButtonThemeData(style: button),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: WidgetStateProperty.all(const Size(48, 48)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: c.raised,
        contentTextStyle: TextStyle(color: c.ink),
        actionTextColor: c.accent,
        behavior: SnackBarBehavior.floating,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: c.muted,
        textColor: c.ink,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
    );
  }
}
