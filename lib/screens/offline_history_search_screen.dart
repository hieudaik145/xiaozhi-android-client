import 'dart:async';
import '../widgets/signal_message_route.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/message.dart';
import '../providers/conversation_provider.dart';
import '../utils/offline_history_search.dart';

class OfflineHistorySearchScreen extends StatefulWidget {
  const OfflineHistorySearchScreen({
    super.key,
    this.initialQuery = '',
    this.voiceHomeEntry = false,
  });

  final bool voiceHomeEntry;

  final String initialQuery;

  @override
  State<OfflineHistorySearchScreen> createState() =>
      _OfflineHistorySearchScreenState();
}

class _OfflineHistorySearchScreenState
    extends State<OfflineHistorySearchScreen> {
  late final _input = TextEditingController(text: widget.initialQuery);
  late final ConversationProvider _history;
  final List<HistorySearchHit> _hits = [];
  HistorySearchCursor? _cursor;
  Timer? _debounce;
  int _generation = 0;
  bool _loaded = false;
  bool _loadError = false;
  bool _searchError = false;
  bool _searching = false;
  bool _hasMore = false;
  bool _contextOpen = false;

  bool get _hasQuery => normalizeVietnameseSearch(_input.text).isNotEmpty;

  @override
  void initState() {
    super.initState();
    _history =
        context.read<ConversationProvider>()..addListener(_historyChanged);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await _history.initialized;
      if (!mounted) return;
      _loaded = true;
      _queueSearch();
    } catch (_) {
      if (mounted) setState(() => _loadError = true);
    }
  }

  void _historyChanged() {
    if (_loaded && mounted && _hasQuery) _queueSearch();
  }

  void _queueSearch() {
    _debounce?.cancel();
    final generation = ++_generation;
    setState(() {
      _cursor = null;
      _hits.clear();
      _hasMore = false;
      _searchError = false;
      _searching = _loaded && _hasQuery;
    });
    if (!_searching) return;
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || generation != _generation) return;
      _cursor = HistorySearchCursor(
        query: _input.text,
        conversations: List.of(_history.conversations),
        messagesFor: _history.getMessages,
      );
      unawaited(_loadPage(generation));
    });
  }

  Future<void> _loadPage(int generation) async {
    final cursor = _cursor;
    if (cursor == null || generation != _generation || !mounted) return;
    bool stillCurrent() =>
        mounted && generation == _generation && identical(cursor, _cursor);
    try {
      final page = await cursor.nextPage(isCurrent: stillCurrent);
      if (!stillCurrent()) return;
      setState(() {
        _hits.addAll(page.hits);
        _hasMore = page.hasMore;
        _searching = false;
      });
    } catch (_) {
      if (!stillCurrent()) return;
      setState(() {
        _searching = false;
        _searchError = true;
        _hasMore = false;
      });
    }
  }

  void _more() {
    if (!_hasMore || _searching) return;
    setState(() => _searching = true);
    unawaited(_loadPage(_generation));
  }

  Future<void> _openHit(HistorySearchHit hit, int generation) async {
    if (generation != _generation || _contextOpen) return;
    _contextOpen = true;
    FocusScope.of(context).unfocus();
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder:
              (_) => SignalMessageRoute.wrap(
                widget.voiceHomeEntry,
                _HistoryContextScreen(hit: hit, history: _history),
              ),
        ),
      );
    } finally {
      _contextOpen = false;
    }
  }

  @override
  void dispose() {
    _generation++;
    _debounce?.cancel();
    _history.removeListener(_historyChanged);
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tìm trong tin nhắn')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: TextField(
                key: const ValueKey('history-search-input'),
                controller: _input,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                onChanged: (_) => _queueSearch(),
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => FocusScope.of(context).unfocus(),
                decoration: InputDecoration(
                  labelText: 'Từ khóa tin nhắn',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon:
                      _input.text.isEmpty
                          ? null
                          : IconButton(
                            key: const ValueKey('history-search-clear'),
                            tooltip: 'Xóa tìm kiếm',
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _input.clear();
                              _queueSearch();
                            },
                          ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text('Chỉ tìm trong tin nhắn lưu trên thiết bị.'),
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loadError) {
      return const _HistoryNotice(
        'Không đọc được lịch sử tin nhắn trên thiết bị.',
      );
    }
    if (!_hasQuery) {
      return const _HistoryNotice('Nhập từ khóa để tìm trong tin nhắn đã lưu.');
    }
    if (_searchError && _hits.isEmpty) {
      return const _HistoryNotice(
        'Không thể tìm trong tin nhắn. Hãy sửa từ khóa hoặc thử lại.',
      );
    }
    if (_hits.isEmpty && (!_loaded || _searching)) {
      return const _HistoryNotice('Đang tìm tin nhắn…');
    }
    if (_hits.isEmpty && !_hasMore) {
      return const _HistoryNotice(
        'Không tìm thấy tin nhắn.',
        key: ValueKey('history-search-empty'),
      );
    }
    final generation = _generation;
    final hasFooter = _hasMore || _searching || _searchError;
    return ListView.builder(
      key: const ValueKey('history-search-results'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: _hits.length + (hasFooter ? 1 : 0),
      padding: const EdgeInsets.only(bottom: 16),
      itemBuilder: (context, index) {
        if (index == _hits.length) {
          return Center(
            child: OutlinedButton(
              key: const ValueKey('history-search-more'),
              onPressed:
                  _searching ? null : (_searchError ? _queueSearch : _more),
              child: Text(
                _searching
                    ? 'Đang tìm…'
                    : (_searchError ? 'Thử lại tìm kiếm' : 'Xem thêm'),
              ),
            ),
          );
        }
        final hit = _hits[index];
        return ListTile(
          key: ValueKey('history-search-hit-$index'),
          title: Text(
            hit.conversationTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(hit.snippet, maxLines: 3, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Text(_timestamp(context, hit.timestamp)),
            ],
          ),
          onTap: () => _openHit(hit, generation),
        );
      },
    );
  }
}

