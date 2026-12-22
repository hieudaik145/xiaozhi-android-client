import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/screens/chat_screen.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/widgets/signal_message_route.dart';
import 'package:ai_assistant/widgets/chat_push_to_talk.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

const _permissions = MethodChannel('flutter.baseflow.com/permissions/methods');

class _MockMic {
  _MockMic({this.status = 1, this.result = 1, this.requestGate});
  int status;
  int result;
  int requests = 0;
  int openedSettings = 0;
  final Completer<int>? requestGate;
  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'checkPermissionStatus':
        return status;
      case 'requestPermissions':
        requests++;
        status = await (requestGate?.future ?? Future.value(result));
        return <int, int>{7: status};
      case 'openAppSettings':
        openedSettings++;
        return true;
      default:
        throw MissingPluginException(call.method);
    }
  }
}

const _fixtureProfile = 'ptt-offline-profile';
const _fixtureThread = 'ptt-offline-thread';
const _hold = Key('chat-ptt-hold');
const _start = Key('chat-ptt-start');
const _finish = Key('chat-ptt-finish');
const _cancel = Key('chat-ptt-cancel');
const _keyboard = Key('chat-ptt-keyboard');
// Keep file writes opt-in. For screenshots use an existing private directory,
// a Vietnamese-capable font, and the SDK cache's materialicons-regular.otf.
const _out = String.fromEnvironment('ROBOTAI_PTT_EVIDENCE_DIR');
const _fontPath = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_FONT');
const _iconsPath = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_ICONS');
const _font = 'RobotAIPttEvidence';

class _OfflinePtt extends XiaozhiService {
  _OfflinePtt({this.connectGate})
    : super(
        websocketUrl: 'wss://ptt-fixture.invalid/xiaozhi/',
        macAddress: '02:00:00:00:00:01',
        token: '',
      );

  final Completer<void>? connectGate;
  final listeners = <XiaozhiServiceListener>{};
  final trace = <String>[];
  Completer<void> startGate = Completer<void>();
  @override
  var isRecording = false;
  var hasAudio = true;
  int _epoch = 0;

  int get startCalls => trace.where((item) => item == 'start').length;
  int get sendCalls => trace.where((item) => item == 'send').length;
  int get readyCalls => trace.where((item) => item == 'ready').length;
  int get cancelCalls => trace.where((item) => item == 'cancel-pending').length;
  int get abortCalls => trace.where((item) => item == 'abort').length;

  void allowStart() => startGate.complete();
  void failStart() =>
      startGate.completeError(StateError('fixture could not start'));

  @override
  Future<void> connect() async {
    trace.add('connect');
    await connectGate?.future;
  }

  @override
  bool get isConnected => true;

  @override
  void addListener(XiaozhiServiceListener listener) => listeners.add(listener);

  @override
  void removeListener(XiaozhiServiceListener listener) =>
      listeners.remove(listener);

  @override
  Future<void> startListening({String mode = 'manual'}) async {
    if (mode != 'manual') throw StateError('fixture accepts only manual mode');
    final epoch = _epoch;
    trace.add('start');
    await startGate.future;
    if (epoch != _epoch) {
      trace.add('cancelled-start');
      throw StateError('fixture start was cancelled');
    }
    isRecording = true;
    trace.add('ready');
  }

  @override
  void cancelPendingManualStart() {
    _epoch++;
    trace.add('cancel-pending');
  }

  @override
  Future<bool> finishManualChatCapture() async {
    if (!isRecording)
      throw StateError('cannot submit a recorder that did not start');
    isRecording = false;
    trace.add(hasAudio ? 'send' : 'empty');
    return hasAudio;
  }

  @override
  Future<void> abortListening() async {
    _epoch++;
    isRecording = false;
    trace.add('abort');
  }

  @override
  Future<void> disconnect() async {
    _epoch++;
    isRecording = false;
    trace.add('disconnect');
  }

