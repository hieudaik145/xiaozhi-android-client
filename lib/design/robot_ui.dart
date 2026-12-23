import 'package:flutter/material.dart';
import '../utils/app_theme.dart';

class RobotPage extends StatelessWidget {
  const RobotPage({
    super.key,
    required this.title,
    required this.children,
    this.footer,
    this.actions,
    this.onBack,
    this.canBack = true,
  });
  final String title;
  final List<Widget> children;
  final Widget? footer;
  final List<Widget>? actions;
  final VoidCallback? onBack;
  final bool canBack;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(title),
      leading: IconButton(
        tooltip: 'Quay lại',
        onPressed:
            canBack ? (onBack ?? () => Navigator.maybePop(context)) : null,
        icon: const Icon(Icons.arrow_back),
      ),
      actions: actions,
    ),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: children,
            ),
          ),
          if (footer != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: RobotColors.of(context).line),
                ),
              ),
              child: footer,
            ),
        ],
      ),
    ),
  );
}

class RobotSection extends StatelessWidget {
  const RobotSection(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text.toUpperCase(),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: RobotColors.of(context).muted,
          letterSpacing: 1,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

class RobotGroup extends StatelessWidget {
  const RobotGroup({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Divider(),
            ),
          children[i],
        ],
      ],
    ),
  );
}

class RobotNav extends StatelessWidget {
  const RobotNav({
    super.key,
    required this.title,
    this.subtitle,
    required this.icon,
    this.onTap,
    this.danger = false,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final IconData icon;
  final VoidCallback? onTap;
  final bool danger;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    final c = RobotColors.of(context);
    return ListTile(
      minVerticalPadding: 12,
      leading: Icon(icon, color: danger ? c.error : c.muted),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: danger ? c.error : c.ink,
        ),
      ),
      subtitle:
          subtitle == null
              ? null
              : Text(subtitle!, style: TextStyle(color: c.muted)),
      trailing:
          trailing ?? (onTap == null ? null : const Icon(Icons.chevron_right)),
      onTap: onTap,
    );
  }
}

class RobotNotice extends StatelessWidget {
  const RobotNotice(
    this.title,
    this.message, {
    super.key,
    this.icon = Icons.shield_outlined,
    this.error = false,
  });
  final String title, message;
  final IconData icon;
  final bool error;
  @override
  Widget build(BuildContext context) {
    final c = RobotColors.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.raised,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: error ? c.error : c.accent, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(message, style: TextStyle(color: c.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class RobotEmpty extends StatelessWidget {
  const RobotEmpty({
    super.key,
    required this.title,
    required this.message,
    this.icon = Icons.chat_bubble_outline,
    this.action,
  });
  final String title, message;
  final IconData icon;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final c = RobotColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: c.raised,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: c.line),
            ),
            child: Icon(icon, size: 32, color: c.secondary),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: c.muted),
          ),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}

class RobotMark extends StatelessWidget {
  const RobotMark({super.key, this.size = 42});
  final double size;
  @override
  Widget build(BuildContext context) {
    final c = RobotColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.raised,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(size * .32),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 2; i++)
            Container(
              width: size * .12,
              height: size * .30,
              margin: EdgeInsets.symmetric(horizontal: size * .07),
              decoration: BoxDecoration(
                color: c.accent,
                borderRadius: BorderRadius.circular(6),
              ),
            ),
        ],
      ),
    );
  }
}

Future<T?> robotPush<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));
