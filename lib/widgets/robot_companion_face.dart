import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'signal_face.dart';

/// The Home version of Signal Face. Its expressions reflect the supplied
/// phase, not a live audio meter or lip sync. Resting is always static.
class RobotCompanionFace extends StatefulWidget {
  const RobotCompanionFace({super.key, required this.mood});

  final SignalFaceMood mood;

  @override
  State<RobotCompanionFace> createState() => _RobotCompanionFaceState();
}

class _RobotCompanionFaceState extends State<RobotCompanionFace>
    with SingleTickerProviderStateMixin {
  late final AnimationController _transition = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 580),
    value: 1,
  );
  bool? _reduceMotion;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion != reduceMotion) {
      _reduceMotion = reduceMotion;
      _syncAnimation();
    }
  }

  @override
  void didUpdateWidget(RobotCompanionFace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mood != widget.mood) _syncAnimation();
  }

  void _syncAnimation() {
    _transition.stop();
    if (_reduceMotion == true ||
        (widget.mood != SignalFaceMood.listening &&
            widget.mood != SignalFaceMood.speaking)) {
      _transition.value = 1;
      return;
    }
    _transition.forward(from: 0);
  }

  @override
  void dispose() {
    _transition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: AspectRatio(
          aspectRatio: 380 / 306,
          child: CustomPaint(
            painter: _RobotCompanionPainter(widget.mood, _transition),
          ),
        ),
      ),
    );
  }
}

class _RobotCompanionPainter extends CustomPainter {
  _RobotCompanionPainter(this.mood, this.progress) : super(repaint: progress);

  final SignalFaceMood mood;
  final Animation<double> progress;

  static const _center = Offset(190, 152);
  static const _headRect = Rect.fromLTRB(36, 59, 344, 243);
  static const _visorRect = Rect.fromLTRB(52, 74, 329, 225);

