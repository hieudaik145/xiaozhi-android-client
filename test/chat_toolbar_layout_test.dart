import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/screens/chat_screen.dart';
import 'package:ai_assistant/screens/voice_call_screen.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

class _LocalVoice extends Fake implements XiaozhiService {
  _LocalVoice(this.config);

  final XiaozhiConfig config;
  int callStarts = 0;

  @override
  String get websocketUrl => config.websocketUrl;
  @override
  String get macAddress => config.macAddress;
  @override
  String? get clientId => config.clientId;
  @override
  String get token => config.token;
  @override
  bool get isConnected => true;
  @override
  bool get isMuted => false;
  @override
  void addListener(XiaozhiServiceListener listener) {}
  @override
  void removeListener(XiaozhiServiceListener listener) {}
  @override
  Future<void> connect() async {}
  @override
  Future<void> switchToVoiceCallMode() async {}
  @override
  Future<void> startListeningCall() async => callStarts++;
  @override
  Future<void> switchToChatMode() async {}
  @override
  Future<void> stopPlayback() async {}
  @override
  Future<void> dispose() async {}
}

const _longName = 'Trợ lý tiếng Việt cho phòng làm việc và cả gia đình';
const _normalTitle = 'Trò chuyện với Xiaozhi';
const _longTitle =
    'Trò chuyện với trợ lý tiếng Việt cho phòng làm việc và cả gia đình';
const _mac = '02:11:22:33:44:55';

void _screen(WidgetTester tester, Size size, double scale) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _chatApp(
  WidgetTester tester, {
  required String title,
  XiaozhiService Function(XiaozhiConfig)? makeVoice,
}) async {
  const permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(permissions, (call) async {
    expect(call.method, 'checkPermissionStatus');
    return PermissionStatus.granted.index;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(permissions, null));
  SharedPreferences.setMockInitialValues({});
  final profiles = ConfigProvider(credentials: MemoryCredentials());
  final chats = ConversationProvider();
  addTearDown(profiles.dispose);
  addTearDown(chats.dispose);
  await profiles.initialized;
  await profiles.addXiaozhiConfig(
    _longName,
    'wss://not-contacted.invalid/xiaozhi/v1/',
    customMacAddress: _mac,
    token: 'synthetic',
  );
  final profileId = profiles.xiaozhiConfigs.single.id;
  final chat = await chats.createConversation(
    title: title,
    type: ConversationType.xiaozhi,
    configId: profileId,
  );
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: profiles),
        ChangeNotifierProvider.value(value: chats),
      ],
      child: MaterialApp(
        home: ChatScreen(conversation: chat, xiaozhiServiceFactory: makeVoice),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (size, scale, title) in [
    (const Size(393, 850), 1.0, _normalTitle),
    // Logical metrics of the selected Android device (no change to its settings).
    (const Size(354, 792), 1.0, _normalTitle),
    (const Size(360, 620), 1.3, _longTitle),
    (const Size(320, 520), 2.0, _longTitle),
  ]) {
    testWidgets('Xiaozhi chat header fits $size scale $scale and opens call', (
      tester,
    ) async {
      _screen(tester, size, scale);
      late _LocalVoice fake;
      await _chatApp(
        tester,
        title: title,
        makeVoice: (config) => fake = _LocalVoice(config),
      );

      expect(tester.takeException(), isNull);
      final titleText = find.text(title);
      expect(titleText, findsOneWidget);
      expect(tester.widget<Text>(titleText).semanticsLabel, title);
      final call = find.byTooltip('Gọi thoại Xiaozhi');
      expect(call.hitTestable(), findsOneWidget);
      final bounds = tester.getRect(call);
      expect(bounds.width, greaterThanOrEqualTo(48));
      expect(bounds.height, greaterThanOrEqualTo(48));
      expect(bounds.left, greaterThan(0));
      expect(bounds.right, lessThanOrEqualTo(size.width));

      await tester.tap(call);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(VoiceCallScreen), findsOneWidget);
      expect(fake.callStarts, 1); // fake only, no audio hardware or networking
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const Key('voice-call-end')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const Key('voice-call-end')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }

  testWidgets('voice-call scrolls to all three controls on a short screen', (
    tester,
  ) async {
    _screen(tester, const Size(320, 360), 2.0);
    final fake = _LocalVoice(
      XiaozhiConfig(
        id: 'fixture',
        name: _longName,
        websocketUrl: 'wss://not-contacted.invalid/xiaozhi/v1/',
        macAddress: _mac,
        token: 'synthetic',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: VoiceCallScreen(
          conversation: Conversation(
            id: 'fixture',
            title: _longTitle,
            type: ConversationType.xiaozhi,
            lastMessageTime: DateTime.now(),
            lastMessage: '',
          ),
          service: fake,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('voice-call-end')));
    await tester.pump(const Duration(milliseconds: 400));
    for (final key in [
      'voice-call-mute',
      'voice-call-action',
      'voice-call-end',
    ]) {
      expect(find.byKey(Key(key)).hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
