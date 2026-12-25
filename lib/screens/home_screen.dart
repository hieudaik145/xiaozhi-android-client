import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../design/robot_ui.dart';
import '../models/conversation.dart';
import '../providers/conversation_provider.dart';
import '../utils/offline_history_search.dart';
import '../widgets/conversation_tile.dart';
import 'chat_screen.dart';
import 'settings_screen.dart';
import 'offline_history_search_screen.dart';
import 'xiaozhi_config_selector_screen.dart';

/// Full-screen local inbox. Opening it never starts a voice session.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.voiceHomeEntry = false});
  final bool voiceHomeEntry;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final search = TextEditingController();
  String query = '';
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  bool matches(Conversation c) =>
      query.isEmpty ||
      normalizeVietnameseSearch('${c.title} ${c.lastMessage}').contains(query);
  void newChat() => robotPush(
    context,
    XiaozhiConfigSelectorScreen(voiceHomeEntry: widget.voiceHomeEntry),
  );
  void history() => robotPush(
    context,
    OfflineHistorySearchScreen(
      initialQuery: search.text,
      voiceHomeEntry: widget.voiceHomeEntry,
    ),
  );
  Future<void> delete(Conversation c) async {
    final provider = context.read<ConversationProvider>();
    final deleted = await robotPush<bool>(
      context,
      RobotDeleteScreen(
        title: 'Xóa cuộc trò chuyện?',
        name: c.title,
        message: '“${c.title}” và tin nhắn trên thiết bị này sẽ bị xóa.',
        delete: () => provider.deleteConversation(c.id),
      ),
    );
    if (!mounted || deleted != true) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text('Đã xóa cuộc trò chuyện'),
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: 'Hoàn tác',
            onPressed: () async {
              try {
                await provider.restoreLastDeletedConversation();
              } catch (_) {
                if (mounted)
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Không thể hoàn tác.')),
                  );
              }
            },
          ),
        ),
      );
  }

  void manage(Conversation c) => robotPush(
    context,
    RobotPage(
      title: 'Quản lý trò chuyện',
      children: [
        Text(c.title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 16),
        RobotGroup(
          children: [
            RobotNav(
              title: c.isPinned ? 'Bỏ ghim' : 'Ghim trò chuyện',
              icon: Icons.push_pin_outlined,
              onTap: () async {
                try {
                  await context
                      .read<ConversationProvider>()
                      .togglePinConversation(c.id);
                  if (mounted) Navigator.of(context).pop();
                } catch (_) {
                  if (mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Không lưu được thay đổi.')),
                    );
                }
              },
            ),
            RobotNav(
              title: 'Xóa cuộc trò chuyện',
              icon: Icons.delete_outline,
              danger: true,
              onTap: () {
                Navigator.of(context).pop();
                delete(c);
              },
            ),
          ],
        ),
      ],
    ),
  );
  Widget tile(Conversation c) => ConversationTile(
    key: Key(c.id),
    conversation: c,
    voiceHomeEntry: widget.voiceHomeEntry,
    onTap:
        () => robotPush(
          context,
          ChatScreen(conversation: c, voiceHomeEntry: widget.voiceHomeEntry),
        ),
    onLongPress: c.isArchived ? null : () => manage(c),
  );
  @override
  Widget build(BuildContext context) {
    final p = context.watch<ConversationProvider>();
    final pinned =
        p.pinnedConversations
            .where(matches)
            .where((c) => !c.isArchived)
            .toList();
    final recent =
        p.unpinnedConversations
            .where(matches)
            .where((c) => !c.isArchived)
            .toList();
    final archive =
        [
          ...p.pinnedConversations,
          ...p.unpinnedConversations,
        ].where(matches).where((c) => c.isArchived).toList();
    return RobotPage(
      title: 'Tin nhắn',
      actions: [
        IconButton(
          tooltip: 'Tạo trò chuyện Xiaozhi',
          onPressed: newChat,
          icon: const Icon(Icons.add),
        ),
      ],
      children: [
        TextField(
          controller: search,
          onChanged:
              (v) => setState(() => query = normalizeVietnameseSearch(v)),
          decoration: InputDecoration(
            hintText: 'Tìm cuộc trò chuyện',
            prefixIcon: const Icon(Icons.search),
            suffixIcon:
                search.text.isEmpty
                    ? null
                    : IconButton(
                      tooltip: 'Xóa tìm kiếm',
                      onPressed: () {
                        search.clear();
                        setState(() => query = '');
                      },
                      icon: const Icon(Icons.close),
                    ),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const Key('home-history-search'),
            onPressed: history,
            icon: const Icon(Icons.history, size: 18),
            label: const Text('Tìm trong tin nhắn'),
          ),
        ),
        if (pinned.isNotEmpty) ...[
          const RobotSection('Đã ghim'),
          ...pinned.map(tile),
        ],
        if (recent.isNotEmpty) ...[
          const RobotSection('Gần đây'),
          ...recent.map(tile),
        ],
        if (archive.isNotEmpty) ...[
          const RobotSection('Lịch sử cũ · Chỉ đọc'),
          ...archive.map(tile),
        ],
        if (pinned.isEmpty && recent.isEmpty && archive.isEmpty)
          RobotEmpty(
            title:
                query.isEmpty
                    ? 'Chưa có cuộc trò chuyện'
                    : 'Không tìm thấy cuộc trò chuyện',
            message:
                query.isEmpty
                    ? 'Trò chuyện bằng giọng nói hoặc tạo tin nhắn mới.'
                    : 'Thử từ khóa khác hoặc tìm trong tin nhắn.',
            action:
                query.isEmpty
                    ? FilledButton(
                      onPressed: newChat,
                      child: const Text('Tạo trò chuyện'),
                    )
                    : null,
          ),
      ],
    );
  }
}
