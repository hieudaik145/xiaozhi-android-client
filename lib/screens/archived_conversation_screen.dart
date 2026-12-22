import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/conversation.dart';
import '../providers/conversation_provider.dart';
import '../widgets/message_bubble.dart';

/// Read an old local conversation without any profile, transport or composer.
class ArchivedConversationScreen extends StatelessWidget {
  const ArchivedConversationScreen({
    super.key,
    required this.conversation,
    this.voiceHomeEntry = false,
  });

  final Conversation conversation;
  final bool voiceHomeEntry;

  @override
  Widget build(BuildContext context) {
    final messages = context.watch<ConversationProvider>().getMessages(
      conversation.id,
    );
    final provider = conversation.archiveProviderName;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          conversation.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          semanticsLabel: conversation.title,
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                'Cuộc trò chuyện cũ chỉ đọc',
                style: TextStyle(fontWeight: FontWeight.w600),
                textAlign: TextAlign.center,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                '${provider ?? 'Dịch vụ cũ'} đã ngừng hỗ trợ. Lịch sử và ảnh lưu trên máy vẫn xem được.',
                textAlign: TextAlign.center,
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child:
                  messages.isEmpty
                      ? const Center(child: Text('Không có tin nhắn đã lưu'))
                      : ListView.builder(
                        padding: const EdgeInsets.all(16),
                        reverse: true,
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          final message = messages[messages.length - 1 - index];
                          return MessageBubble(
                            key: ValueKey(message.id),
                            message: message,
                            conversationType: conversation.type,
                            voiceHomeEntry: voiceHomeEntry,
                          );
                        },
                      ),
            ),
          ],
        ),
      ),
    );
  }
}
