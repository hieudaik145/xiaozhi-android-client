import 'package:permission_handler/permission_handler.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/screens/home_screen.dart';
import 'package:ai_assistant/screens/settings_screen.dart';
import 'package:ai_assistant/screens/voice_home_screen.dart';
import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/widgets/voice_home_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

const _out = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_DIR');
const _fontPath = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_FONT');
const _iconsPath = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_ICONS');
const _font = 'RobotAIHomeEvidence';
const _profile = 'fixture-voice-home-profile';

const _face = Key('voice-home-controls');
const _tray = Key('voice-home-tray');
const _messages = Key('voice-home-messages');
const _settings = Key('voice-home-settings');

class _OfflinePort implements HomeVoicePort {
  _OfflinePort({this.connectGate, this.stopGate});

  final Completer<void>? connectGate;
  final Completer<void>? stopGate;
  final listeners = <XiaozhiServiceListener>{};
  int connects = 0;
  int starts = 0;
  int stops = 0;

  void emit(XiaozhiServiceEventType type, [Object? data]) {
    for (final listener in listeners.toList()) {
      listener(XiaozhiServiceEvent(type, data));
    }
  }

  @override
  Future<void> connect() async {
    connects++;
    await connectGate?.future;
    emit(XiaozhiServiceEventType.connected);
  }

  @override
  Future<void> start() async {
    starts++;
    emit(
      XiaozhiServiceEventType.autoVoicePhase,
      XiaozhiAutoVoicePhase.listening,
    );
  }

  @override
  Future<void> stop() async {
    stops++;
    await stopGate?.future;
  }

  @override
  void addListener(XiaozhiServiceListener listener) => listeners.add(listener);

  @override
  void removeListener(XiaozhiServiceListener listener) =>
      listeners.remove(listener);
}

Map<String, Object> _seed({required bool profile, required bool sampleChats}) {
  final conversations = <Conversation>[
    Conversation(
      id: 'demo-assistant',
      configId: _profile,
      title: 'Trợ lý Xiaozhi',
      type: ConversationType.xiaozhi,
      lastMessageTime: DateTime(2026, 12, 22, 9, 42),
      lastMessage: 'Mình đã tóm tắt ba việc ưu tiên hôm nay.',
      isPinned: true,
    ),
    Conversation(
      id: 'demo-plans',
      configId: _profile,
      title: 'Kế hoạch tuần này',
      type: ConversationType.xiaozhi,
      lastMessageTime: DateTime(2026, 12, 22, 8, 15),
      lastMessage: 'Thứ Sáu dành thời gian tổng kết.',
    ),
    Conversation(
      id: 'demo-english',
      configId: _profile,
      title: 'Luyện tiếng Anh',
      type: ConversationType.xiaozhi,
      lastMessageTime: DateTime(2026, 12, 21, 17, 24),
      lastMessage: 'Câu này tự nhiên hơn nếu viết ngắn.',
    ),
    Conversation(
      id: 'demo-archive',
      configId: 'unused-legacy-profile',
      title: 'Ý tưởng cuối tuần',
      type: ConversationType.dify,
      lastMessageTime: DateTime(2026, 12, 18, 8),
      lastMessage: 'Kế hoạch đi bộ sáng cuối tuần.',
    ),
  ];
  return {
    if (profile)
      'xiaozhiConfigs': [
        jsonEncode({
          'id': _profile,
          'name': 'Trợ lý Xiaozhi',
          'websocketUrl': 'wss://voice-home-fixture.invalid/xiaozhi/',
          'macAddress': '02:00:00:00:00:01',
        }),
      ],
    if (profile) 'robotai.voiceHome.profile.v1': _profile,
    if (profile) 'robotai.voiceHome.autoListen.v1': true,
    if (sampleChats)
      'conversations':
          conversations.map((c) => jsonEncode(c.toJson())).toList(),
    if (sampleChats)
      for (final conv in conversations)
        'messages_${conv.id}': [
          jsonEncode(
            Message(
              id: 'message-${conv.id}',
              conversationId: conv.id,
              role: MessageRole.user,
              content: conv.lastMessage,
              timestamp: conv.lastMessageTime,
              isRead: true,
            ).toJson(),
          ),
        ],
  };
}