  @override
  Future<void> dispose() async {
    _epoch++;
    isRecording = false;
  }

  void stt(String text) {
    for (final listener in listeners.toList()) {
      listener(XiaozhiServiceEvent(XiaozhiServiceEventType.userMessage, text));
    }
  }
}

class _Fixture {
  _Fixture(this.audio, this.boundary, this.prefs);
  final _OfflinePtt audio;
  final GlobalKey boundary;
  final SharedPreferences prefs;

  List<String> get savedByUser => [
    for (final raw
        in prefs.getStringList('messages_$_fixtureThread') ?? const [])
      if (Message.fromJson(jsonDecode(raw) as Map<String, dynamic>).role ==
          MessageRole.user)
        Message.fromJson(jsonDecode(raw) as Map<String, dynamic>).content,
  ];
}

Future<_Fixture> _mount(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double textScale = 1,
  bool loadFonts = false,
  bool pushChat = false,
  Completer<void>? connectGate,
  _MockMic? permissions,
}) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    _permissions,
    (permissions ?? _MockMic()).handle,
  );
  addTearDown(() => messenger.setMockMethodCallHandler(_permissions, null));
  final conversation = Conversation(
    id: _fixtureThread,
    configId: _fixtureProfile,
    title: 'Trợ lý Xiaozhi',
    type: ConversationType.xiaozhi,
    lastMessageTime: DateTime.utc(2026, 6, 1),
    lastMessage: '',
  );
  SharedPreferences.setMockInitialValues({
    'xiaozhiConfigs': [
      jsonEncode({
        'id': _fixtureProfile,
        'name': 'Trợ lý Xiaozhi',
        'websocketUrl': 'wss://ptt-fixture.invalid/xiaozhi/',
        'macAddress': '02:00:00:00:00:01',
      }),
    ],
    'conversations': [jsonEncode(conversation.toJson())],
  });
  final prefs = await SharedPreferences.getInstance();
  final configs = ConfigProvider(credentials: MemoryCredentials());
  final conversations = ConversationProvider();
  final themes = ThemeProvider();
  await configs.initialized;
  await conversations.initialized;
  addTearDown(configs.dispose);
  addTearDown(conversations.dispose);
  addTearDown(themes.dispose);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  final audio = _OfflinePtt(connectGate: connectGate);
  final boundary = GlobalKey();
  final base = ThemeData.dark().copyWith(
    splashFactory: InkRipple.splashFactory,
  );
  final theme =
      loadFonts
          ? base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: _font),
            primaryTextTheme: base.primaryTextTheme.apply(fontFamily: _font),
          )
          : base;
  final chat = SignalMessageRoute(
    child: ChatScreen(
      conversation: conversation,
      xiaozhiServiceFactory: (_) => audio,
      voiceHomeEntry: true,
    ),
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: configs),
          ChangeNotifierProvider.value(value: conversations),
          ChangeNotifierProvider.value(value: themes),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: true,
                  textScaler: TextScaler.linear(textScale),
                ),
                child: child!,
              ),
          home:
              pushChat
                  ? Builder(
                    builder:
                        (context) => Scaffold(
                          body: Center(
                            child: TextButton(
                              onPressed:
                                  () => Navigator.of(context).push<void>(
                                    MaterialPageRoute(builder: (_) => chat),
                                  ),
                              child: const Text('Mở hội thoại QA'),
                            ),
                          ),
                        ),
                  )
                  : chat,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (pushChat) {
    await tester.tap(find.text('Mở hội thoại QA'));
    await tester.pumpAndSettle();
  }
  expect(tester.takeException(), isNull);
  return _Fixture(audio, boundary, prefs);
}

Future<TestGesture> _beginHold(WidgetTester tester, _Fixture f) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byKey(_hold)),
  );
  await tester.pump(const Duration(milliseconds: 550));
  expect(f.audio.startCalls, 1);
  expect(f.audio.readyCalls, 0);
  return gesture;
}

