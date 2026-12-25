import 'dart:io';
import 'dart:typed_data';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/services/xiaozhi_websocket_manager.dart';
import 'package:ai_assistant/screens/voice_call_screen.dart';
import 'package:ai_assistant/main.dart';
import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/screens/home_screen.dart';
import 'package:ai_assistant/screens/settings_screen.dart';
import 'package:ai_assistant/utils/app_display_text.dart';
import 'package:ai_assistant/utils/app_locale.dart';
import 'package:ai_assistant/widgets/conversation_tile.dart';
import 'package:ai_assistant/widgets/discovery_screen.dart';
import 'package:ai_assistant/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timeago/timeago.dart' as timeago;
import 'config_provider_test.dart' show MemoryCredentials;

Future<void> pumpApp(WidgetTester tester, {double scale = 1}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
  addTearDown(tester.platformDispatcher.clearLocaleTestValue);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({});
  final profiles = ConfigProvider(credentials: MemoryCredentials());
  final conversations = ConversationProvider();
  final theme = ThemeProvider();
  await profiles.initialized;
  await conversations.initialized;
  addTearDown(() {
    profiles.dispose();
    conversations.dispose();
    theme.dispose();
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: profiles),
        ChangeNotifierProvider.value(value: conversations),
        ChangeNotifierProvider.value(value: theme),
      ],
      child: const MyApp(home: HomeScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

class _SilentAudio implements XiaozhiAudio {
  @override
  Stream<Uint8List> get frames => const Stream.empty();
  @override
  Future<void> start() async =>
      throw StateError('Audio must not start in this fixture');
  @override
  Future<void> stop({required bool flush}) async {}
  @override
  Future<void> play(Uint8List bytes) async {}
  @override
  Future<void> stopPlaying() async {}
  @override
  void setMuted(bool muted) {}
}

void main() {
  setUp(initializeVietnameseFormatting);

  test('Vietnamese relative times and date formatting', () {
    final now = DateTime(2026, 12, 21, 13);
    expect(
      timeago.format(now.subtract(const Duration(minutes: 5)), clock: now),
      '5 phút trước',
    );
    expect(Intl.defaultLocale, 'vi');
    expect(DateFormat.MMMM().format(now), 'Tháng 12');
  });

  test('legacy generated markers are compatible without rewriting content', () {
    expect(AppDisplayText.isConversationReset('--- 开始新对话 ---'), isTrue);
    expect(
      AppDisplayText.isConversationReset(AppDisplayText.conversationReset),
      isTrue,
    );
    expect(AppDisplayText.isGeneratedError('发生错误: old failure'), isTrue);
    expect(AppDisplayText.isGeneratedError('Đã xảy ra lỗi: thử lại'), isTrue);
    expect(
      AppDisplayText.imagePlaceholder('[图片上传中...]'),
      AppDisplayText.imageUploading,
    );
    expect(
      AppDisplayText.systemMessage('Nội dung do máy chủ gửi'),
      'Nội dung do máy chủ gửi',
    );
    expect(
      AppDisplayText.isConversationReset('Một tin nhắn bình thường'),
      isFalse,
    );
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets(
      'Vietnamese home, setup, settings, dialogs at 360px scale $scale',
      (tester) async {
        await pumpApp(tester, scale: scale);
        final context = tester.element(find.byType(HomeScreen));
        expect(Localizations.localeOf(context).languageCode, 'vi');
        expect(MaterialLocalizations.of(context).backButtonTooltip, 'Quay lại');
        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).supportedLocales,
          const [Locale('vi')],
        );
        expect(find.text('Chưa có cuộc trò chuyện'), findsOneWidget);
        expect(find.text('Tìm cuộc trò chuyện'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byTooltip('Tạo trò chuyện Xiaozhi'));
        await tester.pumpAndSettle();
        expect(find.text('Chọn hồ sơ Xiaozhi'), findsOneWidget);
        expect(find.text('Chưa có hồ sơ Xiaozhi'), findsOneWidget);
        expect(find.text('Kích hoạt qua OTA'), findsOneWidget);
        expect(find.text('Trò chuyện Dify'), findsNothing);
        expect(find.text('Trò chuyện MiniMax AI'), findsNothing);
        expect(tester.takeException(), isNull);
        Navigator.of(tester.element(find.text('Chọn hồ sơ Xiaozhi'))).pop();
        await tester.pumpAndSettle();

        Navigator.of(
          tester.element(find.byType(HomeScreen)),
        ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
        await tester.pumpAndSettle();
        expect(find.text('Cài đặt'), findsOneWidget);
        expect(find.text('Giao diện'), findsOneWidget);
        expect(tester.takeException(), isNull);

        expect(find.widgetWithText(Tab, 'Dify'), findsNothing);
        expect(find.widgetWithText(Tab, 'MiniMax'), findsNothing);
        await tester.tap(find.text('Hồ sơ Xiaozhi'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Cấu hình thủ công'));
        await tester.pumpAndSettle();
        expect(find.text('Hủy'), findsOneWidget);
        expect(find.text('Tên hồ sơ'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('Hủy'));
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();
        expect(find.text('Kích hoạt qua OTA'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'legacy discovery still localizes off the Home nav at 360px scale $scale',
      (tester) async {
        await pumpApp(tester, scale: scale);
        expect(find.text('Khám phá'), findsNothing);
        Navigator.of(tester.element(find.byType(HomeScreen))).push<void>(
          MaterialPageRoute<void>(
            builder:
                (_) => const Scaffold(body: SafeArea(child: DiscoveryScreen())),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Công cụ hữu ích'), findsOneWidget);
        expect(find.text('Trợ lý đọc'), findsOneWidget);
        expect(find.text('Công cụ dịch'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Công cụ dịch'));
        await tester.pump();
        expect(
          find.text('Công cụ dịch đang được phát triển...'),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('Vietnamese profile details, edit/delete dialogs and OTA entry', (
    tester,
  ) async {
    await pumpApp(tester, scale: 1.3);
    final profiles =
        tester.element(find.byType(HomeScreen)).read<ConfigProvider>();
    await profiles.addXiaozhiConfig(
      'Xiaozhi thử nghiệm',
      'wss://not-contacted.invalid/xiaozhi/v1/',
      customMacAddress: 'fixture',
      token: 'synthetic',
    );
    Navigator.of(
      tester.element(find.byType(HomeScreen)),
    ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Tab, 'Dify'), findsNothing);
    expect(find.widgetWithText(Tab, 'MiniMax'), findsNothing);
    await tester.tap(find.text('Hồ sơ Xiaozhi'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Xiaozhi thử nghiệm'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byIcon(Icons.edit_outlined));
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Lưu hồ sơ'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Hủy'));
    await tester.tap(find.text('Hủy'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byIcon(Icons.delete_outline));
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.text('Xóa'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Giữ lại'));
    await tester.tap(find.text('Giữ lại'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Kích hoạt qua OTA'));
    await tester.tap(find.text('Kích hoạt qua OTA'));
    await tester.pumpAndSettle();
    expect(find.text('Kích hoạt qua OTA'), findsOneWidget);
    expect(find.text('Địa chỉ OTA (HTTPS)'), findsOneWidget);
    expect(find.text('Bắt đầu kích hoạt'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('Vietnamese voice-call error and retry fit narrow screen', (
    tester,
  ) async {
    await pumpApp(tester, scale: 1.3);
    final service = XiaozhiService(
      websocketUrl: 'wss://not-contacted.invalid/xiaozhi/v1/',
      macAddress: 'fixture',
      token: 'synthetic',
      audio: _SilentAudio(),
      retryDelays: const [],
      openSocket:
          (_, _) async =>
              throw const XiaozhiConnectionException(
                XiaozhiConnectionFailure.unavailable,
              ),
    );
    final conversation = Conversation(
      id: 'fixture',
      title: 'Trợ lý gia đình',
      type: ConversationType.xiaozhi,
      lastMessageTime: DateTime.now(),
      lastMessage: '',
    );
    Navigator.of(tester.element(find.byType(HomeScreen))).push(
      MaterialPageRoute(
        builder:
            (_) =>
                VoiceCallScreen(conversation: conversation, service: service),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Thử lại'), findsOneWidget);
    expect(find.text('Không thể tiếp tục cuộc gọi'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await service.dispose();
  });

  testWidgets('conversation tile wraps Vietnamese and keeps original names', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final date = DateTime.now().subtract(const Duration(days: 3));
    final conversation = Conversation(
      id: 'synthetic',
      title: 'Cuộc trò chuyện tiếng Việt với trợ lý gia đình',
      type: ConversationType.xiaozhi,
      lastMessageTime: date,
      lastMessage: 'Xin chào',
    );
    SharedPreferences.setMockInitialValues({});
    final profiles = ConfigProvider(credentials: MemoryCredentials());
    await profiles.initialized;
    addTearDown(profiles.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: profiles,
        child: MaterialApp(
          home: Scaffold(body: ConversationTile(conversation: conversation)),
        ),
      ),
    );
    expect(find.text(conversation.title), findsOneWidget);
    const weekdays = [
      'Thứ Hai',
      'Thứ Ba',
      'Thứ Tư',
      'Thứ Năm',
      'Thứ Sáu',
      'Thứ Bảy',
      'Chủ nhật',
    ];
    expect(find.text(weekdays[date.weekday - 1]), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'only legacy system markers display translated, not user messages',
    (tester) async {
      const old = '--- 开始新对话 ---';
      for (final role in [
        MessageRole.system,
        MessageRole.user,
        MessageRole.assistant,
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MessageBubble(
                message: Message(
                  id: 'fixture',
                  conversationId: 'fixture',
                  role: role,
                  content: old,
                  timestamp: DateTime(2026, 12, 21),
                ),
              ),
            ),
          ),
        );
        expect(
          find.text(
            role == MessageRole.system ? AppDisplayText.conversationReset : old,
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  test(
    'no Chinese Dart UI literals or native permission descriptions remain',
    () {
      final tokenPattern = [
        r'//[^\r\n]*',
        r'/\*[\s\S]*?\*/',
        "r'[^']*'",
        'r"[^"]*"',
        "'(?:\\\\[\\s\\S]|[^'\\\\])*'",
        '"(?:\\\\[\\s\\S]|[^"\\\\])*"',
      ].join('|');
      final tokens = RegExp(tokenPattern);
      final chinese = RegExp(r'[\u3400-\u9fff]');
      const compatibility = {"'--- 开始新对话 ---'", "'发生错误:'", "'[图片上传中'"};
      final exceptions = <String>{};
      final failures = <String>[];
      for (final file
          in Directory('lib').listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        for (final match in tokens.allMatches(file.readAsStringSync())) {
          final value = match.group(0)!;
          if (value.startsWith('//') ||
              value.startsWith('/*') ||
              !chinese.hasMatch(value)) {
            continue;
          }
          if (file.path
                  .replaceAll('\\', '/')
                  .endsWith('/utils/app_display_text.dart') &&
              compatibility.contains(value)) {
            exceptions.add(value);
          } else {
            failures.add('${file.path}: $value');
          }
        }
      }
      expect(failures, isEmpty, reason: failures.join('\n'));
      expect(exceptions, compatibility);
      for (final path in [
        'ios/Runner/Info.plist',
        'android/app/src/main/AndroidManifest.xml',
      ]) {
        expect(
          chinese.hasMatch(File(path).readAsStringSync()),
          isFalse,
          reason: path,
        );
      }
    },
  );
}