class _Fixture {
  _Fixture(this.controller, this.port, this.conversations, this.boundary);

  final VoiceHomeController controller;
  final _OfflinePort port;
  final ConversationProvider conversations;
  final GlobalKey boundary;
}

Future<_Fixture> _mount(
  WidgetTester tester, {
  bool profile = true,
  bool sampleChats = false,
  bool readableFonts = false,
  Size size = const Size(390, 844),
  double scale = 1,
  _OfflinePort? fakePort,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  // Flutter widget tests have no platform-pushed initial lifecycle.
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  SharedPreferences.setMockInitialValues(
    _seed(profile: profile, sampleChats: sampleChats),
  );
  final preferences = await SharedPreferences.getInstance();
  final configs = ConfigProvider(credentials: MemoryCredentials());
  final conversations = ConversationProvider();
  final theme = ThemeProvider();
  await configs.initialized;
  await conversations.initialized;
  addTearDown(configs.dispose);
  addTearDown(conversations.dispose);
  addTearDown(theme.dispose);
  final port = fakePort ?? _OfflinePort();
  final controller = VoiceHomeController(
    createPort: (_) => port,
    micPermissionStatus: () async => PermissionStatus.granted,
    requestMicPermission:
        () async =>
            throw StateError(
              'launch and navigation must not request mic permission',
            ),
    persistAutoListen: (_) async {},
  );
  final boundary = GlobalKey();
  final base = ThemeData.dark().copyWith(
    splashFactory: InkRipple.splashFactory,
  );
  final renderTheme =
      readableFonts
          ? base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: _font),
            primaryTextTheme: base.primaryTextTheme.apply(fontFamily: _font),
            appBarTheme: base.appBarTheme.copyWith(
              titleTextStyle: TextStyle(
                fontFamily: _font,
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: base.colorScheme.onSurface,
              ),
              toolbarTextStyle: TextStyle(
                fontFamily: _font,
                color: base.colorScheme.onSurface,
              ),
            ),
            snackBarTheme: base.snackBarTheme.copyWith(
              contentTextStyle: TextStyle(
                fontFamily: _font,
                color: base.colorScheme.onInverseSurface,
              ),
            ),
          )
          : base;
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: configs),
          ChangeNotifierProvider.value(value: conversations),
          ChangeNotifierProvider.value(value: theme),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: renderTheme,
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: true,
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
          home: VoiceHomeScreen(
            controller: controller,
            preferences: preferences,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return _Fixture(controller, port, conversations, boundary);
}

void _hiddenTray() {
  expect(find.byKey(_tray), findsNothing);
  expect(find.byKey(_messages), findsNothing);
  expect(find.byKey(_settings), findsNothing);
}

Future<void> _reveal(WidgetTester tester, _Fixture fixture) async {
  final previous = fixture.controller.phase;
  final starts = fixture.port.starts;
  final stops = fixture.port.stops;
  await tester.tap(find.byKey(_face));
  await tester.pumpAndSettle();
  expect(fixture.controller.phase, previous);
  expect(fixture.port.starts, starts);
  expect(fixture.port.stops, stops);
  expect(find.byKey(_tray), findsOneWidget);
  await tester.ensureVisible(find.byKey(_messages));
  await tester.pumpAndSettle();
  expect(find.byKey(_messages).hitTestable(), findsOneWidget);
  expect(find.byKey(_settings).hitTestable(), findsOneWidget);
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(find.byType(VoiceHomeScreen), findsOneWidget);
  _hiddenTray();
  expect(tester.takeException(), isNull);
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await File('$_out${Platform.pathSeparator}$name.png').writeAsBytes(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        flush: true,
      );
    } finally {
      image.dispose();
    }
  });
}

Future<void> _loadEvidenceFonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    expect(await Directory(_out).exists(), isTrue);
    for (final (name, path) in [
      (_font, _fontPath),
      ('MaterialIcons', _iconsPath),
    ]) {
      final file = File(path);
      expect(await file.exists(), isTrue);
      final loader = FontLoader(name);
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });
}

