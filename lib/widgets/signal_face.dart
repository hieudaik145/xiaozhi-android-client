import 'dart:math' as math;

import 'package:flutter/material.dart';

enum SignalFaceMood { keyword, listening, speaking, resting, connecting, error }

/// Decorative expression for the call phase. It never reads microphone levels
/// or audio content; mouth movement is illustrative, not lip sync.
class SignalFace extends StatefulWidget {
  const SignalFace({super.key, required this.mood});

  final SignalFaceMood mood;

  @override
  State<SignalFace> createState() => _SignalFaceState();
}

class _SignalFaceState extends State<SignalFace>
    with SingleTickerProviderStateMixin {
  late final AnimationController _phase = AnimationController(vsync: this);
  bool _reducedMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    _syncAnimation();
  }

  @override
  void didUpdateWidget(SignalFace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mood != widget.mood) _syncAnimation();
  }

  void _syncAnimation() {
    _phase.stop();
    _phase.value =
        _reducedMotion && widget.mood == SignalFaceMood.speaking ? .25 : 0;
    if (_reducedMotion) return;
    final period = switch (widget.mood) {
      SignalFaceMood.listening => const Duration(milliseconds: 4600),
      SignalFaceMood.speaking => const Duration(milliseconds: 1750),
      SignalFaceMood.connecting => const Duration(milliseconds: 3400),
      SignalFaceMood.keyword ||
      SignalFaceMood.resting ||
      SignalFaceMood.error => null,
    };
    if (period != null) _phase.repeat(period: period);
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    // The surrounding call screen announces the real phase once.
    child: RepaintBoundary(
      child: AspectRatio(
        aspectRatio: 320 / 290,
        child: CustomPaint(painter: _SignalFacePainter(widget.mood, _phase)),
      ),
    ),
  );
}

class _SignalFacePainter extends CustomPainter {
  _SignalFacePainter(this.mood, this.phase) : super(repaint: phase);

  final SignalFaceMood mood;
  final Animation<double> phase;

  Color get _accent => switch (mood) {
    SignalFaceMood.keyword => const Color(0xff90c7fa),
    SignalFaceMood.listening => const Color(0xff90f6e7),
    SignalFaceMood.speaking => const Color(0xffd2bbff),
    SignalFaceMood.resting => const Color(0xffffda9f),
    SignalFaceMood.connecting => const Color(0xff8ca6e1),
    SignalFaceMood.error => const Color(0xffffad9f),
  };