Future<void> _finishStart(WidgetTester tester, _Fixture f) async {
  f.audio.allowStart();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 1));
  expect(f.audio.isRecording, isTrue);
  expect(f.audio.readyCalls, 1);
  expect(tester.takeException(), isNull);
}

Future<void> _rejectLateStart(WidgetTester tester, _Fixture f) async {
  f.audio.allowStart();
  await tester.pumpAndSettle();
  expect(
    f.audio.isRecording,
    isFalse,
    reason: 'late start must be invalidated',
  );
  expect(f.audio.readyCalls, 0);
  expect(f.audio.sendCalls, 0);
  expect(tester.takeException(), isNull);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  expect(tester.takeException(), isNull);
}

Future<void> _loadFonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    expect(await Directory(_out).exists(), isTrue);
    for (final (family, path) in [
      (_font, _fontPath),
      ('MaterialIcons', _iconsPath),
    ]) {
      final loader = FontLoader(family);
      loader.addFont(File(path).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });
}

Future<void> _capture(
  WidgetTester tester,
  _Fixture fixture,
  String label,
) async {
  await tester.pump();
  expect(tester.takeException(), isNull);
  final boundary =
      fixture.boundary.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final im = await boundary.toImage(pixelRatio: 1.5);
    try {
      final png = (await im.toByteData(format: ui.ImageByteFormat.png))!;
      await File('$_out${Platform.pathSeparator}$label.png').writeAsBytes(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        flush: true,
      );
    } finally {
      im.dispose();
    }
  });
}

ChatPushToTalkPhase _phase(WidgetTester tester) =>
    tester.widget<ChatPushToTalk>(find.byType(ChatPushToTalk)).phase;