class _HistoryContextScreen extends StatelessWidget {
  const _HistoryContextScreen({required this.hit, required this.history});

  final HistorySearchHit hit;
  final ConversationProvider history;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ngữ cảnh tin nhắn')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: history,
          builder: (context, _) {
            final snapshot = resolveHistoryHit(
              hit,
              history.conversations,
              history.getMessages,
            );
            if (snapshot == null) {
              return const _HistoryNotice(
                'Tin nhắn đã thay đổi hoặc không còn trên thiết bị. Quay lại kết quả để tìm lại.',
                key: ValueKey('history-context-stale'),
              );
            }
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  snapshot.conversation.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  semanticsLabel: snapshot.conversation.title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                const Text('Chỉ đọc · Lịch sử trên thiết bị'),
                const SizedBox(height: 12),
                _HistoryMessage(
                  key: const ValueKey('history-context-target'),
                  message: snapshot.target,
                  isTarget: true,
                ),
                if (snapshot.before.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('Trước tin này'),
                  for (final item in snapshot.before)
                    _HistoryMessage(message: item),
                ],
                if (snapshot.after.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('Sau tin này'),
                  for (final item in snapshot.after)
                    _HistoryMessage(message: item),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HistoryMessage extends StatelessWidget {
  const _HistoryMessage({
    super.key,
    required this.message,
    this.isTarget = false,
  });

  final Message message;
  final bool isTarget;

  @override
  Widget build(BuildContext context) {
    final content =
        searchableHistoryText(message) == null ? null : message.content;
    return Card(
      color: isTarget ? Theme.of(context).colorScheme.primaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isTarget) const Text('Tin nhắn tìm thấy'),
            Text(_timestamp(context, message.timestamp)),
            const SizedBox(height: 4),
            Text(content ?? (message.isImage ? 'Ảnh đã lưu' : 'Tin nhắn khác')),
          ],
        ),
      ),
    );
  }
}

class _HistoryNotice extends StatelessWidget {
  const _HistoryNotice(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

String _timestamp(BuildContext context, DateTime dateTime) {
  final local = dateTime.toLocal();
  final strings = MaterialLocalizations.of(context);
  return '${strings.formatShortDate(local)} • ${strings.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}
