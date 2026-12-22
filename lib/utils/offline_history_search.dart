import 'dart:collection';

import 'package:flutter/widgets.dart' show StringCharacters;

import '../models/conversation.dart';
import '../models/message.dart';
import 'app_display_text.dart';

const _vowels = {
  'a': 'àáạảãâầấậẩẫăằắặẳẵ',
  'e': 'èéẹẻẽêềếệểễ',
  'i': 'ìíịỉĩ',
  'o': 'òóọỏõôồốộổỗơờớợởỡ',
  'u': 'ùúụủũưừứựửữ',
  'y': 'ỳýỵỷỹ',
  'd': 'đ',
};
final _accented = {
  for (final group in _vowels.entries)
    for (final code in group.value.runes) code: group.key,
};
final _marks = RegExp(r'[\u0300-\u0303\u0306\u0309\u031b\u0323]');
final _spaces = RegExp(r'\s+');
final _onlySpace = RegExp(r'^\s+$');

String _foldLetters(String value) =>
    value
        .toLowerCase()
        .replaceAll(_marks, '')
        .runes
        .map((code) => _accented[code] ?? String.fromCharCode(code))
        .join();

String normalizeVietnameseSearch(String value) =>
    _foldLetters(value).trim().replaceAll(_spaces, ' ');

/// Search only plain, visible text, not special rows or image captions that
/// require a file check to determine whether the UI actually displays them.
String? searchableHistoryText(Message message) {
  if (message.isImage || message.role == MessageRole.system) return null;
  final text = message.content.trim();
  if (text.isEmpty ||
      AppDisplayText.isConversationReset(text) ||
      AppDisplayText.isGeneratedError(text) ||
      AppDisplayText.isImageUploadPlaceholder(text)) {
    return null;
  }
  return text;
}

class HistorySearchHit {
  const HistorySearchHit._(
    this.conversationId,
    this.conversationTitle,
    this.snippet,
    this._position,
    this._message,
  );

  final String conversationId;
  final String conversationTitle;
  final String snippet;
  final int _position;
  final Message _message;

  DateTime get timestamp => _message.timestamp;
}

class HistorySearchPage {
  HistorySearchPage._(List<HistorySearchHit> hits, this.hasMore)
    : hits = List.unmodifiable(hits);

  final List<HistorySearchHit> hits;
  final bool hasMore;
}

/// Each query traverses only its supplied in-memory conversation list. A
/// cursor reads each chat as reached, most recent row first, and keeps at most
/// a page plus one lookahead match. A canceled cursor is not reusable.
class HistorySearchCursor {
  HistorySearchCursor({
    required String query,
    required List<Conversation> conversations,
    required List<Message> Function(String) messagesFor,
    this.pageSize = 30,
  }) : _query = normalizeVietnameseSearch(query),
       _conversations = List.of(conversations),
       _messagesFor = messagesFor {
    if (pageSize <= 0) throw ArgumentError.value(pageSize, 'pageSize');
  }

  final int pageSize;
  final String _query;
  final List<Conversation> _conversations;
  final List<Message> Function(String) _messagesFor;
  final _seenConversations = <String>{};
  int _conversation = 0;
  int _position = -1;
  List<Message>? _messages;
  HistorySearchHit? _lookahead;
  bool _ended = false;
  Future<HistorySearchPage>? _pending;

  Future<HistorySearchPage> nextPage({bool Function()? isCurrent}) =>
      _pending ??= _readPage(
        isCurrent ?? () => true,
      ).whenComplete(() => _pending = null);

  HistorySearchPage _finish() {
    _ended = true;
    _messages = null;
    _lookahead = null;
    return HistorySearchPage._([], false);
  }

