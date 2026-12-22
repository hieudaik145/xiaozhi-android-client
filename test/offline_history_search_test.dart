import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/utils/offline_history_search.dart';
import 'package:flutter_test/flutter_test.dart';

Conversation _chat(String id) => Conversation(
  id: id,
  title: 'Chat $id',
  type: ConversationType.dify,
  lastMessage: '',
  lastMessageTime: DateTime.utc(2025),
);

Message _message(
  String text, {
  String chat = 'a',
  String id = 'same',
  MessageRole role = MessageRole.user,
  bool image = false,
}) => Message(
  id: id,
  conversationId: chat,
  role: role,
  content: text,
  timestamp: DateTime.utc(2025, 1, 2),
  isImage: image,
  imageLocalPath: image ? 'private-fixture.jpg' : null,
);

void main() {
  test(
    'folds composed and decomposed Vietnamese, case and keyboard spacing',
    () {
      expect(normalizeVietnameseSearch('  ĐIỆN\nTHOẠI 🧪 '), 'dien thoai 🧪');
      expect(
        normalizeVietnameseSearch('Đie\u0323\u0302n\tthoa\u0323i'),
        'dien thoai',
      );
      expect(normalizeVietnameseSearch(' \n\r\u0301\t'), isEmpty);
    },
  );

  test('finds earlier messages and excerpts around the actual match', () async {
    final text = '${List.filled(140, '👩‍💻').join()}\n\nĐiện\n\n\nthoại cũ';
    final old = _message(text);
    final last = _message(
      'Latest row does not match',
      role: MessageRole.assistant,
    );
    final a = _chat('a');
    final page =
        await HistorySearchCursor(
          query: 'dien thoai',
          conversations: [a],
          messagesFor: (_) => [old, last],
        ).nextPage();
    final hit = page.hits.single;
    expect(hit.conversationTitle, a.title);
    expect(hit.timestamp, old.timestamp);
    expect(hit.snippet, startsWith('…'));
    expect(hit.snippet, contains('Điện thoại cũ'));
    expect(hit.snippet, isNot(contains('\n')));
    expect(hit.snippet, isNot(contains('\uFFFD')));
    expect(hit.snippet.length, lessThan(text.length));
    expect(page.hasMore, isFalse);
  });

  test(
    'does not index provider/system/image fields or generated markers',
    () async {
      final rows = [
        _message('needle', role: MessageRole.system),
        _message('needle', image: true),
        _message('[Đang tải ảnh lên... needle]'),
        _message('Đã xảy ra lỗi: needle', role: MessageRole.assistant),
        _message('发生错误: needle', role: MessageRole.assistant),
        _message('needle user'),
        _message('needle assistant', role: MessageRole.assistant),
        _message('needle foreign list', chat: 'other'),
      ];
      final hits =
          (await HistorySearchCursor(
                query: 'needle',
                conversations: [_chat('a')],
                messagesFor: (_) => rows,
              ).nextPage())
              .hits;
      expect(hits.map((item) => item.snippet), [
        'needle assistant',
        'needle user',
      ]);
      expect(searchableHistoryText(rows[1]), isNull);
      expect(searchableHistoryText(rows[2]), isNull);
      expect(searchableHistoryText(rows[4]), isNull);
    },
  );

  test(
    'uses original positions and object identity with duplicate IDs',
    () async {
      final first = _message('needle 1');
      final second = _message('needle 2');
      final third = _message('needle 3', chat: 'b');
      final left = _message('prior');
      final right = _message('later');
      final a = _chat('a'), b = _chat('b');
      var aRows = [left, first, second, right];
      final requests = <String>[];
      List<Message> messagesFor(String id) {
        requests.add(id);
        return id == 'a' ? aRows : [third];
      }

      final page =
          await HistorySearchCursor(
            query: 'needle',
            conversations: [a, b],
            messagesFor: messagesFor,
          ).nextPage();
      expect(page.hits.map((item) => item.snippet), [
        'needle 2',
        'needle 1',
        'needle 3',
      ]);
      final hit = page.hits.first;
      requests.clear();
      final context = resolveHistoryHit(hit, [a, b], messagesFor)!;
      expect(requests, ['a']); // Do not refetch other chats on tap.
      expect(context.conversation, same(a));
      expect(context.target, same(second));
      expect(context.before, [left, first]);
      expect(context.after, [right]);

      aRows = [left, second, first, right];
      expect(resolveHistoryHit(hit, [a, b], messagesFor), isNull);
      aRows = [left, first, _message('needle 2'), right];
      expect(resolveHistoryHit(hit, [a, b], messagesFor), isNull);
      aRows = [left, first, second, right];
      expect(resolveHistoryHit(hit, [b], messagesFor), isNull);
      expect(resolveHistoryHit(hit, [a, a, b], messagesFor), isNull);
    },
  );

  test(
    'coalesces pagination without revisiting or truncating older rows',
    () async {
      final source = List.generate(103, (i) => _message('needle $i'));
      var reads = 0;
      final cursor = HistorySearchCursor(
        query: 'needle',
        conversations: [_chat('a')],
        messagesFor: (_) {
          reads++;
          return source;
        },
        pageSize: 7,
      );
      final first = cursor.nextPage();
      expect(cursor.nextPage(), same(first));
      var page = await first;
      final all = [...page.hits];
      while (page.hasMore) {
        page = await cursor.nextPage();
        all.addAll(page.hits);
      }
      expect(reads, 1);
      expect(all.map((hit) => hit.snippet), [
        for (var i = 102; i >= 0; i--) 'needle $i',
      ]);
      expect((await cursor.nextPage()).hits, isEmpty);
    },
  );

  test('invalid or blank keyboard input performs no provider reads', () async {
    for (final query in ['', '\r\t\u0301 ']) {
      final page =
          await HistorySearchCursor(
            query: query,
            conversations: [_chat('a')],
            messagesFor: (_) => throw StateError('No read expected'),
          ).nextPage();
      expect(page.hits, isEmpty);
      expect(page.hasMore, isFalse);
    }
  });

  test(
    'no-match scan yields across thousands of empty chats and can cancel',
    () async {
      final chats = List.generate(3000, (i) => _chat('c$i'));
      var reads = 0;
      var current = true;
      final cursor = HistorySearchCursor(
        query: 'needle',
        conversations: chats,
        messagesFor: (_) {
          reads++;
          return const [];
        },
      );
      final pending = cursor.nextPage(isCurrent: () => current);
      await Future<void>.delayed(Duration.zero);
      current = false;
      final page = await pending;
      expect(reads, lessThan(chats.length));
      expect(page.hits, isEmpty);
      expect(page.hasMore, isFalse);
      expect((await cursor.nextPage()).hits, isEmpty);
    },
  );

  test(
    'cancellation discards partial pages and no-match scan yields inside one chat',
    () async {
      final source = [
        for (var i = 0; i < 4000; i++) _message('noise $i'),
        _message('needle partial'),
      ];
      var current = true;
      final cursor = HistorySearchCursor(
        query: 'needle',
        conversations: [_chat('a')],
        messagesFor: (_) => source,
      );
      final pending = cursor.nextPage(isCurrent: () => current);
      await Future<void>.delayed(Duration.zero);
      current = false;
      expect((await pending).hits, isEmpty);
    },
  );
}