  static const _center = Offset(160, 149);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 320, size.height / 290);
    if (!scale.isFinite || scale <= 0) return;
    canvas.save();
    canvas.translate(
      (size.width - scale * 320) / 2,
      (size.height - scale * 290) / 2,
    );
    canvas.scale(scale);

    final accent = _accent;
    final backdrop = Rect.fromCircle(center: _center, radius: 142);
    canvas.drawCircle(
      _center,
      142,
      Paint()
        ..shader = RadialGradient(
          colors: switch (mood) {
            SignalFaceMood.listening => const [
              Color(0xff182745),
              Color(0xff0c1426),
              Color(0x000a0e1a),
            ],
            SignalFaceMood.speaking => const [
              Color(0xff251d47),
              Color(0xff151530),
              Color(0x000a0e1a),
            ],
            _ => [
              accent.withValues(alpha: .13),
              accent.withValues(alpha: .04),
              accent.withValues(alpha: 0),
            ],
          },
        ).createShader(backdrop),
    );
    _paintOrbits(canvas, accent);
    _paintVisor(canvas, accent);
    _paintExpression(canvas, accent);
    canvas.restore();
  }

  void _paintOrbits(Canvas canvas, Color accent) {
    for (final (rx, ry, alpha) in [(130.0, 99.0, .13), (142.0, 111.0, .10)]) {
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(160, 146),
          width: rx * 2,
          height: ry * 2,
        ),
        Paint()
          ..color = accent.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
    final rim =
        Paint()
          ..color = accent.withValues(alpha: .28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.15
          ..strokeCap = StrokeCap.round;
    final sweep = mood == SignalFaceMood.connecting ? phase.value * .36 : 0.0;
    canvas.drawArc(
      Rect.fromCenter(center: const Offset(160, 146), width: 260, height: 198),
      3.72 + sweep,
      .50,
      false,
      rim,
    );
    canvas.drawArc(
      Rect.fromCenter(center: const Offset(160, 146), width: 260, height: 198),
      .41 + sweep,
      .44,
      false,
      rim,
    );
  }

  void _paintVisor(Canvas canvas, Color accent) {
    const body = Rect.fromLTWH(42, 72, 236, 144);
    final visor = RRect.fromRectAndRadius(body, const Radius.circular(63));
    canvas.drawRRect(
      visor,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff101828), Color(0xff0c1324), Color(0xff0a0e1a)],
        ).createShader(body),
    );
    canvas.drawRRect(
      visor,
      Paint()
        ..style = PaintingStyle.stroke
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff8ee8fa), Color(0xff526997), Color(0xff8b64db)],
        ).createShader(body)
        ..strokeWidth = 1.4,
    );
    final window = RRect.fromRectAndRadius(
      body.deflate(8),
      const Radius.circular(54),
    );
    canvas.drawRRect(window, Paint()..color = const Color(0xff0a0e1a));
    canvas.drawRRect(
      window,
      Paint()
        ..color = accent.withValues(alpha: .12)
        ..style = PaintingStyle.stroke,
    );
    final trim =
        Paint()
          ..color = accent.withValues(alpha: .24)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(141, 84)
        ..quadraticBezierTo(160, 80, 179, 84),
      trim,
    );
    canvas.drawLine(const Offset(54, 138), const Offset(54, 151), trim);
    canvas.drawLine(const Offset(266, 138), const Offset(266, 151), trim);
  }

  void _paintExpression(Canvas canvas, Color accent) {
    final t = phase.value;
    final blink =
        mood == SignalFaceMood.listening
            ? math.max(0.0, 1 - ((t - .73).abs() / .025))
            : 0.0;
    final eyeHeight = switch (mood) {
      SignalFaceMood.keyword => 25.0,
      SignalFaceMood.listening => 30.0 - 26 * blink,
      SignalFaceMood.speaking => 23.0,
      SignalFaceMood.resting => 7.0,
      SignalFaceMood.connecting => 10.0,
      SignalFaceMood.error => 10.0,
    };
    final eyeWidth = switch (mood) {
      SignalFaceMood.keyword ||
      SignalFaceMood.listening ||
      SignalFaceMood.speaking => 18.0,
      _ => 20.0,
    };
    final eyeAlpha = switch (mood) {
      SignalFaceMood.connecting => .60 + .19 * math.sin(t * math.pi * 2),
      SignalFaceMood.error => .75,
      _ => 1.0,
    };
    final ink = Paint()..color = accent.withValues(alpha: eyeAlpha);
    final aura =
        Paint()
          ..color = accent.withValues(alpha: .34)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    for (final x in [115.0, 205.0]) {
      if (mood == SignalFaceMood.speaking) {
        final arc =
            Path()
              ..moveTo(x - 9, 137)
              ..quadraticBezierTo(x, 117, x + 9, 137);
        canvas.drawPath(
          arc,
          Paint()
            ..color = accent
            ..strokeWidth = 6
            ..strokeCap = StrokeCap.round
            ..style = PaintingStyle.stroke,
        );
        continue;
      }
      final eye = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x, 133),
          width: eyeWidth,
          height: eyeHeight,
        ),
        const Radius.circular(9),
      );
      canvas.drawRRect(eye, aura);
      canvas.drawRRect(eye, ink);
    }

    if (mood == SignalFaceMood.error) {
      final brow =
          Paint()
            ..color = accent.withValues(alpha: .58)
            ..strokeWidth = 2
            ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(104, 120), const Offset(124, 115), brow);
      canvas.drawLine(const Offset(196, 115), const Offset(216, 120), brow);
    }

    switch (mood) {
      case SignalFaceMood.speaking:
        final height =
            10 + 19 * math.pow(math.sin(t * math.pi * 2), 2).toDouble();
        final mouth = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: const Offset(160, 165.5),
            width: 32 - (29 - height) * .25,
            height: height,
          ),
          const Radius.circular(8),
        );
        canvas.drawRRect(mouth, aura);
        canvas.drawRRect(mouth, ink);
      case SignalFaceMood.keyword:
      case SignalFaceMood.listening:
        final smile =
            Path()
              ..moveTo(151, 168)
              ..quadraticBezierTo(160, 177, 169, 168);
        canvas.drawPath(
          smile,
          ink
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke,
        );
      case SignalFaceMood.resting:
      case SignalFaceMood.connecting:
      case SignalFaceMood.error:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(151, 168, 18, 2),
            const Radius.circular(2),
          ),
          ink,
        );
    }
  }

  @override
  bool shouldRepaint(_SignalFacePainter oldDelegate) =>
      oldDelegate.mood != mood || oldDelegate.phase != phase;
}
