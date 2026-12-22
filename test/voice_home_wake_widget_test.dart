import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/screens/home_screen.dart';
import 'package:ai_assistant/screens/voice_home_screen.dart';
import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/widgets/voice_home_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

const _offer = Key('voice-home-wake-offer');
const _confirm = Key('voice-home-wake-confirm');
const _cancel = Key('voice-home-wake-cancel');
const _stop = Key('voice-home-wake-stop');
const _tray = Key('voice-home-tray');
const _out = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_DIR');
const _font = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_FONT');
const _icons = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_ICONS');
const _family = 'RobotAIWakeEvidence';

class _Harness extends StatefulWidget {
  const _Harness({
    required this.phase,
    this.supported = true,
    this.armed = false,
    this.scale = 1,
    this.fontFamily,
    this.onArm,
    this.onStop,
  });

  final VoiceHomePhase phase;
  final bool supported;
  final bool armed;
  final double scale;
  final String? fontFamily;
  final VoidCallback? onArm;
  final VoidCallback? onStop;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  var tray = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(
      textTheme: ThemeData.dark().textTheme.apply(
        fontFamily: widget.fontFamily,
      ),
    ),
    builder:
        (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(widget.scale),
            disableAnimations: true,
          ),
          child: child!,
        ),
    home: VoiceHomeView(
      phase: widget.phase,
      wakeActive: widget.armed,
      onArmWake: widget.supported ? widget.onArm ?? () {} : null,
      onStopWake: widget.supported ? widget.onStop ?? () {} : null,
      trayVisible: tray,
      caption:
          widget.phase == VoiceHomePhase.wakeProcessing
              ? const XiaozhiVoiceCaption(
                XiaozhiCaptionSpeaker.user,
                'Hôm nay trời thế nào?',
              )
              : null,
      onFaceTap: () => setState(() => tray = !tray),
      onBackgroundTap: () => setState(() => tray = !tray),
      onMessages: () {},
      onSettings: () {},
      onSetup: () {},
      onManualSetup: () {},
      onAuthorizeMicrophone: () {},
    ),
  );
}

void _size(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tap(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 160));
}

