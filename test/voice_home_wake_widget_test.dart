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

const _tray = Key('voice-home-tray');
const _out = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_DIR');
const _font = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_FONT');
const _icons = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_ICONS');
const _family = 'RobotAIWakeEvidence';

class _Harness extends StatefulWidget {
  const _Harness({
    super.key,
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
      keywordEnabled: false,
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

Future<void> _primary(WidgetTester tester) async {
  final active =
      tester.widget<VoiceHomeView>(find.byType(VoiceHomeView)).active;
  if (active) {
    if (find.byKey(_tray).evaluate().isEmpty)
      await _tap(tester, const Key('voice-home-controls'));
    await _tap(tester, const Key('voice-home-stop'));
  } else {
    await _tap(tester, const Key('voice-home-face'));
  }
}

void main() {
  testWidgets(
    'mounted Home explicitly arms, stops, and never wakes on resume',
    (tester) async {
      _size(tester, const Size(390, 844));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const profile = 'synthetic-wake-profile';
      SharedPreferences.setMockInitialValues({
        'robotai.voice.v2.start': 'touch',
        'xiaozhiConfigs': [
          jsonEncode({
            'id': profile,
            'name': 'Hồ sơ mô phỏng',
            'websocketUrl': 'wss://fixture.invalid/xiaozhi/',
            'macAddress': 'fixture',
          }),
        ],
        VoiceHomeScreen.profileKey: profile,
      });
      final prefs = await SharedPreferences.getInstance(),
          configs = ConfigProvider(credentials: MemoryCredentials()),
          conversations = ConversationProvider(),
          theme = ThemeProvider();
      await configs.initialized;
      await conversations.initialized;
      final ports = <_EntryWakePort>[];
      var permission = PermissionStatus.granted, requests = 0;
      final controller = VoiceHomeController(
        createPort: (_) => throw StateError('Unrequested server port'),
        createWakePort: (_) {
          final p = _EntryWakePort();
          ports.add(p);
          return p;
        },
        micPermissionStatus: () async => permission,
        requestMicPermission: () async {
          requests++;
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
            builder:
                (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(disableAnimations: true),
                  child: child!,
                ),
            home: VoiceHomeScreen(controller: controller, preferences: prefs),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(ports, isEmpty);
      expect(requests, 0);
      await _tap(tester, const Key('voice-home-controls'));
      expect(ports, isEmpty);
      await _tap(tester, const Key('voice-home-face'));
      expect(ports.single.arms, 1);
      expect(controller.phase, VoiceHomePhase.wakeStandby);
      if (find.byKey(_tray).evaluate().isEmpty)
        await _tap(tester, const Key('voice-home-controls'));
      final stopControl = tester.widget<OutlinedButton>(
        find.byKey(const Key('voice-home-stop')),
      );
      stopControl.focusNode!.requestFocus();
      await tester.pump();
      expect(stopControl.focusNode!.hasFocus, true);
      await _tap(tester, const Key('voice-home-stop'));
      await tester.pump();
      expect(
        tester
            .widget<InkWell>(find.byKey(const Key('voice-home-face')))
            .focusNode!
            .hasFocus,
        true,
      );
      expect(ports.single.stops, 1);
      expect(controller.phase, VoiceHomePhase.standby);
      permission = PermissionStatus.denied;
      await _primary(tester);
      expect(controller.phase, VoiceHomePhase.permissionRequired);
      expect(ports, hasLength(1));
      expect(requests, 0);
      permission = PermissionStatus.granted;
      await _tap(tester, const Key('voice-home-mic-permission'));
      expect(requests, 1);
      expect(controller.phase, VoiceHomePhase.standby);
      expect(ports, hasLength(1));
      await _primary(tester);
      final paused = ports.last;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(paused.stops, 1);
      expect(ports, hasLength(2));
      expect(controller.phase, VoiceHomePhase.standby);
      await _primary(tester);
      final retired = ports.last;
      if (find.byKey(_tray).evaluate().isEmpty)
        await _tap(tester, const Key('voice-home-controls'));
      await _tap(tester, const Key('voice-home-messages'));
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(retired.stops, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.phase, VoiceHomePhase.standby);
      expect(ports, hasLength(3));
      expect(find.byKey(_tray), findsNothing);
      retired.phase?.call(VoiceHomePhase.wakeStandby);
      await tester.pump();
      expect(controller.phase, VoiceHomePhase.standby);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('revealing and hiding controls never starts mic', (tester) async {
    _size(tester, const Size(320, 720));
    var arms = 0;
    await tester.pumpWidget(
      _Harness(phase: VoiceHomePhase.standby, scale: 2, onArm: () => arms++),
    );
    expect(arms, 0);
    expect(find.byKey(_tray), findsNothing);
    await tester.tapAt(const Offset(15, 25));
    await tester.pump();
    expect(arms, 0);
    await _tap(tester, const Key('voice-home-controls'));
    expect(arms, 0);
    expect(find.byKey(_tray), findsNothing);
    await _primary(tester);
    expect(arms, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'every active phase shows truthful mic state and stop after reveal',
    (tester) async {
      _size(tester, const Size(320, 720));
      var stops = 0;
      for (final phase in [
        VoiceHomePhase.wakeStarting,
        VoiceHomePhase.wakeStandby,
        VoiceHomePhase.connecting,
        VoiceHomePhase.listening,
        VoiceHomePhase.wakeRecognizing,
        VoiceHomePhase.wakeProcessing,
        VoiceHomePhase.replying,
        VoiceHomePhase.awaitingFollowup,
        VoiceHomePhase.wakeReturning,
      ]) {
        await tester.pumpWidget(
          _Harness(
            key: ValueKey(phase),
            phase: phase,
            scale: 2,
            armed: true,
            onStop: () => stops++,
          ),
        );
        expect(find.byKey(_tray), findsNothing);
        expect(find.byKey(const Key('voice-home-mic-state')), findsOneWidget);
        await _primary(tester);
        expect(tester.takeException(), isNull);
      }
      expect(stops, 9);
    },
  );
  testWidgets('unsupported host has no automatic microphone action', (
    tester,
  ) async {
    await tester.pumpWidget(
      const _Harness(phase: VoiceHomePhase.standby, supported: false),
    );
    expect(find.byKey(_tray), findsNothing);
    expect(find.text('Mic đã tắt.'), findsOneWidget);
    await _tap(tester, const Key('voice-home-controls'));
    expect(
      tester.widget<InkWell>(find.byKey(const Key('voice-home-face'))).onTap,
      isNull,
    );
    expect(find.byKey(const Key('voice-home-primary')), findsNothing);
    expect(find.text('Bật chờ gọi'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'capture Flutter Home wait and follow-up states without microphone',
    (tester) async {
      _size(tester, const Size(390, 844));
      await tester.runAsync(() async {
        await _loadFont(_family, _font);
        await _loadFont('MaterialIcons', _icons);
      });
      for (final phase in [
        VoiceHomePhase.standby,
        VoiceHomePhase.wakeStandby,
        VoiceHomePhase.awaitingFollowup,
        VoiceHomePhase.replying,
      ]) {
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: _Harness(
              phase: phase,
              armed: phase != VoiceHomePhase.standby,
              fontFamily: _family,
            ),
          ),
        );
        await tester.pump();
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage();
          final data =
              (await image.toByteData(format: ui.ImageByteFormat.png))!;
          await File(
            '$_out/master-wake-${phase.name}.png',
          ).writeAsBytes(data.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox());
    },
    skip: _out.isEmpty || _font.isEmpty || _icons.isEmpty,
  );
}