  Future<HistorySearchPage> _readPage(bool Function() isCurrent) async {
    if (_ended || _query.isEmpty || !isCurrent()) return _finish();
    final hits = <HistorySearchHit>[];
    if (_lookahead case final lookahead?) {
      hits.add(lookahead);
      _lookahead = null;
    }
    var work = 0;
    final slice = Stopwatch()..start();
    while (_conversation < _conversations.length) {
      // Yield even for long stretches of empty chats or non-matching rows.
      if (work++ == 48 || slice.elapsedMilliseconds >= 4) {
        await Future<void>.delayed(Duration.zero);
        if (!isCurrent()) return _finish();
        work = 0;
        slice.reset();
      }
      final chat = _conversations[_conversation];
      if (_messages == null) {
        if (!_seenConversations.add(chat.id)) {
          _conversation++;
          continue;
        }
        _messages = _messagesFor(chat.id);
        _position = _messages!.length - 1;
      }
      if (_position < 0) {
        _conversation++;
        _messages = null;
        continue;
      }

      final position = _position--;
      final message = _messages![position];
      if (message.conversationId != chat.id) continue;
      final text = searchableHistoryText(message);
      if (text == null) continue;
      final index = normalizeVietnameseSearch(text).indexOf(_query);
      if (index < 0) continue;
      final hit = HistorySearchHit._(
        chat.id,
        chat.title,
        _snippet(text, index),
        position,
        message,
      );
      if (hits.length == pageSize) {
        if (!isCurrent()) return _finish();
        _lookahead = hit;
        return HistorySearchPage._(hits, true);
      }
      hits.add(hit);
    }
    if (!isCurrent()) return _finish();
    _ended = true;
    _messages = null;
    return HistorySearchPage._(hits, false);
  }
}

class HistorySearchContext {
  HistorySearchContext._(
    this.conversation,
    List<Message> before,
    this.target,
    List<Message> after,
  ) : before = List.unmodifiable(before),
      after = List.unmodifiable(after);

  final Conversation conversation;
  final List<Message> before;
  final Message target;
  final List<Message> after;
}

/// Never relocate a hit by ID: malformed imports can repeat IDs (or even the
/// same row) within one conversation. Verify the original position/identity
/// and fail closed for replacements, deletions, and duplicate chat IDs.
HistorySearchContext? resolveHistoryHit(
  HistorySearchHit hit,
  List<Conversation> conversations,
  List<Message> Function(String) messagesFor,
) {
  Conversation? chat;
  for (final candidate in conversations) {
    if (candidate.id != hit.conversationId) continue;
    if (chat != null) return null;
    chat = candidate;
  }
  if (chat == null) return null;
  final messages = messagesFor(chat.id);
  final position = hit._position;
  if (position >= messages.length ||
      !identical(messages[position], hit._message)) {
    return null;
  }

  // Filter inconsistent neighbor records instead of showing another chat's
  // content when an imported list contains the wrong conversation ID.
  List<Message> rows(int start, int end) =>
      messages
          .getRange(start, end)
          .where((message) => message.conversationId == chat!.id)
          .toList();

  return HistorySearchContext._(
    chat,
    rows(position < 2 ? 0 : position - 2, position),
    messages[position],
    rows(
      position + 1,
      position + 3 > messages.length ? messages.length : position + 3,
    ),
  );
}

/// Map the normalized match back to original grapheme boundaries; don't cut a
/// combining accent, surrogate pair, or emoji sequence in the visible excerpt.
String _snippet(String text, int matchAt) {
  // A multiline match must not disappear past the result tile's line limit.
  // The context viewer still displays the full original message.
  final source = text.replaceAll(_spaces, ' ');
  const contextLength = 28;
  const maxClusters = 112;
  final prior = ListQueue<String>(contextLength);
  final excerpt = StringBuffer();
  var position = 0;
  var leadingOmission = false;
  var pendingSpace = false;
  var collecting = false;
  var taken = 0;
  for (final cluster in source.characters) {
    if (!collecting) {
      final folded = _foldLetters(cluster);
      if (folded.isNotEmpty) {
        if (_onlySpace.hasMatch(folded)) {
          pendingSpace = position > 0;
        } else {
          position += folded.length + (pendingSpace ? 1 : 0);
          pendingSpace = false;
        }
      }
      if (position <= matchAt) {
        if (prior.length == contextLength) {
          prior.removeFirst();
          leadingOmission = true;
        }
        prior.add(cluster);
        continue;
      }
      collecting = true;
      if (leadingOmission) excerpt.write('…');
      excerpt.writeAll(prior);
      taken = prior.length;
    }
    if (taken++ == maxClusters) {
      excerpt.write('…');
      break;
    }
    excerpt.write(cluster);
  }
  return excerpt.isEmpty
      ? source.characters.take(maxClusters).toString()
      : excerpt.toString();
}