Future<void> _loadFont(String name, String path) async {
  final bytes = await File(path).readAsBytes();
  await (FontLoader(name)
    ..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

class _EntryWakePort implements HomeWakePort {
  int arms = 0;
  int stops = 0;
  void Function(VoiceHomePhase)? phase;

  @override
  Future<void> arm(void Function(VoiceHomePhase) onPhase) async {
    arms++;
    phase = onPhase;
    onPhase(VoiceHomePhase.wakeStandby);
  }

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> connect() async => throw StateError('Standby must not connect');

  @override
  Future<void> start() async => throw StateError('Use the local wake port');

  @override
  void addListener(XiaozhiServiceListener listener) {}

  @override
  void removeListener(XiaozhiServiceListener listener) {}
}

void main() {
  testWidgets('mounted Home confirms, arms, stops, and never wakes on resume', (
    tester,
  ) async {
    _size(tester, const Size(390, 844));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    const profile = 'synthetic-wake-profile';
    SharedPreferences.setMockInitialValues({
      'xiaozhiConfigs': [
        jsonEncode({
          'id': profile,
          'name': 'Hồ sơ mô phỏng',
          'websocketUrl': 'wss://wake-example.invalid/xiaozhi/',
          'macAddress': '02:00:00:00:00:03',
        }),
      ],
      VoiceHomeScreen.profileKey: profile,
    });
    final prefs = await SharedPreferences.getInstance();
    final configs = ConfigProvider(credentials: MemoryCredentials());
    final conversations = ConversationProvider();
    final theme = ThemeProvider();
    await configs.initialized;
    await conversations.initialized;
    final ports = <_EntryWakePort>[];
    var permission = PermissionStatus.granted;
    var permissionRequests = 0;
    final controller = VoiceHomeController(
      createPort: (_) => throw StateError('Unrequested server port'),
      createWakePort: (_) {
        final port = _EntryWakePort();
        ports.add(port);
        return port;
      },
      micPermissionStatus: () async => permission,
      requestMicPermission: () async {
        permissionRequests++;
        return permission;
      },
      persistAutoListen: (_) async {},
    );
    addTearDown(controller.dispose);
    addTearDown(configs.dispose);
    addTearDown(conversations.dispose);
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: configs),
          ChangeNotifierProvider.value(value: conversations),
          ChangeNotifierProvider.value(value: theme),
        ],
        child: MaterialApp(
          home: VoiceHomeScreen(controller: controller, preferences: prefs),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(controller.phase, VoiceHomePhase.standby);
    expect(ports, isEmpty);
    expect(permissionRequests, 0);
    await _tap(tester, _offer);
    expect(ports, isEmpty);
    await _tap(tester, _confirm);
    expect(ports.single.arms, 1);
    expect(controller.phase, VoiceHomePhase.wakeStandby);
    final stop = tester.widget<TextButton>(find.byKey(_stop));
    stop.focusNode!.requestFocus();
    await tester.pump();
    expect(stop.focusNode!.hasFocus, isTrue);
    await _tap(tester, _stop);
    expect(
      tester.widget<OutlinedButton>(find.byKey(_offer)).focusNode!.hasFocus,
      isTrue,
    );
    expect(ports.single.stops, 1);
    expect(controller.phase, VoiceHomePhase.standby);

    // A permission check denied at confirm must not instantiate any port.
    permission = PermissionStatus.denied;
    await _tap(tester, _offer);
    await _tap(tester, _confirm);
    expect(controller.phase, VoiceHomePhase.permissionRequired);
    expect(ports, hasLength(1));
    expect(permissionRequests, 0);
    permission = PermissionStatus.granted;
    await _tap(tester, const Key('voice-home-primary-setup'));
    expect(permissionRequests, 1);
    expect(controller.phase, VoiceHomePhase.standby);
    expect(ports, hasLength(1));

    await _tap(tester, _offer);
    await _tap(tester, _confirm);
    final backgroundPort = ports.last;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(backgroundPort.stops, 1);
    expect(ports, hasLength(2));
    expect(controller.phase, VoiceHomePhase.standby);

    await _tap(tester, _offer);
    await _tap(tester, _confirm);
    final routePort = ports.last;
    await _tap(tester, const Key('voice-home-face'));
    await _tap(tester, const Key('voice-home-messages'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(routePort.stops, 1);
    expect(ports, hasLength(3));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.phase, VoiceHomePhase.standby);
    expect(ports, hasLength(3));
    expect(find.byKey(_tray), findsNothing);

    // A late callback from any retired port must not show standby-on.
    routePort.phase?.call(VoiceHomePhase.wakeStandby);
    await tester.pump();
    expect(controller.phase, VoiceHomePhase.standby);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('wake off by default; disclosure alone cannot start mic', (
    tester,
  ) async {
    _size(tester, const Size(320, 720));
    var arms = 0;
    await tester.pumpWidget(
      _Harness(phase: VoiceHomePhase.standby, scale: 2, onArm: () => arms++),
    );

    expect(arms, 0);
    expect(find.byKey(_tray), findsNothing);
    expect(find.byKey(_stop), findsNothing);
    expect(find.byKey(_confirm), findsNothing);
    await _tap(tester, _offer);
    expect(arms, 0);
    expect(find.textContaining('chưa gửi lên máy chủ'), findsOneWidget);
    expect(find.textContaining('tiếng TV hoặc người bên cạnh'), findsOneWidget);

    await _tap(tester, _cancel);
    expect(arms, 0);
    expect(find.byKey(_confirm), findsNothing);
    await _tap(tester, _offer);
    await _tap(tester, _confirm);
    expect(arms, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tắt mic remains a visible one-tap action in every wake phase', (
    tester,
  ) async {
    _size(tester, const Size(320, 720));
    var stops = 0;
    for (final phase in [
      VoiceHomePhase.wakeStarting,
      VoiceHomePhase.wakeStandby,
      VoiceHomePhase.connecting,
      VoiceHomePhase.listening,
      VoiceHomePhase.wakeProcessing,
      VoiceHomePhase.replying,
      VoiceHomePhase.wakeReturning,
    ]) {
      await tester.pumpWidget(
        _Harness(phase: phase, scale: 2, armed: true, onStop: () => stops++),
      );
      expect(find.byKey(_tray), findsNothing);
      expect(find.byKey(_offer), findsNothing);
      expect(find.byKey(_stop).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(_stop));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    expect(stops, 7);
  });

  testWidgets('legacy/iOS host does not show a wake action', (tester) async {
    await tester.pumpWidget(
      const _Harness(phase: VoiceHomePhase.standby, supported: false),
    );
    expect(find.byKey(_offer), findsNothing);
    expect(find.byKey(_stop), findsNothing);
  });

  testWidgets(
    'capture Flutter Home wake evidence without mic or server',
    (tester) async {
      _size(tester, const Size(390, 844));
      await tester.runAsync(() async {
        await _loadFont(_family, _font);
        await _loadFont('MaterialIcons', _icons);
      });
      final boundary = GlobalKey();
      Future<void> mount(VoiceHomePhase phase, {bool armed = false}) async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: _Harness(phase: phase, armed: armed, fontFamily: _family),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }

      Future<void> capture(String fileName) async {
        expect(tester.takeException(), isNull);
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          try {
            final png =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            await File('$_out/$fileName.png').writeAsBytes(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }

      await mount(VoiceHomePhase.standby);
      await capture('wake-01-rest');
      await _tap(tester, _offer);
      await capture('wake-02-consent');
      await mount(VoiceHomePhase.wakeStandby, armed: true);
      await capture('wake-03-local-standby');
      await mount(VoiceHomePhase.connecting, armed: true);
      await capture('wake-04-connecting');
      await mount(VoiceHomePhase.replying, armed: true);
      await capture('wake-05-replying');
      await mount(VoiceHomePhase.wakeProcessing, armed: true);
      expect(find.text('Hôm nay trời thế nào?'), findsOneWidget);
      await capture('wake-06-processing');
    },
    skip: _out.isEmpty || _font.isEmpty || _icons.isEmpty,
  );
}
