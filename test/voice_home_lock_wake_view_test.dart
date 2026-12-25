import 'dart:io';
import 'dart:ui' as ui;

import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:ai_assistant/widgets/voice_home_view.dart';
import 'package:ai_assistant/widgets/signal_face.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _tray = Key('voice-home-tray');
const _out = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_DIR');
const _font = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_FONT');
const _icons = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_ICONS');
const _family = 'RobotAILockWakeEvidence';

Widget _harness({
  VoidCallback? arm,
  VoidCallback? stop,
  String? status,
  bool foreground = true,
  double scale = 2,
  String? fontFamily,
  bool tray = false,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: ThemeData.dark().copyWith(
    textTheme: ThemeData.dark().textTheme.apply(fontFamily: fontFamily),
  ),
  builder:
      (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
        ),
        child: child!,
      ),
  home: VoiceHomeView(
    phase: VoiceHomePhase.standby,
    trayVisible: tray,
    caption: null,
    onArmWake: foreground ? () {} : null,
    onArmLockWake: arm,
    onStopLockWake: stop,
    lockWakeStatus: status,
    onFaceTap: () {},
    onBackgroundTap: () {},
    onMessages: () {},
    onSettings: () {},
    onSetup: () {},
    onManualSetup: () {},
    onAuthorizeMicrophone: () {},
  ),
);

void _size(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tap(WidgetTester tester, Key key) async {
  final action = find.byKey(key);
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  expect(action.hitTestable(), findsOneWidget);
  await tester.tap(action);
  await tester.pumpAndSettle();
}

Future<void> _loadFont(String family, String path) async {
  final bytes = await File(path).readAsBytes();
  await (FontLoader(family)
    ..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

void main() {
  testWidgets('recognizing does not claim LLM thinking before STT', (
    tester,
  ) async {
    _size(tester, const Size(390, 844));
    await tester.pumpWidget(_harness(status: 'Đang nhận diện câu hỏi…'));
    expect(find.text('Đang nhận diện'), findsOneWidget);
    expect(find.text('Đang nghĩ'), findsNothing);
    await tester.pumpWidget(_harness(status: 'Đang đợi phản hồi…'));
    expect(find.text('Đang nghĩ'), findsOneWidget);
  });
  testWidgets('keyword capture stays off until explicit primary action', (
    tester,
  ) async {
    _size(tester, const Size(320, 720));
    var arms = 0;
    await tester.pumpWidget(_harness(arm: () => arms++));
    expect(find.byKey(_tray), findsNothing);
    expect(arms, 0);
    await tester.pumpWidget(_harness(arm: () => arms++, tray: true));
    expect(arms, 0);
    await _tap(tester, const Key('voice-home-keyword'));
    expect(arms, 1);
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'active lock status has mic indicator, no false-off claim, and stop',
    (tester) async {
      _size(tester, const Size(320, 720));
      var stops = 0;
      for (final status in [
        'Đang bật Hey Robot…',
        'Đang chờ “Hey Robot”',
        'Nói câu hỏi sau tiếng báo',
        'Đang nhận diện câu hỏi…',
        'Đang đợi phản hồi…',
        'Robot đang trả lời',
        'Mời bạn nói tiếp',
        'Chưa xác nhận đã dừng',
      ]) {
        await tester.pumpWidget(
          _harness(status: status, stop: () => stops++, tray: true),
        );
        expect(find.text('Mic đã tắt.'), findsNothing);
        expect(find.byKey(const Key('voice-home-mic-state')), findsOneWidget);
        await _tap(tester, const Key('voice-home-stop'));
        expect(tester.takeException(), isNull);
      }
      expect(stops, 8);
      expect(
        tester.widget<SignalFace>(find.byType(SignalFace)).mood,
        SignalFaceMood.error,
      );
      expect(find.text('Chưa xác nhận microphone đã dừng'), findsOneWidget);
    },
  );
  testWidgets('unsupported host never claims a native wake session', (
    tester,
  ) async {
    await tester.pumpWidget(_harness());
    expect(find.byKey(_tray), findsNothing);
    expect(find.text('Mic đã tắt.'), findsOneWidget);
  });
  testWidgets(
    'capture Flutter lock-state projection, not Android notification evidence',
    (tester) async {
      _size(tester, const Size(390, 844));
      await tester.runAsync(() async {
        await _loadFont(_family, _font);
        await _loadFont('MaterialIcons', _icons);
      });
      for (final status in [
        'Đang chờ “Hey Robot”',
        'Mời bạn nói tiếp',
        'Robot đang trả lời',
      ]) {
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: _harness(
              status: status,
              tray: true,
              fontFamily: _family,
              scale: 1,
            ),
          ),
        );
        await tester.pump();
        final render =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage();
          final data =
              (await image.toByteData(format: ui.ImageByteFormat.png))!;
          await File(
            '$_out/lock-projection-${status.hashCode}.png',
          ).writeAsBytes(data.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox());
    },
    skip: _out.isEmpty || _font.isEmpty || _icons.isEmpty,
  );
}