void main() {
  testWidgets(
    'default voice Home and full-screen routes preserve pause and no phantom history',
    (tester) async {
      final f = await _mount(tester);
      final semantics = tester.ensureSemantics();
      expect(find.byType(VoiceHomeView), findsOneWidget);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.port.starts, 0);
      f.controller.tapBackground();
      await f.controller.tapFace();
      f.controller.hideTray();
      await tester.pump();
      expect(f.controller.phase, VoiceHomePhase.listening);
      expect(f.port.connects, 1);
      expect(f.port.starts, 1);
      expect(f.conversations.conversations, isEmpty);
      _hiddenTray();
      try {
        expect(find.bySemanticsLabel('Tin nhắn'), findsNothing);
        expect(find.bySemanticsLabel('Cài đặt'), findsNothing);
      } finally {
        semantics.dispose();
      }

      await _reveal(tester, f);
      await tester.tap(find.byKey(_messages));
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(VoiceHomeView), findsNothing);
      expect(f.port.stops, 1);
      await _back(tester);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.port.starts, 1);

      await _reveal(tester, f);
      await tester.tap(find.byKey(_settings));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(VoiceHomeView), findsNothing);
      await _back(tester);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.port.starts, 1);
      expect(f.conversations.conversations, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'home setup keeps first-use actions visible on a small text-scaled viewport',
    (tester) async {
      final f = await _mount(
        tester,
        profile: false,
        size: const Size(320, 640),
        scale: 2,
      );
      expect(f.controller.phase, VoiceHomePhase.noProfile);
      expect(f.port.connects, 0);
      expect(f.port.starts, 0);
      expect(f.conversations.conversations, isEmpty);
      expect(find.textContaining('Chọn hồ sơ Xiaozhi'), findsWidgets);
      _hiddenTray();
      await _reveal(tester, f);
      expect(f.controller.phase, VoiceHomePhase.noProfile);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'leaving a pending connection waits for stop and rejects its late reply',
    (tester) async {
      final dial = Completer<void>();
      final stop = Completer<void>();
      final port = _OfflinePort(connectGate: dial, stopGate: stop);
      final f = await _mount(tester, fakePort: port);
      expect(f.controller.phase, VoiceHomePhase.standby);
      f.controller.tapBackground();
      unawaited(f.controller.tapFace());
      f.controller.hideTray();
      await tester.pump();
      expect(f.controller.phase, VoiceHomePhase.connecting);
      expect(port.connects, 1);
      expect(port.starts, 0);
      _hiddenTray();

      await _reveal(tester, f);
      await tester.tap(find.byKey(_settings));
      await tester.pump();
      expect(port.stops, 1);
      expect(f.controller.phase, VoiceHomePhase.stopping);
      expect(find.byType(SettingsScreen), findsNothing);
      _hiddenTray();

      stop.complete();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      dial.complete();
      await tester.pumpAndSettle();
      expect(port.starts, 0);
      await _back(tester);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(port.starts, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'render and capture actual voice-first Home and the full-screen destinations',
    (tester) async {
      await _loadEvidenceFonts(tester);
      final f = await _mount(tester, sampleChats: true, readableFonts: true);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.port.starts, 0);
      f.controller.tapBackground();
      await f.controller.tapFace();
      f.controller.hideTray();
      await tester.pump();
      expect(f.controller.phase, VoiceHomePhase.listening);
      expect(f.port.starts, 1);
      _hiddenTray();
      await _capture(tester, f.boundary, '01-home-hidden');

      await _reveal(tester, f);
      await _capture(tester, f.boundary, '02-first-touch');

      await tester.tap(find.byKey(_messages));
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(VoiceHomeView), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(
        find.text('Mình đã tóm tắt ba việc ưu tiên hôm nay.'),
        findsOneWidget,
      );
      expect(find.text('Ý tưởng cuối tuần'), findsOneWidget);
      expect(f.port.stops, 1);
      await _capture(tester, f.boundary, '03-tin-nhan');

      await _back(tester);
      await _reveal(tester, f);
      await tester.tap(find.byKey(_settings));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(VoiceHomeView), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      await _capture(tester, f.boundary, '04-cai-dat');

      await _back(tester);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.port.starts, 1);
      expect(f.conversations.conversations, hasLength(4));
      await _capture(tester, f.boundary, '05-ve-robot');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
    skip: _out.isEmpty || _fontPath.isEmpty || _iconsPath.isEmpty,
  );
}