Future<void> _tap(WidgetTester tester, Key action) async {
  final target = find.byKey(action);
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void _semanticTap(WidgetTester tester, Key action) {
  final label = action == _start ? 'Chạm để nói' : 'Kết thúc lượt nói';
  final finder = find.semantics.byLabel(label);
  final node = finder.evaluate().single;
  expect(node.getSemanticsData().hasAction(ui.SemanticsAction.tap), isTrue);
  final actionWidget = tester.widget<Semantics>(find.byKey(action));
  expect(actionWidget.properties.onTap, isNotNull);
  tester.semantics.tap(finder);
}

void _expectTextNotClipped(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  final text = tester.widget<Text>(finder);
  final context = tester.element(finder);
  final size = tester.getSize(finder);
  final painter = TextPainter(
    text: TextSpan(
      text: text.data,
      style: DefaultTextStyle.of(context).style.merge(text.style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: size.width);
  expect(painter.height, lessThanOrEqualTo(size.height + 1), reason: text.data);
  painter.dispose();
}

void main() {
  testWidgets(
    'capture PTT recovery and keyboard fallback at 200 percent',
    (tester) async {
      await _loadFonts(tester);
      final f = await _mount(
        tester,
        size: const Size(320, 720),
        textScale: 2,
        loadFonts: true,
        permissions: _MockMic(status: 4),
      );
      final recovery = find.text('Mở cài đặt ứng dụng');
      await tester.ensureVisible(recovery);
      expect(recovery.hitTestable(), findsOneWidget);
      expect(
        find.byTooltip('Chuyển sang bàn phím').hitTestable(),
        findsOneWidget,
      );
      await _capture(tester, f, 'mic-ptt-permanently-denied');
      await _unmount(tester);
    },
    skip: _out.isEmpty || _fontPath.isEmpty || _iconsPath.isEmpty,
  );

  testWidgets(
    'PTT permanently denied: explicit Settings, resume without recording',
    (tester) async {
      final mic = _MockMic(status: 0, result: 4);
      final f = await _mount(
        tester,
        size: const Size(320, 720),
        textScale: 2,
        permissions: mic,
      );
      await _tap(tester, _start);
      await tester.pumpAndSettle();
      expect(mic.requests, 1);
      expect(mic.openedSettings, 0);
      expect(f.audio.startCalls, 0);
      final settings = find.text('Mở cài đặt ứng dụng');
      expect(settings, findsOneWidget);
      final semantics = tester.ensureSemantics();
      try {
        final back = find.byTooltip('Quay lại');
        await tester.pump();
        final data = tester.getSemantics(back).getSemanticsData();
        expect(data.tooltip == 'Quay lại' || data.label == 'Quay lại', isTrue);
        expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
      } finally {
        semantics.dispose();
      }
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(settings);
      await tester.tap(settings);
      expect(mic.openedSettings, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      mic.status = 1;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(f.audio.startCalls, 0);
      expect(find.byKey(_start), findsOneWidget);
      await _tap(tester, _start);
      await _finishStart(tester, f);
      await _unmount(tester);
    },
  );

  testWidgets(
    'releasing hold while the permission dialog waits never starts capture',
    (tester) async {
      final gate = Completer<int>();
      final mic = _MockMic(status: 0, requestGate: gate);
      final f = await _mount(tester, permissions: mic);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(_hold)),
      );
      await tester.pump(const Duration(milliseconds: 550));
      expect(mic.requests, 1);
      await gesture.up();
      await tester.pump();
      gate.complete(1);
      await tester.pumpAndSettle();
      expect(f.audio.startCalls, 0);
      expect(mic.openedSettings, 0);
      expect(find.byKey(_start), findsOneWidget);
      await _tap(tester, _start);
      await _finishStart(tester, f);
      await _unmount(tester);
    },
  );

  testWidgets('restricted mic has text fallback and does not open Settings', (
    tester,
  ) async {
    final mic = _MockMic(status: 2);
    await _mount(tester, permissions: mic);
    expect(find.textContaining('Thiết bị giới hạn quyền mic'), findsOneWidget);
    expect(find.text('Mở cài đặt ứng dụng'), findsNothing);
    await _tap(tester, _keyboard);
    expect(find.byType(TextField), findsOneWidget);
    expect(mic.requests, 0);
    expect(mic.openedSettings, 0);
    await _unmount(tester);
  });

  testWidgets(
    'system Back invalidates pending native recorder while popping the Chat route',
    (tester) async {
      final f = await _mount(tester, pushChat: true);
      final hold = await _beginHold(tester, f);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
      expect(find.text('Mở hội thoại QA'), findsOneWidget);
      expect(f.audio.cancelCalls + f.audio.abortCalls, greaterThan(0));
      await _rejectLateStart(tester, f);
      await hold.up();
      await tester.pumpAndSettle();
      expect(f.savedByUser, isEmpty);
      await _unmount(tester);
    },
  );

  testWidgets(
    'a late connection cannot start the recorder after early release',
    (tester) async {
      final dial = Completer<void>();
      final f = await _mount(tester, connectGate: dial);
      final hold = await tester.startGesture(
        tester.getCenter(find.byKey(_hold)),
      );
      await tester.pump(const Duration(milliseconds: 550));
      expect(_phase(tester), ChatPushToTalkPhase.starting);
      expect(f.audio.trace, contains('connect'));
      expect(f.audio.startCalls, 0);
      await hold.up();
      await tester.pump();
      dial.complete();
      f.audio.allowStart();
      await tester.pumpAndSettle();
      expect(f.audio.startCalls, 0);
      expect(f.audio.isRecording, isFalse);
      expect(f.audio.sendCalls, 0);
      expect(_phase(tester), ChatPushToTalkPhase.idle);
      await _unmount(tester);
    },
  );

  testWidgets(
    'releasing before ready visibly cancels and never sends a late start',
    (tester) async {
      final f = await _mount(tester);
      expect(_phase(tester), ChatPushToTalkPhase.idle);
      final gesture = await _beginHold(tester, f);
      expect(_phase(tester), ChatPushToTalkPhase.starting);
      expect(find.text('Đang mở mic…'), findsOneWidget);
      expect(find.text('Đang thu âm'), findsNothing);
      await gesture.up();
      await tester.pump();
      expect(f.audio.cancelCalls + f.audio.abortCalls, greaterThan(0));
      await _rejectLateStart(tester, f);
      expect(_phase(tester), ChatPushToTalkPhase.idle);
      f.audio.stt('Không được ghi từ lượt hủy');
      await tester.pumpAndSettle();
      expect(f.savedByUser, isEmpty);
      await _unmount(tester);
    },
  );

  testWidgets('swiping pending or ready never submits cancelled audio', (
    tester,
  ) async {
    final f = await _mount(tester);
    var gesture = await _beginHold(tester, f);
    await gesture.moveBy(const Offset(0, -85));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await _rejectLateStart(tester, f);
    expect(_phase(tester), ChatPushToTalkPhase.idle);

    f.audio.startGate = Completer<void>();
    gesture = await tester.startGesture(tester.getCenter(find.byKey(_hold)));
    await tester.pump(const Duration(milliseconds: 550));
    await _finishStart(tester, f);
    await gesture.moveBy(const Offset(0, -85));
    await tester.pump();
    expect(find.text('Thả tay để hủy'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(f.audio.abortCalls, greaterThan(0));
    expect(f.audio.sendCalls, 0);
    expect(f.audio.isRecording, isFalse);
    expect(_phase(tester), ChatPushToTalkPhase.idle);
    f.audio.stt('Lượt vuốt lên không được lưu');
    await tester.pumpAndSettle();
    expect(f.savedByUser, isEmpty);
    await _unmount(tester);
  });

  testWidgets('keyboard transition invalidates still-pending start', (
    tester,
  ) async {
    final f = await _mount(tester);
    final hold = await _beginHold(tester, f);
    final second = await tester.startGesture(
      tester.getCenter(find.byKey(_keyboard)),
      pointer: 55,
    );
    await second.up();
    await tester.pump();
    f.audio.allowStart();
    await tester.pumpAndSettle();
    await hold.up();
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(f.audio.cancelCalls + f.audio.abortCalls, greaterThan(0));
    expect(f.audio.readyCalls, 0);
    expect(f.audio.isRecording, isFalse);
    expect(f.audio.sendCalls, 0);
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets(
    'backgrounding invalidates the start and does not restart in foreground',
    (tester) async {
      final f = await _mount(tester);
      final gesture = await _beginHold(tester, f);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      f.audio.allowStart();
      await tester.pump(const Duration(milliseconds: 16));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(f.audio.cancelCalls + f.audio.abortCalls, greaterThan(0));
      expect(f.audio.readyCalls, 0);
      expect(f.audio.isRecording, isFalse);
      expect(f.audio.sendCalls, 0);
      expect(f.audio.startCalls, 1);
      expect(_phase(tester), ChatPushToTalkPhase.idle);
      await _unmount(tester);
    },
  );

  testWidgets(
    'only real submitted STT saves once, including after switching to keyboard',
    (tester) async {
      final f = await _mount(tester);
      f.audio.stt('Sự kiện cũ trước lượt hiện tại');
      await tester.pumpAndSettle();
      expect(f.savedByUser, isEmpty);
      final gesture = await _beginHold(tester, f);
      await _finishStart(tester, f);
      expect(_phase(tester), ChatPushToTalkPhase.recording);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(f.audio.sendCalls, 1);
      await _tap(tester, _keyboard);
      expect(find.byType(TextField), findsOneWidget);

      const accepted = 'Hai cộng hai bằng mấy?';
      f.audio.stt(accepted);
      f.audio.stt(accepted);
      f.audio.stt('Đoạn trễ sau khi đã lưu');
      await tester.pumpAndSettle();
      expect(find.text(accepted), findsOneWidget);
      expect(f.savedByUser, [accepted]);
      await _unmount(tester);
    },
  );

  testWidgets('no queued audio never opens a history slot', (tester) async {
    final f = await _mount(tester);
    f.audio.hasAudio = false;
    final gesture = await _beginHold(tester, f);
    await _finishStart(tester, f);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(f.audio.trace, contains('empty'));
    expect(f.audio.sendCalls, 0);
    f.audio.stt('Không có âm thanh trong lượt này');
    await tester.pumpAndSettle();
    expect(f.savedByUser, isEmpty);
    await _unmount(tester);
  });

  testWidgets(
    'accessible start and finish expose separate tap actions wired to a voice turn',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final f = await _mount(tester);
        _semanticTap(tester, _start);
        await tester.pumpAndSettle();
        expect(
          f.audio.startCalls,
          1,
          reason: 'phase: ${_phase(tester)}, trace: ${f.audio.trace}',
        );
        expect(_phase(tester), ChatPushToTalkPhase.starting);
        expect(find.byKey(_finish), findsNothing);
        await _finishStart(tester, f);
        _semanticTap(tester, _finish);
        await tester.pumpAndSettle();
        expect(f.audio.sendCalls, 1);
        expect(_phase(tester), ChatPushToTalkPhase.idle);
        await _unmount(tester);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'failed mic start returns to ready without a recording or submit',
    (tester) async {
      final f = await _mount(tester);
      await _tap(tester, _start);
      f.audio.failStart();
      await tester.pumpAndSettle();
      expect(_phase(tester), ChatPushToTalkPhase.idle);
      expect(f.audio.isRecording, isFalse);
      expect(f.audio.sendCalls, 0);
      await _unmount(tester);
    },
  );

  testWidgets(
    '320 dp and 200 percent text preserve controls, status and swipe target',
    (tester) async {
      final f = await _mount(tester, size: const Size(320, 720), textScale: 2);
      _expectTextNotClipped(tester, find.text('Giữ để nói'));
      final gesture = await _beginHold(tester, f);
      _expectTextNotClipped(tester, find.text('Đang mở mic…'));
      await _finishStart(tester, f);
      _expectTextNotClipped(tester, find.text('Đang thu âm'));
      _expectTextNotClipped(
        tester,
        find.text('Thả để kết thúc · Vuốt lên để hủy'),
      );
      for (final action in [_hold, _finish, _cancel, _keyboard]) {
        final finder = find.byKey(action);
        expect(finder.hitTestable(), findsOneWidget);
        final size = tester.getSize(finder);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      await gesture.moveBy(const Offset(0, -85));
      await tester.pump();
      _expectTextNotClipped(tester, find.text('Thả tay để hủy'));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(f.audio.sendCalls, 0);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'render PTT phases from actual Flutter widgets and a synthetic port',
    (tester) async {
      await _loadFonts(tester);
      final f = await _mount(
        tester,
        loadFonts: true,
        size: const Size(320, 720),
        textScale: 2,
      );
      expect(_phase(tester), ChatPushToTalkPhase.idle);
      await _capture(tester, f, 'ptt-01-san-sang');
      final gesture = await _beginHold(tester, f);
      expect(_phase(tester), ChatPushToTalkPhase.starting);
      await _capture(tester, f, 'ptt-02-dang-mo-mic');
      await _finishStart(tester, f);
      expect(_phase(tester), ChatPushToTalkPhase.recording);
      await _capture(tester, f, 'ptt-03-dang-thu');
      await gesture.moveBy(const Offset(0, -85));
      await tester.pump();
      expect(find.text('Thả tay để hủy'), findsOneWidget);
      await _capture(tester, f, 'ptt-04-tha-tay-de-huy');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(f.audio.sendCalls, 0);
      await _unmount(tester);
    },
    skip: _out.isEmpty || _fontPath.isEmpty || _iconsPath.isEmpty,
  );
}
