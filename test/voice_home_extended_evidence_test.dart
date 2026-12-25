import 'package:ai_assistant/utils/app_theme.dart';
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
import 'package:ai_assistant/screens/chat_screen.dart';
import 'package:ai_assistant/screens/archived_conversation_screen.dart';
import 'package:ai_assistant/screens/xiaozhi_ota_screen.dart';
import 'package:ai_assistant/screens/settings_screen.dart';
import 'package:ai_assistant/screens/voice_home_screen.dart';
import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/widgets/voice_home_view.dart';
import 'package:ai_assistant/widgets/signal_message_route.dart';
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
  bool darkTheme = true,
  Size size = const Size(390, 844),
  double scale = 1,
  bool Function()? micPermission,
  Future<bool> Function()? requestPermission,
  bool usePlatformPermission = false,
  Widget Function(ConversationProvider)? entry,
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
  final port = _OfflinePort();
  final controller = VoiceHomeController(
    createPort: (_) => port,
    micPermissionStatus:
        usePlatformPermission
            ? () => Permission.microphone.status
            : () async =>
                (micPermission?.call() ?? true)
                    ? PermissionStatus.granted
                    : PermissionStatus.denied,
    requestMicPermission:
        usePlatformPermission
            ? () => Permission.microphone.request()
            : () async =>
                (await (requestPermission?.call() ??
                        (throw StateError(
                          'launch and navigation must not request mic permission',
                        ))))
                    ? PermissionStatus.granted
                    : PermissionStatus.denied,
    persistAutoListen: (_) async {},
  );
  final boundary = GlobalKey();
  final base = (darkTheme ? AppTheme.darkTheme : AppTheme.lightTheme).copyWith(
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
          home:
              entry?.call(conversations) ??
              VoiceHomeScreen(controller: controller, preferences: preferences),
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

class _DisconnectedChat extends XiaozhiService {
  _DisconnectedChat()
    : super(
        websocketUrl: 'wss://voice-home-fixture.invalid/xiaozhi/',
        macAddress: '02:00:00:00:00:01',
        token: '',
      );
  int calls = 0;

  @override
  Future<void> connect() async => calls++;

  @override
  Future<void> dispose() async {}
}

final _notOptedIn = _out.isEmpty || _fontPath.isEmpty || _iconsPath.isEmpty;
const _reply = 'Hai cộng hai bằng bốn.';
const _utterance = 'Hai cộng hai bằng mấy?';
const _archiveTitle = 'Ý tưởng cuối tuần';
const _archiveText = 'Kế hoạch đi bộ sáng cuối tuần.';

Future<void> _tap(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isNotEmpty) {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _pop(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  Future<void> checkBlockedMic(
    WidgetTester tester, {
    required bool capture,
  }) async {
    const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
    var status = 0;
    var requested = 0;
    var opened = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'checkPermissionStatus':
          return status;
        case 'requestPermissions':
          requested++;
          status = 4;
          return <int, int>{7: status};
        case 'openAppSettings':
          opened++;
          return true;
        default:
          throw MissingPluginException(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    if (capture) await _loadEvidenceFonts(tester);
    final f = await _mount(
      tester,
      usePlatformPermission: true,
      readableFonts: capture,
      size: const Size(320, 720),
      scale: 2,
    );
    expect(requested, 0);
    expect(opened, 0);
    await tester.ensureVisible(find.text('Cấp quyền mic'));
    await _tap(tester, find.text('Cấp quyền mic'));
    expect(requested, 1);
    expect(opened, 0);
    expect(f.port.starts, 0);
    final recovery = find.text('Mở Cài đặt Android');
    expect(recovery, findsOneWidget);
    await tester.ensureVisible(recovery);
    if (capture)
      await _capture(tester, f.boundary, 'mic-home-permanently-denied');
    await _tap(tester, recovery);
    expect(opened, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    status = 1;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(f.controller.microphonePermission, PermissionStatus.granted);
    expect(f.controller.phase, VoiceHomePhase.standby);
    expect(f.port.starts, 0);
    expect(f.port.connects, 0);
    expect(recovery, findsNothing);
    await _unmount(tester);
  }

  testWidgets(
    'Home permanent-denial recovery only opens Settings on tap',
    (tester) => checkBlockedMic(tester, capture: false),
  );

  testWidgets(
    'capture Home microphone settings recovery on a small viewport',
    (tester) => checkBlockedMic(tester, capture: true),
    skip: _notOptedIn,
  );

  testWidgets(
    'Signal inbox, Chat, archive and history honor readable light settings',
    (tester) async {
      await _mount(
        tester,
        profile: false,
        sampleChats: true,
        darkTheme: false,
        size: const Size(320, 720),
        scale: 1.25,
        entry: (_) => const HomeScreen(voiceHomeEntry: true),
      );

      void expectSignal() {
        final finder = find.byType(Scaffold);
        final scaffold = tester.widget<Scaffold>(finder);
        final theme = Theme.of(tester.element(finder));
        expect(
          scaffold.backgroundColor ?? theme.scaffoldBackgroundColor,
          AppTheme.lightTheme.scaffoldBackgroundColor,
        );
        expect(theme.brightness, Brightness.light);
        final colors = theme.colorScheme;
        final contrast =
            (colors.surface.computeLuminance() + .05) /
            (colors.onSurface.computeLuminance() + .05);
        expect(contrast, greaterThanOrEqualTo(4.5));
      }

      void expectReadableBubble(String message) {
        final finder = find.text(message);
        final fg = tester.widget<Text>(finder).style!.color!;
        final parent = tester.widget<Container>(
          find.ancestor(of: finder, matching: find.byType(Container)).first,
        );
        final bg = (parent.decoration! as BoxDecoration).color!;
        expect(bg.computeLuminance(), greaterThan(.5));
        final contrast =
            (bg.computeLuminance() + .05) / (fg.computeLuminance() + .05);
        expect(contrast, greaterThanOrEqualTo(4.5));
      }

      await _tap(tester, find.byKey(const Key('demo-assistant')));
      expect(
        tester.widget<ChatScreen>(find.byType(ChatScreen)).voiceHomeEntry,
        isTrue,
      );
      expectSignal();
      expectReadableBubble('Mình đã tóm tắt ba việc ưu tiên hôm nay.');
      expect(find.text('Tạo trò chuyện Xiaozhi'), findsOneWidget);
      await _pop(tester);
      final archive = find.text(_archiveTitle);
      await tester.scrollUntilVisible(
        archive,
        160,
        scrollable:
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
      );
      await tester.pumpAndSettle();
      await _tap(tester, archive);
      expect(find.byType(ArchivedConversationScreen), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expectSignal();
      expectReadableBubble(_archiveText);
      await _pop(tester);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('home-history-search')),
        -160,
        scrollable:
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('home-history-search')));
      expectSignal();
      final search = find.byKey(const ValueKey('history-search-input'));
      await tester.enterText(search, 'di bo');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump(const Duration(milliseconds: 300));
      await _tap(tester, find.byKey(const ValueKey('history-search-hit-0')));
      expect(find.text('Ngữ cảnh tin nhắn'), findsOneWidget);
      expectSignal();
      await _unmount(tester);
    },
  );

  testWidgets('legacy text entry leaves its existing light appearance', (
    tester,
  ) async {
    await _mount(
      tester,
      profile: false,
      sampleChats: true,
      darkTheme: false,
      entry: (_) => const HomeScreen(),
    );
    await _tap(tester, find.byKey(const Key('demo-assistant')));
    expect(
      tester.widget<ChatScreen>(find.byType(ChatScreen)).voiceHomeEntry,
      isFalse,
    );
    final screen = find.byType(Scaffold);
    expect(
      tester.widget<Scaffold>(screen).backgroundColor,
      AppTheme.lightTheme.scaffoldBackgroundColor,
    );
    expect(Theme.of(tester.element(screen)).brightness, Brightness.light);
    await _unmount(tester);
  });

  testWidgets('manual WebSocket Add is readable in dark Settings', (
    tester,
  ) async {
    await _mount(
      tester,
      profile: false,
      entry:
          (_) => const SettingsScreen(openXiaozhi: true, voiceHomeEntry: true),
    );
    await _tap(tester, find.text('Cấu hình thủ công'));
    final scope = find.byType(XiaozhiProfileFormScreen);
    expect(find.byType(Dialog), findsNothing);
    final surface = Theme.of(tester.element(scope)).colorScheme.surface;
    expect(surface.computeLuminance(), lessThan(.1));
    final theme = Theme.of(tester.element(scope));
    final contrast =
        (theme.colorScheme.onSurface.computeLuminance() + .05) /
        (surface.computeLuminance() + .05);
    expect(contrast, greaterThanOrEqualTo(4.5));
    expect(find.byType(TextFormField), findsNWidgets(5));
    final token = tester.widget<TextField>(find.byType(TextField).last);
    expect(token.obscureText, true);
    expect(find.text('Lưu hồ sơ').hitTestable(), findsOneWidget);
    await _pop(tester);
    expect(scope, findsNothing);
    await _unmount(tester);
  });

  testWidgets(
    'capture typed reply, list, legacy archives and local history',
    (tester) async {
      await _loadEvidenceFonts(tester);
      final f = await _mount(tester, sampleChats: true, readableFonts: true);
      f.controller.tapBackground();
      await f.controller.tapFace();
      f.controller.hideTray();
      await tester.pump();
      expect(find.text(_utterance), findsNothing);
      f.port.emit(
        XiaozhiServiceEventType.voiceCaption,
        const XiaozhiVoiceCaption(XiaozhiCaptionSpeaker.user, _utterance),
      );
      await tester.pumpAndSettle();
      expect(find.text(_utterance), findsOneWidget);
      expect(find.text('BẠN'), findsOneWidget);
      await _capture(tester, f.boundary, '06-ban-caption');

      f.port.emit(
        XiaozhiServiceEventType.autoVoicePhase,
        XiaozhiAutoVoicePhase.playing,
      );
      f.port.emit(
        XiaozhiServiceEventType.voiceCaption,
        const XiaozhiVoiceCaption(XiaozhiCaptionSpeaker.assistant, _reply),
      );
      await tester.pumpAndSettle();
      expect(f.controller.phase, VoiceHomePhase.replying);
      expect(find.text('Mic tạm ngừng'), findsOneWidget);
      expect(find.text('ROBOTAI'), findsOneWidget);
      expect(find.text(_reply), findsOneWidget);
      expect(find.text(_utterance), findsNothing);
      expect(find.byTooltip('CC'), findsNothing);
      await _capture(tester, f.boundary, '07-xiaozhi-caption');

      await _reveal(tester, f);
      await _tap(tester, find.byKey(_messages));
      expect(find.byType(HomeScreen), findsOneWidget);
      for (final section in ['ĐÃ GHIM', 'GẦN ĐÂY', 'LỊCH SỬ CŨ · CHỈ ĐỌC']) {
        expect(find.text(section), findsOneWidget);
      }
      expect(f.port.stops, 1);
      expect(find.text(_reply), findsNothing);
      await _tap(tester, find.text(_archiveTitle));
      expect(find.byType(ArchivedConversationScreen), findsOneWidget);
      expect(find.text(_archiveText), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await _capture(tester, f.boundary, '08-lich-su-cu');
      await _pop(tester);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('home-history-search')),
        -160,
        scrollable:
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('home-history-search')));
      final search = find.byKey(const ValueKey('history-search-input'));
      expect(search, findsOneWidget);
      await tester.enterText(search, 'di bo');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump(const Duration(milliseconds: 300));
      final hit = find.byKey(const ValueKey('history-search-hit-0'));
      expect(hit, findsOneWidget);
      await _capture(tester, f.boundary, '09-tim-lich-su');
      await _tap(tester, hit);
      expect(find.text('Ngữ cảnh tin nhắn'), findsOneWidget);
      expect(find.text(_archiveText), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await _capture(tester, f.boundary, '10-ngu-canh');
      await _pop(tester);
      await _pop(tester);
      await _back(tester);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.port.starts, 1);
      await _unmount(tester);
    },
    skip: _notOptedIn,
  );

  testWidgets(
    'capture profile onboarding, untouched OTA, and manual configuration',
    (tester) async {
      await _loadEvidenceFonts(tester);
      final f = await _mount(tester, profile: false, readableFonts: true);
      expect(f.controller.phase, VoiceHomePhase.noProfile);
      _hiddenTray();
      await _capture(tester, f.boundary, '11-lan-dau');
      await _tap(tester, find.byKey(const ValueKey('voice-home-setup')));
      expect(find.text('Chọn trợ lý cho robot'), findsOneWidget);
      await _capture(tester, f.boundary, '12-chon-ho-so');

      await _tap(tester, find.text('Kích hoạt qua OTA'));
      expect(find.byType(XiaozhiOtaScreen), findsOneWidget);
      expect(find.byKey(const Key('ota-endpoint')), findsOneWidget);
      expect(find.byKey(const Key('ota-activation-code')), findsNothing);
      await _capture(tester, f.boundary, '13-ota-chua-gui');
      await _pop(tester);

      await _capture(tester, f.boundary, '14-profile-selection');
      await _tap(tester, find.text('WebSocket thủ công'));
      expect(find.byType(XiaozhiProfileFormScreen), findsOneWidget);
      expect(find.text('Thêm hồ sơ Xiaozhi'), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(5));
      expect(
        tester.widget<TextField>(find.byType(TextField).last).obscureText,
        true,
      );
      await _capture(tester, f.boundary, '15-websocket-chua-luu');
      await _pop(tester);
      await _back(tester);
      expect(f.port.connects, 0);
      expect(f.port.starts, 0);
      await _unmount(tester);
    },
    skip: _notOptedIn,
  );

  testWidgets(
    'capture permission denial and explicit consent without auto-start',
    (tester) async {
      await _loadEvidenceFonts(tester);
      var granted = false;
      var requests = 0;
      final f = await _mount(
        tester,
        readableFonts: true,
        micPermission: () => granted,
        requestPermission: () async {
          requests++;
          return granted;
        },
      );
      final button = find.text('Cấp quyền mic');
      expect(f.controller.phase, VoiceHomePhase.permissionRequired);
      expect(requests, 0);
      expect(f.port.starts, 0);
      await _tap(tester, button);
      expect(requests, 1);
      expect(f.controller.phase, VoiceHomePhase.permissionRequired);
      await _capture(tester, f.boundary, '16-khong-co-quyen-mic');
      granted = true;
      await _tap(tester, button);
      expect(requests, 2);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.port.starts, 0);
      await _capture(tester, f.boundary, '17-da-cap-quyen-chua-thu');
      await _reveal(tester, f);
      await _tap(tester, find.byKey(_settings));
      expect(find.byType(SettingsScreen), findsOneWidget);
      await _tap(tester, find.text('Giọng nói & đánh thức'));
      expect(find.byType(VoiceSettingsScreen), findsOneWidget);
      await _tap(tester, find.text('Chờ gọi lại'));
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Chờ gọi lại'))
            .selected,
        true,
      );
      expect(f.port.starts, 0);
      await _capture(tester, f.boundary, '18-settings-voice-single-turn');
      await _pop(tester);
      await _tap(tester, find.text('Hồ sơ Xiaozhi'));
      expect(find.byType(XiaozhiProfilesScreen), findsOneWidget);
      expect(find.text('Trợ lý Xiaozhi'), findsOneWidget);
      await _capture(tester, f.boundary, '19-settings-xiaozhi-profile');
      await _pop(tester);
      await _back(tester);
      expect(f.port.starts, 0);
      await _unmount(tester);
    },
    skip: _notOptedIn,
  );

  testWidgets(
    'capture existing active text chat with an injected offline connection',
    (tester) async {
      await _loadEvidenceFonts(tester);
      final chat = _DisconnectedChat();
      final f = await _mount(
        tester,
        sampleChats: true,
        readableFonts: true,
        entry:
            (conversations) => SignalMessageRoute(
              child: ChatScreen(
                conversation: conversations.conversations.firstWhere(
                  (c) => c.id == 'demo-assistant',
                ),
                xiaozhiServiceFactory: (_) => chat,
                voiceHomeEntry: true,
              ),
            ),
      );
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(
        find.text('Mình đã tóm tắt ba việc ưu tiên hôm nay.'),
        findsOneWidget,
      );
      expect(chat.calls, 1);
      expect(find.byTooltip('Gọi thoại Xiaozhi'), findsOneWidget);
      await _capture(tester, f.boundary, '20-chat-xiaozhi');
      await _unmount(tester);
    },
    skip: _notOptedIn,
  );
}
