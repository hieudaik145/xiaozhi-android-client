import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:ai_assistant/widgets/robotai_boot_view.dart';
import 'package:ai_assistant/widgets/voice_home_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Signal boot is centered, static, and not interactive', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();

    var activations = 0;
    void activate() => activations++;
    Future<void> show(VoiceHomePhase phase) => tester.pumpWidget(
      MaterialApp(
        home: VoiceHomeView(
          phase: phase,
          trayVisible: false,
          caption: null,
          onFaceTap: activate,
          onBackgroundTap: activate,
          onMessages: activate,
          onSettings: activate,
          onSetup: activate,
          onManualSetup: activate,
          onAuthorizeMicrophone: activate,
        ),
      ),
    );

    await show(VoiceHomePhase.loading);
    final background = find.byKey(const Key('robotai-boot-view'));
    final mark = find.byKey(const Key('robotai-boot-mark'));
    expect(
      tester.widget<ColoredBox>(background).color,
      RobotAiBootView.background,
    );
    expect(tester.getSize(background), const Size(320, 568));
    expect(tester.getCenter(mark).dx, tester.getCenter(background).dx);
    expect(
      tester.getCenter(mark).dy,
      lessThan(tester.getCenter(background).dy),
    );
    try {
      expect(find.bySemanticsLabel('Đang mở RobotAI'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
    expect(find.text('RobotAI'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byKey(const Key('voice-home-face')), findsNothing);
    await tester.tap(mark, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(activations, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await show(VoiceHomePhase.standby);
    expect(background, findsNothing);
    expect(find.byKey(const Key('voice-home-face')), findsOneWidget);
  });
}