  bool get _reply => mood == SignalFaceMood.speaking;
  bool get _open => mood == SignalFaceMood.listening;
  bool get _error => mood == SignalFaceMood.error;
  Color get _accent => switch (mood) {
    SignalFaceMood.listening ||
    SignalFaceMood.keyword => const Color(0xffa2e9ff),
    SignalFaceMood.speaking => const Color(0xffd9c6ff),
    SignalFaceMood.resting => const Color(0xff8eb1dc),
    SignalFaceMood.connecting => const Color(0xffadc4e6),
    SignalFaceMood.error => const Color(0xffffb0a1),
  };

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 380, size.height / 306);
    if (!scale.isFinite || scale <= 0) return;
    canvas
      ..save()
      ..translate(
        (size.width - 380 * scale) / 2,
        (size.height - 306 * scale) / 2,
      )
      ..scale(scale);
    _halo(canvas);
    _shell(canvas);
    _expression(canvas);
    canvas.restore();
  }

  void _halo(Canvas canvas) {
    final halo = Rect.fromCenter(center: _center, width: 376, height: 301);
    final hot =
        _reply
            ? const Color(0x6e66479f)
            : _open
            ? const Color(0x77406eab)
            : const Color(0x43334870);
    canvas.drawOval(
      halo,
      Paint()
        ..shader = RadialGradient(
          colors: [hot, const Color(0x1e21395d), const Color(0x00152140)],
          stops: const [0, .72, 1],
        ).createShader(halo),
    );
    final rim = _reply ? const Color(0xff9881d3) : const Color(0xff607da7);
    final orbit =
        Paint()
          ..color = rim.withValues(alpha: .46)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1;
    canvas.drawOval(
      Rect.fromCenter(center: _center, width: 314, height: 250),
      orbit,
    );
    canvas.drawOval(
      Rect.fromCenter(center: _center, width: 342, height: 272),
      orbit..color = rim.withValues(alpha: .34),
    );
    final outside = Rect.fromCenter(center: _center, width: 342, height: 272);
    orbit
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round
      ..color = _accent.withValues(alpha: .38);
    canvas.drawArc(outside, 3.32, .43, false, orbit);
    canvas.drawArc(outside, .44, .39, false, orbit);
  }

  void _shell(Canvas canvas) {
    final body =
        Path()
          ..moveTo(69, 77)
          ..cubicTo(99, 59, 282, 59, 312, 77)
          ..cubicTo(333, 90, 344, 116, 344, 150)
          ..cubicTo(344, 184, 333, 211, 312, 225)
          ..cubicTo(282, 243, 99, 243, 69, 225)
          ..cubicTo(48, 211, 36, 184, 36, 150)
          ..cubicTo(36, 116, 48, 90, 69, 77)
          ..close();
    canvas.drawPath(
      body.shift(const Offset(0, 5)),
      Paint()
        ..color = const Color(0x97091020)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6,
    );
    canvas.drawPath(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff51648a), Color(0xff253752), Color(0xff15223a)],
          stops: [0, .48, 1],
        ).createShader(_headRect),
    );
    canvas.drawPath(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.65
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xffaad7fd), Color(0xff52688e), Color(0xff716ba6)],
        ).createShader(_headRect),
    );
    final visor =
        Path()
          ..moveTo(75, 91)
          ..cubicTo(100, 74, 279, 74, 305, 91)
          ..cubicTo(322, 103, 329, 125, 329, 151)
          ..cubicTo(329, 177, 321, 198, 304, 209)
          ..cubicTo(277, 225, 104, 225, 77, 209)
          ..cubicTo(60, 198, 52, 178, 52, 151)
          ..cubicTo(52, 124, 59, 103, 75, 91)
          ..close();
    canvas.drawPath(
      visor,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xff090e1d), Color(0xff050915)],
        ).createShader(_visorRect),
    );
    final rim =
        Paint()
          ..color = const Color(0xff6482aa)
          ..strokeWidth = 1
          ..style = PaintingStyle.stroke;
    canvas.drawPath(visor, rim);
    final highlight =
        Path()
          ..moveTo(110, 94)
          ..quadraticBezierTo(189, 77, 271, 94);
    canvas.drawPath(
      highlight,
      rim
        ..color = const Color(0x734c6b98)
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    rim.color = const Color(0x57accdf8);
    canvas.drawLine(const Offset(50, 149), const Offset(43, 150), rim);
    canvas.drawLine(const Offset(330, 149), const Offset(337, 150), rim);
    canvas.drawLine(const Offset(179, 230), const Offset(201, 230), rim);
  }

  void _expression(Canvas canvas) {
    final ink =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = _accent;
    if (_open) {
      // One small opening blink as the real listening phase starts.
      final blink =
          (1 - (progress.value - .28).abs() / .19).clamp(0.0, 1.0).toDouble();
      final height = 63.0 - 47.0 * blink;
      for (final center in [135.5, 243.5]) {
        final eye = Rect.fromCenter(
          center: Offset(center, 142.5),
          width: 63,
          height: height,
        );
        final shape = RRect.fromRectAndRadius(eye, const Radius.circular(26));
        canvas.drawRRect(
          shape,
          Paint()
            ..color = const Color(0xab4a9aff)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        );
        canvas.drawRRect(
          shape,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xffe1fbff), Color(0xff96edff), Color(0xff58aaff)],
            ).createShader(eye),
        );
        if (height > 37) {
          final glint =
              Path()
                ..moveTo(center - 16, eye.top + 16)
                ..quadraticBezierTo(
                  center - 14,
                  eye.top + 10,
                  center - 6,
                  eye.top + 9,
                );
          canvas.drawPath(
            glint,
            ink
              ..color = const Color(0xcdffffff)
              ..strokeWidth = 3,
          );
        }
      }
      canvas.drawPath(
        Path()
          ..moveTo(179, 185)
          ..quadraticBezierTo(190, 198, 201, 185),
        ink
          ..strokeWidth = 3
          ..color = const Color(0xff94d9fa),
      );
      return;
    }
    if (_reply) {
      final eyes =
          Path()
            ..moveTo(111, 155)
            ..quadraticBezierTo(136, 116, 160, 155)
            ..moveTo(219, 155)
            ..quadraticBezierTo(244, 116, 268, 155);
      canvas.drawPath(
        eyes,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 12
          ..color = const Color(0x98b38dfd)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawPath(eyes, ink..strokeWidth = 10);
      final height = 10.0 + 18.0 * Curves.easeOut.transform(progress.value);
      final mouth = Rect.fromCenter(
        center: const Offset(190, 185),
        width: 38,
        height: height,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(mouth, const Radius.circular(14)),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xfffaeeff), Color(0xffb38dfd)],
          ).createShader(mouth),
      );
      return;
    }

    final eyes =
        Path()
          ..moveTo(116, 147)
          ..quadraticBezierTo(135, _error ? 136 : 163, 154, 147)
          ..moveTo(223, 147)
          ..quadraticBezierTo(242, _error ? 136 : 163, 261, 147);
    canvas.drawPath(eyes, ink..strokeWidth = 5.5);
    canvas.drawLine(
      const Offset(183, 181),
      const Offset(197, 181),
      ink
        ..strokeWidth = 2.6
        ..color = _accent.withValues(alpha: .66),
    );
  }

  @override
  bool shouldRepaint(_RobotCompanionPainter oldDelegate) =>
      oldDelegate.mood != mood || oldDelegate.progress != progress;
}
