import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Themes each Signal message route independently of the app preference.
class SignalMessageRoute extends StatelessWidget {
  const SignalMessageRoute({super.key, required this.child});

  static Widget wrap(bool enabled, Widget child) =>
      enabled ? SignalMessageRoute(child: child) : child;

  static const surface = Color(0xFF0A0E1A);
  static const panel = Color(0xFF142339);
  static const ink = Color(0xFFF4F7FF);
  static const soft = Color(0xFFAEBEDB);
  static const accent = Color(0xFFA2E9FF);
  static const line = Color(0xFF415377);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ambient = Theme.of(context);
    final dark = ThemeData.from(
      colorScheme: const ColorScheme.dark(
        surface: surface,
        surfaceContainer: panel,
        onSurface: ink,
        onSurfaceVariant: soft,
        primary: accent,
        onPrimary: surface,
        primaryContainer: panel,
        onPrimaryContainer: ink,
        outline: line,
      ),
      textTheme: ambient.textTheme.apply(bodyColor: ink, displayColor: ink),
      useMaterial3: ambient.useMaterial3,
    );
    return Theme(
      data: dark.copyWith(
        scaffoldBackgroundColor: surface,
        appBarTheme: const AppBarTheme(
          backgroundColor: surface,
          foregroundColor: ink,
          surfaceTintColor: Colors.transparent,
          systemOverlayStyle: SystemUiOverlayStyle.light,
        ),
        splashFactory: ambient.splashFactory,
      ),
      child: child,
    );
  }
}
