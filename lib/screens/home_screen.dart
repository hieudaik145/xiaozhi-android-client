import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/screens/chat_screen.dart';
import 'package:ai_assistant/screens/settings_screen.dart';
import 'package:ai_assistant/screens/xiaozhi_config_selector_screen.dart';
import 'package:ai_assistant/widgets/conversation_tile.dart';
import 'package:ai_assistant/widgets/slidable_delete_tile.dart';
import 'package:flutter/rendering.dart';
import 'package:ai_assistant/utils/offline_history_search.dart';
import 'package:ai_assistant/screens/offline_history_search_screen.dart';
import '../widgets/signal_message_route.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.voiceHomeEntry = false});

  final bool voiceHomeEntry;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final FocusNode _searchFocusNode = FocusNode();
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  static const _navy = Color(0xff0a0e1a);
  static const _panel = Color(0xff142339);
  static const _ink = Color(0xfff4f7ff);
  static const _soft = Color(0xffaebedb);
  static const _accent = Color(0xffa2e9ff);

  void _updateSearch(String value) {
    setState(() => _query = normalizeVietnameseSearch(value));
  }

  List<Conversation> _matching(List<Conversation> source) =>
      _query.isEmpty
          ? source
          : source
              .where(
                (conversation) =>
                    normalizeVietnameseSearch(
                      conversation.title,
                    ).contains(_query) ||
                    normalizeVietnameseSearch(
                      conversation.lastMessage,
                    ).contains(_query),
              )
              .toList();

  @override
  void dispose() {
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        // 点击页面任何地方时，让搜索框失去焦点
        _searchFocusNode.unfocus();
        // 同时关闭所有打开的删除按钮
        SlidableController.instance.closeCurrentTile();
      },
      child: Scaffold(
        backgroundColor:
            widget.voiceHomeEntry ? _navy : const Color(0xFFF8F9FA),
        appBar: AppBar(
          leading:
              widget.voiceHomeEntry
                  ? IconButton(
                    tooltip: 'Về robot',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back),
                    color: _accent,
                  )
                  : null,
          title: Text(
            'Tin nhắn',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 28,
              color: widget.voiceHomeEntry ? _ink : Colors.black,
            ),
          ),
          elevation: 0,
          scrolledUnderElevation: 0,
          backgroundColor:
              widget.voiceHomeEntry ? _navy : const Color(0xFFF8F9FA),
          systemOverlayStyle:
              widget.voiceHomeEntry ? SystemUiOverlayStyle.light : null,
          centerTitle: false,
          titleSpacing: widget.voiceHomeEntry ? 4 : 20,
          toolbarHeight: 65,
          actions: [
            if (!widget.voiceHomeEntry)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    splashColor: Colors.grey.withOpacity(0.1),
                    highlightColor: Colors.grey.withOpacity(0.1),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const SettingsScreen(),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Icon(
                        Icons.settings,
                        size: 26,
                        color: Colors.grey.shade700,
                        shadows: [
                          Shadow(
                            color: Colors.black.withOpacity(0.1),
                            blurRadius: 0.5,
                            offset: const Offset(0, 0.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              _buildSearchBar(),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 20),
                  child: TextButton(
                    key: const ValueKey('home-history-search'),
                    onPressed: _openHistorySearch,
                    style:
                        widget.voiceHomeEntry
                            ? TextButton.styleFrom(
                              foregroundColor: _accent,
                              minimumSize: const Size(48, 48),
                              tapTargetSize: MaterialTapTargetSize.padded,
                            )
                            : null,
                    child: const Text('Tìm trong tin nhắn'),
                  ),
                ),
              ),
              Expanded(child: _buildBody()),
            ],
          ),
        ),
        floatingActionButton: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.2),
                blurRadius: 10,
                spreadRadius: 0,
                offset: const Offset(0, 4),
              ),
              BoxShadow(
                color: Colors.black.withOpacity(0.1),
                blurRadius: 20,
                spreadRadius: -2,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: FloatingActionButton(
            tooltip: 'Tạo trò chuyện Xiaozhi',
            onPressed: () {
              _searchFocusNode.unfocus();
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder:
                      (_) => SignalMessageRoute.wrap(
                        widget.voiceHomeEntry,
                        XiaozhiConfigSelectorScreen(
                          voiceHomeEntry: widget.voiceHomeEntry,
                        ),
                      ),
                ),
              );
            },
            backgroundColor: widget.voiceHomeEntry ? _accent : Colors.black,
            child: Icon(
              Icons.add,
              size: 30,
              color: widget.voiceHomeEntry ? _navy : Colors.white,
            ),
            elevation: 0,
            shape: const CircleBorder(),
          ),
        ),
      ),
    );
  }

  void _openHistorySearch() {
    final query = _searchController.text;
    _searchFocusNode.unfocus();
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder:
            (_) => SignalMessageRoute.wrap(
              widget.voiceHomeEntry,
              OfflineHistorySearchScreen(
                initialQuery: query,
                voiceHomeEntry: widget.voiceHomeEntry,
              ),
            ),
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      decoration: BoxDecoration(
        color: widget.voiceHomeEntry ? _panel : Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.06),
            blurRadius: 6,
            spreadRadius: 0,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Material(
          color: widget.voiceHomeEntry ? _panel : Colors.white,
          child: TextField(
            style: widget.voiceHomeEntry ? const TextStyle(color: _ink) : null,
            focusNode: _searchFocusNode,
            controller: _searchController,
            onChanged: _updateSearch,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Tìm cuộc trò chuyện',
              hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 16),
              prefixIcon: Container(
                padding: const EdgeInsets.all(12),
                child: Icon(
                  Icons.search,
                  color: widget.voiceHomeEntry ? _soft : Colors.grey.shade500,
                  size: 22,
                ),
              ),
              suffixIcon:
                  _searchController.text.isEmpty
                      ? null
                      : IconButton(
                        tooltip: 'Xóa tìm kiếm',
                        onPressed: () {
                          _searchController.clear();
                          _updateSearch('');
                        },
                        icon: Icon(
                          Icons.clear,
                          color: widget.voiceHomeEntry ? _soft : null,
                        ),
                      ),
              filled: true,
              fillColor: widget.voiceHomeEntry ? _panel : Colors.white,
              focusColor: widget.voiceHomeEntry ? _panel : Colors.white,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(
                vertical: 16,
                horizontal: 16,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    return Consumer<ConversationProvider>(
      builder: (context, provider, child) {
        final pinnedConversations = _matching(provider.pinnedConversations);
        final unpinnedConversations = _matching(provider.unpinnedConversations);
        if (widget.voiceHomeEntry) {
          return _buildVoiceInbox(pinnedConversations, unpinnedConversations);
        }

        return ListView(
          padding: EdgeInsets.only(
            bottom: 80 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            if (pinnedConversations.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 8,
                  bottom: 8,
                ),
                child: Text(
                  'Ghim trò chuyện',
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: Colors.grey,
                    fontSize: 15,
                    shadows: [
                      Shadow(
                        color: Color(0x40000000),
                        blurRadius: 0.5,
                        offset: Offset(0, 0.5),
                      ),
                    ],
                  ),
                ),
              ),
              ...pinnedConversations.map(
                (conversation) => _buildConversationTile(conversation),
              ),
            ],

            if (unpinnedConversations.isNotEmpty) ...[
              Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: pinnedConversations.isEmpty ? 8 : 16,
                  bottom: 8,
                ),
                child: const Text(
                  'Tất cả cuộc trò chuyện',
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: Colors.grey,
                    fontSize: 15,
                    shadows: [
                      Shadow(
                        color: Color(0x40000000),
                        blurRadius: 0.5,
                        offset: Offset(0, 0.5),
                      ),
                    ],
                  ),
                ),
              ),
              ...unpinnedConversations.map(
                (conversation) => _buildConversationTile(conversation),
              ),
            ],

            if (_query.isNotEmpty &&
                pinnedConversations.isEmpty &&
                unpinnedConversations.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Không tìm thấy cuộc trò chuyện',
                  textAlign: TextAlign.center,
                ),
              ),
            if (_query.isEmpty &&
                pinnedConversations.isEmpty &&
                unpinnedConversations.isEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(64.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.05),
                              blurRadius: 10,
                              spreadRadius: 0,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.chat_bubble_outline,
                          size: 48,
                          color: Colors.grey.shade300,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        'Chưa có cuộc trò chuyện',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                          color: Colors.grey.shade500,
                          shadows: const [
                            Shadow(
                              color: Color(0x40000000),
                              blurRadius: 0.5,
                              offset: Offset(0, 0.5),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.08),
                              blurRadius: 5,
                              spreadRadius: 0,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.add_circle_outline,
                              size: 18,
                              color: Colors.grey.shade400,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Bấm + để tạo cuộc trò chuyện mới',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: Colors.grey.shade500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildVoiceInbox(
    List<Conversation> pinned,
    List<Conversation> recent,
  ) {
    final archived = [...pinned, ...recent].where((item) => item.isArchived);
    Iterable<Widget> section(String label, Iterable<Conversation> items) sync* {
      if (items.isEmpty) return;
      yield Padding(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 4),
        child: Semantics(
          header: true,
          child: Text(
            label,
            style: const TextStyle(
              color: _soft,
              fontWeight: FontWeight.w700,
              letterSpacing: 1,
            ),
          ),
        ),
      );
      yield* items.map(_buildConversationTile);
    }

    return ListView(
      padding: EdgeInsets.only(
        bottom: 88 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        ...section('Đã ghim', pinned.where((item) => !item.isArchived)),
        ...section('Gần đây', recent.where((item) => !item.isArchived)),
        ...section('Lịch sử cũ', archived),
        if (pinned.isEmpty && recent.isEmpty)
          Padding(
            padding: const EdgeInsets.all(28),
            child: Text(
              _query.isEmpty
                  ? 'Chưa có cuộc trò chuyện'
                  : 'Không tìm thấy cuộc trò chuyện',
              textAlign: TextAlign.center,
              style: const TextStyle(color: _soft),
            ),
          ),
      ],
    );
  }

  Widget _buildConversationTile(Conversation conversation) {
    void open() => Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder:
            (_) => SignalMessageRoute.wrap(
              widget.voiceHomeEntry,
              ChatScreen(
                conversation: conversation,
                voiceHomeEntry: widget.voiceHomeEntry,
              ),
            ),
      ),
    );

    if (conversation.isArchived) {
      return ConversationTile(
        key: Key(conversation.id),
        conversation: conversation,
        voiceHomeEntry: widget.voiceHomeEntry,
        onTap: open,
      );
    }

    return SlidableDeleteTile(
      key: Key(conversation.id),
      onDelete: () => _deleteConversation(conversation),
      onTap: open,
      onLongPress: () => _showConversationOptions(conversation),
      child: ConversationTile(
        conversation: conversation,
        voiceHomeEntry: widget.voiceHomeEntry,
      ),
    );
  }

  Future<void> _deleteConversation(Conversation conversation) async {
    final provider = context.read<ConversationProvider>();
    try {
      await provider.deleteConversation(conversation.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text('Đã xóa ${conversation.title}'),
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
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không thể xóa hội thoại.')),
        );
    }
  }

  void _showConversationOptions(Conversation conversation) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      elevation: 20,
      barrierColor: Colors.black.withOpacity(0.5),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 5,
                margin: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.05),
                      blurRadius: 1,
                      spreadRadius: 0,
                      offset: const Offset(0, 0.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.06),
                        blurRadius: 10,
                        spreadRadius: 0,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.06),
                              blurRadius: 4,
                              spreadRadius: 0,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Icon(
                          conversation.isPinned
                              ? Icons.push_pin
                              : Icons.push_pin_outlined,
                          color: Colors.black,
                          size: 24,
                        ),
                      ),
                      title: Text(
                        conversation.isPinned ? 'Bỏ ghim' : 'Ghim trò chuyện',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Colors.black,
                        ),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        Provider.of<ConversationProvider>(
                          context,
                          listen: false,
                        ).togglePinConversation(conversation.id);
                      },
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.06),
                        blurRadius: 10,
                        spreadRadius: 0,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.red.withOpacity(0.1),
                              blurRadius: 4,
                              spreadRadius: 0,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.delete,
                          color: Colors.red,
                          size: 24,
                        ),
                      ),
                      title: const Text(
                        'Xóa cuộc trò chuyện',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Colors.red,
                        ),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        _deleteConversation(conversation);
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }
}
