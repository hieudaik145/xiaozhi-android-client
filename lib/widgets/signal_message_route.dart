import 'package:flutter/material.dart';

/// Compatibility wrapper. Message routes now honor the shared app theme.
class SignalMessageRoute extends StatelessWidget {
  const SignalMessageRoute({super.key, required this.child});
  final Widget child;
  static Widget wrap(bool enabled, Widget child) => child;
  @override
  Widget build(BuildContext context) => child;
}
