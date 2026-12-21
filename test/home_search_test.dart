import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/screens/chat_screen.dart';
import 'package:ai_assistant/screens/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

void main() {
  testWidgets(
    'search folds Vietnamese titles/snippets and keeps groups and order',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final profiles = ConfigProvider(credentials: MemoryCredentials());
      final chats = ConversationProvider();
      addTearDown(profiles.dispose);
      addTearDown(chats.dispose);
      final pinned = await chats.createConversation(
        title: 'Đồ án mùa hè',
        type: ConversationType.xiaozhi,
      );
      final first = await chats.createConversation(
        title: 'Kế hoạch tuần',
        type: ConversationType.xiaozhi,
      );
      final second = await chats.createConversation(
        title: 'Trao đổi nhóm',
        type: ConversationType.xiaozhi,
      );
      await chats.togglePinConversation(pinned.id);
      await chats.addMessage(
        conversationId: first.id,
        role: MessageRole.assistant,
        content: 'Đồ án mùa đông',
      );
      await profiles.initialized;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: profiles),
            ChangeNotifierProvider.value(value: chats),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      final field = find.widgetWithText(TextField, 'Tìm cuộc trò chuyện');
      final pinTitle = find.text(pinned.title);
      final firstTitle = find.text(first.title);
      final secondTitle = find.text(second.title);
      await tester.pumpAndSettle();

      expect(pinTitle, findsOneWidget);
      expect(firstTitle, findsOneWidget);
      expect(secondTitle, findsOneWidget);
      expect(
        tester.getTopLeft(firstTitle).dy,
        lessThan(tester.getTopLeft(secondTitle).dy),
      );

      await tester.enterText(field, '  DO   AN ');
      await tester.pumpAndSettle();
      expect(pinTitle, findsOneWidget); // folded title
      expect(firstTitle, findsOneWidget); // folded latest message
      expect(secondTitle, findsNothing);
      expect(find.text('Ghim trò chuyện'), findsOneWidget);

      // Decomposed Vietnamese accents are folded too, not just composed NFC.
      await tester.enterText(field, 'mu\u0300a he\u0300');
      await tester.pumpAndSettle();
      expect(pinTitle, findsOneWidget);
      expect(firstTitle, findsNothing);

      // The filtered tile still opens the original chat (no new record).
      await tester.tap(pinTitle);
      await tester.pumpAndSettle();
      expect(
        tester.widget<ChatScreen>(find.byType(ChatScreen)).conversation.id,
        pinned.id,
      );
      Navigator.of(tester.element(find.byType(ChatScreen))).pop();
      await tester.pumpAndSettle();
      expect(pinTitle, findsOneWidget);
      expect(firstTitle, findsNothing);

      await tester.enterText(field, 'khong co ket qua 2105');
      await tester.pumpAndSettle();
      expect(find.text('Không tìm thấy cuộc trò chuyện'), findsOneWidget);
      expect(find.text('Chưa có cuộc trò chuyện'), findsNothing);
      expect(pinTitle, findsNothing);
      await tester.tap(find.byTooltip('Xóa tìm kiếm'));
      await tester.pumpAndSettle();
      expect(pinTitle, findsOneWidget);
      expect(firstTitle, findsOneWidget);
      expect(secondTitle, findsOneWidget);
      expect(find.byTooltip('Xóa tìm kiếm'), findsNothing);
      expect(
        tester.getTopLeft(firstTitle).dy,
        lessThan(tester.getTopLeft(secondTitle).dy),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
