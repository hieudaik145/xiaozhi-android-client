import 'dart:io';
import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'undo keeps images, startup finalizes actual deletes and removes message prefs',
    () async {
      SharedPreferences.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp('robotai-delete-');
      addTearDown(() => root.delete(recursive: true));
      final p = ConversationProvider(documents: () async => root);
      await p.initialized;
      final chat = await p.createConversation(
        title: 'Sample',
        type: ConversationType.xiaozhi,
      );
      final photo = File(
        '${root.path}/conversations/${chat.id}/images/picture.jpg',
      );
      await photo.parent.create(recursive: true);
      await photo.writeAsBytes([1, 2, 3]);
      await p.addMessage(
        conversationId: chat.id,
        role: MessageRole.user,
        content: 'picture',
        isImage: true,
        imageLocalPath: photo.path,
      );
      await p.deleteConversation(chat.id);
      expect(await photo.exists(), isTrue);
      await p.restoreLastDeletedConversation();
      expect(await photo.readAsBytes(), [1, 2, 3]);
      expect(p.getMessages(chat.id).single.imageLocalPath, photo.path);
      await p.deleteConversation(chat.id);
      p.dispose();
      final reloaded = ConversationProvider(documents: () async => root);
      await reloaded.initialized;
      expect(reloaded.conversations, isEmpty);
      expect(await photo.exists(), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('messages_${chat.id}'), isFalse);
      reloaded.dispose();
    },
  );
}
