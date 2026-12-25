import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The first Flutter frame continues Android's native Signal launch artwork.
class RobotAiBootView extends StatelessWidget {
  const RobotAiBootView({super.key});

  static const background = Color(0xff0a0e1a);

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: background,
        systemNavigationBarContrastEnforced: false,
      ),
      child: ColoredBox(
        key: const Key('robotai-boot-view'),
        color: background,
        child: Center(
          child: Semantics(
            label: 'Đang mở RobotAI',
            excludeSemantics: true,
            liveRegion: true,
            child: DefaultTextStyle.merge(
              style: Theme.of(context).textTheme.bodyMedium!,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 152,
                    child: CustomPaint(
                      key: Key('robotai-boot-mark'),
                      painter: _SignalLaunchMark(),
                    ),
                  ),
                  Text(
                    'RobotAI',
                    style: TextStyle(
                      color: Color(0xfff5f7ff),
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Đang mở trợ lý của bạn…',
                    style: TextStyle(color: Color(0xffaebad1), fontSize: 14),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SignalLaunchMark extends CustomPainter {
  const _SignalLaunchMark();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Native vector drawables use the same 108-unit canonical geometry.
    const artSize = 108.0;
    final scale = size.shortestSide / artSize;
    final drawnSize = artSize * scale;
    canvas.save();
    canvas.translate(
      (size.width - drawnSize) / 2,
      (size.height - drawnSize) / 2,
    );
    canvas.scale(scale);
    final visor = RRect.fromRectAndRadius(
      const Rect.fromLTWH(27, 37, 54, 34),
      const Radius.circular(15),
    );
    canvas.drawRRect(visor, Paint()..color = const Color(0xff142339));
    canvas.drawRRect(
      visor,
      Paint()
        ..color = const Color(0xff528a9d)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );
    final eye = Paint()..color = const Color(0xff91f3f5);
    for (final x in const [41.0, 61.0]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, 47, 6, 14),
          const Radius.circular(3),
        ),
        eye,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SignalLaunchMark oldDelegate) => false;
}
