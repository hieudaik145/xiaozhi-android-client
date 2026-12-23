import 'package:ai_assistant/screens/home_screen.dart';
import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/screens/chat_screen.dart';
import 'package:ai_assistant/main.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/screens/xiaozhi_config_selector_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'config_provider_test.dart' show MemoryCredentials;

void main() {
  testWidgets('opens Xiaozhi setup from the real home screen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final profiles = ConfigProvider(credentials: MemoryCredentials());
    final conversations = ConversationProvider();
    await profiles.initialized;
    await conversations.initialized;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: profiles),
          ChangeNotifierProvider.value(value: conversations),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: const MyApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Tạo trò chuyện Xiaozhi'), findsOneWidget);
    await tester.tap(find.byTooltip('Tạo trò chuyện Xiaozhi'));
    await tester.pumpAndSettle();
    expect(find.byType(XiaozhiConfigSelectorScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    profiles.dispose();
    conversations.dispose();
  });

  testWidgets('missing selected profile blocks Xiaozhi chat, not a fallback', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final profiles = ConfigProvider(credentials: MemoryCredentials());
    final conversations = ConversationProvider();
    await profiles.initialized;
    await conversations.initialized;
    await profiles.addXiaozhiConfig(
      'other',
      'wss://not-contacted.invalid/path',
      customMacAddress: 'fixture',
    );
    final chat = await conversations.createConversation(
      title: 'Test',
      type: ConversationType.xiaozhi,
      configId: 'removed',
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: profiles),
          ChangeNotifierProvider.value(value: conversations),
        ],
        child: MaterialApp(home: ChatScreen(conversation: chat)),
      ),
    );
    await tester.pumpAndSettle();
    final newChat = find.text('Tạo trò chuyện Xiaozhi');
    expect(newChat, findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(newChat);
    await tester.pumpAndSettle();
    expect(find.byType(XiaozhiConfigSelectorScreen), findsOneWidget);
    expect(conversations.conversations.single.configId, 'removed');
    await tester.pumpWidget(const SizedBox.shrink());
    profiles.dispose();
    conversations.dispose();
  });
}
