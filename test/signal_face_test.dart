import 'package:ai_assistant/widgets/signal_face.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _face(SignalFaceMood mood, {required bool reducedMotion}) => MediaQuery(
  data: MediaQueryData(disableAnimations: reducedMotion),
  child: Center(
    child: SizedBox(
      width: 220,
      child: SignalFace(key: const ValueKey('call-face'), mood: mood),
    ),
  ),
);

void main() {
  testWidgets('phase expression is sized and stable with reduced motion', (
    tester,
  ) async {
    for (final mood in SignalFaceMood.values) {
      await tester.pumpWidget(_face(mood, reducedMotion: true));
      await tester.pumpAndSettle();
      final size = tester.getSize(find.byType(SignalFace));
      expect(size.width, 220);
      expect(size.height, closeTo(220 / (320 / 290), .01));
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'speaking motion stops when the accessibility preference changes',
    (tester) async {
      await tester.pumpWidget(
        _face(SignalFaceMood.speaking, reducedMotion: false),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await tester.pumpWidget(
        _face(SignalFaceMood.speaking, reducedMotion: true),
      );
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
