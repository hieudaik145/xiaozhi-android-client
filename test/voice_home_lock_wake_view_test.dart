import 'dart:io';
import 'dart:ui' as ui;

import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:ai_assistant/widgets/voice_home_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _offer = Key('voice-home-lock-wake-offer');
const _confirm = Key('voice-home-lock-wake-confirm');
const _cancel = Key('voice-home-lock-wake-cancel');
const _stop = Key('voice-home-lock-wake-stop');
const _foregroundOffer = Key('voice-home-wake-offer');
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
  testWidgets(
    'lock wake is opt-in; viewing or canceling consent does not arm',
    (tester) async {
      _size(tester, const Size(320, 720));
      var arms = 0;
      await tester.pumpWidget(_harness(arm: () => arms++));
      expect(find.byKey(_stop), findsNothing);
      expect(find.byKey(_tray), findsNothing);
      expect(find.byKey(_foregroundOffer), findsOneWidget);
      expect(arms, 0);
      await _tap(tester, _offer);
      final disclosure = find.textContaining('mic vẫn hoạt động khi khóa màn');
      expect(disclosure, findsOneWidget);
      expect(find.textContaining('chờ tiếng bíp rồi'), findsOneWidget);
      expect(find.textContaining('Android dừng dịch vụ'), findsOneWidget);
      expect(find.byKey(_foregroundOffer), findsNothing);
      expect(arms, 0);
      await _tap(tester, _cancel);
      expect(find.byKey(_confirm), findsNothing);
      expect(arms, 0);
      await _tap(tester, _offer);
      await _tap(tester, _confirm);
      expect(arms, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('active status stays truthful with direct stop at 320dp 200%', (
    tester,
  ) async {
    _size(tester, const Size(320, 720));
    var stops = 0;
    for (final status in [
      'Đang bật Hey Robot…',
      'Đang chờ “Hey Robot”',
      'Nói yêu cầu sau tiếng bíp',
      'Đang đợi phản hồi',
      'Đang trả lời',
      'Chưa xác nhận đã dừng',
    ]) {
      await tester.pumpWidget(
        _harness(status: status, arm: () {}, stop: () => stops++),
      );
      expect(find.text(status), findsOneWidget);
      expect(find.text('Không thu âm'), findsNothing);
      expect(find.byKey(_offer), findsNothing);
      expect(find.byKey(_foregroundOffer), findsNothing);
      expect(find.byKey(_tray), findsNothing);
      expect(find.byKey(_stop).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(_stop));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    expect(stops, 6);
  });

  testWidgets('legacy/iOS host does not show the experiment', (tester) async {
    await tester.pumpWidget(_harness());
    expect(find.byKey(_foregroundOffer), findsOneWidget);
    expect(find.byKey(_offer), findsNothing);
    expect(find.byKey(_stop), findsNothing);
  });

  testWidgets(
    'capture Flutter lock wake screens (synthetic states only)',
    (tester) async {
      _size(tester, const Size(390, 844));
      await tester.runAsync(() async {
        await _loadFont(_family, _font);
        await _loadFont('MaterialIcons', _icons);
      });
      final key = GlobalKey();
      Future<void> mount([String? status]) async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: _harness(
              status: status,
              arm: () {},
              stop: () {},
              scale: 1,
              fontFamily: _family,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> capture(String file) async {
        expect(tester.takeException(), isNull);
        final render =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage();
          try {
            final png =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            await File('$_out/$file.png').writeAsBytes(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }

      await mount();
      await capture('lock-wake-01-rest');
      await _tap(tester, _offer);
      await capture('lock-wake-02-consent');
      await mount('Đang chờ “Hey Robot”');
      await capture('lock-wake-03-armed');
      await mount('Hãy nói yêu cầu');
      await capture('lock-wake-04-command');
      await mount('Đang trả lời');
      await capture('lock-wake-05-reply');
    },
    skip: _out.isEmpty || _font.isEmpty || _icons.isEmpty,
  );
}
