import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/screens/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

final _clock = DateTime.utc(2026, 5, 5);
const _contextTitle = 'Ngữ cảnh tin nhắn';
const _entry = Key('home-history-search');
const _input = Key('history-search-input');
const _clear = Key('history-search-clear');
const _results = Key('history-search-results');
const _more = Key('history-search-more');
const _target = Key('history-context-target');
const _empty = Key('history-search-empty');
const _stale = Key('history-context-stale');
const _homeSearch = 'Tìm cuộc trò chuyện';

Finder _hit(int index) => find.byKey(ValueKey('history-search-hit-$index'));

class _NoConnectionCredentials extends MemoryCredentials {
  int accessed = 0;

  Never _reject() {
    accessed++;
    throw StateError('Opening local history must not access credentials.');
  }

  @override
  Future<String?> read(String key) async => _reject();

  @override
  Future<void> write(String key, String value) async => _reject();

  @override
  Future<void> delete(String key) async => _reject();
}

class _Archive {
  _Archive(
    this.id,
    this.title,
    this.entries, {
    this.type = ConversationType.xiaozhi,
  });
  final String id;
  final String title;
  final List<(String, int, String)> entries;
  final ConversationType type;

  DateTime _at(int minute) => _clock.add(Duration(minutes: minute));

  List<String> messages() => [
    for (final (messageId, minute, text) in entries)
      jsonEncode(
        Message(
          id: messageId,
          conversationId: id,
          role: MessageRole.assistant,
          content: text,
          timestamp: _at(minute),
        ).toJson(),
      ),
  ];

  String metadata() {
    final (_, latest, snippet) = entries.last;
    return jsonEncode(
      Conversation(
        id: id,
        title: title,
        type: type,
        configId: 'unavailable-synthetic-profile',
        lastMessage: snippet,
        lastMessageTime: _at(latest),
        unreadCount: 3,
      ).toJson(),
    );
  }
}

class _Fixture {
  _Fixture(this.saved) {
    SharedPreferences.setMockInitialValues(saved);
    profiles = ConfigProvider(credentials: credentials);
    store = ConversationProvider();
  }

  factory _Fixture.seed(List<_Archive> archives) => _Fixture({
    'conversations': [for (final archive in archives) archive.metadata()],
    for (final archive in archives)
      'messages_${archive.id}': archive.messages(),
    'difyConfigs': ['{"id":"stored-dify","name":"Synthetic legacy Dify"}'],
    'minimaxConfigs': [
      '{"id":"stored-minimax","name":"Synthetic legacy MiniMax"}',
    ],
  });

  final Map<String, Object> saved;
  final credentials = _NoConnectionCredentials();
  late final ConfigProvider profiles;
  late final ConversationProvider store;

  Future<void> mount(WidgetTester tester) async {
    addTearDown(store.dispose);
    addTearDown(profiles.dispose);
    await profiles.initialized;
    await store.initialized;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: profiles),
          ChangeNotifierProvider.value(value: store),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unchanged() async {
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), unorderedEquals(saved.keys));
    expect({for (final key in saved.keys) key: prefs.get(key)}, saved);
    expect(credentials.accessed, 0);
  }
}

Future<void> _openSearch(WidgetTester tester) async {
  await tester.tap(find.byKey(_entry));
  await tester.pumpAndSettle();
  expect(find.byKey(_input), findsOneWidget);
}

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(find.byKey(_input), query);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

Future<void> _backFrom(WidgetTester tester, Finder onRoute) async {
  Navigator.of(tester.element(onRoute)).pop();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Home keeps title/snippet search and hands query to old offline history',
    (tester) async {
      final f = _Fixture.seed([
        _Archive('active', 'Kế hoạch đội', [
          ('old', 1, 'Đồ án mùa hè được lưu từ trước'),
          ('new', 2, 'Lời nhắn gần nhất'),
        ]),
        _Archive('other', 'Phòng làm việc', [('latest', 3, 'Tin mới độc lập')]),
      ]);
      await f.mount(tester);
      final home = find.widgetWithText(TextField, _homeSearch);

      await tester.enterText(home, 'KE HOACH');
      await tester.pumpAndSettle();
      expect(find.text('Kế hoạch đội'), findsOneWidget);
      expect(find.text('Phòng làm việc'), findsNothing);
      await tester.enterText(home, 'tin moi doc lap');
      await tester.pumpAndSettle();
      expect(find.text('Phòng làm việc'), findsOneWidget);
      expect(find.text('Kế hoạch đội'), findsNothing);

      final oldQuery = 'ĐO\u0302\u0300 A\u0301N MU\u0300A HE\u0300';
      await tester.enterText(home, oldQuery);
      await tester.pumpAndSettle();
      expect(find.text('Không tìm thấy cuộc trò chuyện'), findsOneWidget);
      expect(find.text('Đồ án mùa hè được lưu từ trước'), findsNothing);

      await _openSearch(tester);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(_input)).controller?.text,
        oldQuery,
      );
      expect(_hit(0), findsOneWidget);
      await tester.tap(_hit(0));
      await tester.pumpAndSettle();
      expect(find.text(_contextTitle), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_target),
          matching: find.text('Đồ án mùa hè được lưu từ trước'),
        ),
        findsOneWidget,
      );
      await _backFrom(tester, find.byKey(_target));

      await _search(tester, 'không có từ khóa nào 772201');
      expect(find.byKey(_empty), findsOneWidget);
      expect(_hit(0), findsNothing);
      await tester.tap(find.byKey(_clear));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(_input)).controller?.text,
        isEmpty,
      );
      expect(_hit(0), findsNothing);
      await _backFrom(tester, find.byKey(_input));
      await tester.tap(find.byTooltip('Xóa tìm kiếm'));
      await tester.pumpAndSettle();
      expect(find.text('Kế hoạch đội'), findsOneWidget);
      expect(find.text('Phòng làm việc'), findsOneWidget);
      await f.unchanged();
    },
  );

  testWidgets(
    'selects exact duplicate occurrence across archive chats, read only',
    (tester) async {
      const duplicate = 'Cùng một nội dung tìm kiếm';
      final f = _Fixture.seed([
        _Archive('archive-d', 'Hồ sơ Dify cũ', [
          ('early-before', 3, 'Mốc sát bản đầu Dify'),
          ('d-early', 4, duplicate),
          ('filler-a', 5, 'Khoảng cách một'),
          ('filler-b', 6, 'Khoảng cách hai'),
          ('filler-c', 7, 'Khoảng cách ba'),
          ('d-late', 12, duplicate),
          ('late-after', 13, 'Mốc sát bản mới Dify'),
        ], type: ConversationType.dify),
        _Archive('archive-m', 'Hồ sơ MiniMax cũ', [
          ('m-before', 8, 'Mốc riêng của MiniMax'),
          ('m-dup', 9, duplicate),
        ], type: ConversationType.minimax),
      ]);
      var networkOpens = 0;
      await HttpOverrides.runZoned(
        () async {
          await f.mount(tester);
          await _openSearch(tester);
          await _search(tester, 'cung mot noi dung tim kiem');

          final markers = [
            'Mốc sát bản mới Dify',
            'Mốc sát bản đầu Dify',
            'Mốc riêng của MiniMax',
          ];
          for (var i = 0; i < markers.length; i++) {
            expect(_hit(i), findsOneWidget);
            await tester.tap(_hit(i));
            await tester.pumpAndSettle();
            expect(find.text(_contextTitle), findsOneWidget);
            expect(
              find.descendant(
                of: find.byKey(_target),
                matching: find.text(duplicate),
              ),
              findsOneWidget,
            );
            expect(find.text(markers[i]), findsOneWidget);
            for (final other in markers.where(
              (marker) => marker != markers[i],
            )) {
              expect(find.text(other), findsNothing);
            }
            expect(find.byType(EditableText), findsNothing);
            expect(find.byIcon(Icons.send), findsNothing);
            expect(find.byTooltip('Gọi thoại Xiaozhi'), findsNothing);
            await _backFrom(tester, find.byKey(_target));
          }

          await f.unchanged();
          expect(networkOpens, 0);
          expect(tester.takeException(), isNull);
        },
        createHttpClient: (_) {
          networkOpens++;
          throw StateError(
            'Offline history must not instantiate HTTP transport.',
          );
        },
      );
    },
  );

  testWidgets(
    'rapid query changes keep latest and Xem thêm reaches older matches',
    (tester) async {
      final f = _Fixture.seed([
        _Archive('paged', 'Nhiều tin nhắn', [
          ('first-only', 1, 'Từ bị thay ngay'),
          for (var i = 0; i < 61; i++)
            ('record-$i', i + 2, 'Dãy trang có kết quả số $i'),
        ]),
      ]);
      await f.mount(tester);
      await _openSearch(tester);
      await tester.enterText(find.byKey(_input), 'tu bi thay ngay');
      await tester.pump(const Duration(milliseconds: 100));
      await _search(tester, 'day trang co ket qua');
      expect(_hit(0), findsOneWidget);
      expect(find.textContaining('Từ bị thay ngay'), findsNothing);

      final scrollable =
          find
              .descendant(
                of: find.byKey(_results),
                matching: find.byType(Scrollable),
              )
              .first;
      for (var page = 0; page < 2; page++) {
        final more = find.byKey(_more);
        await tester.scrollUntilVisible(more, 400, scrollable: scrollable);
        expect(find.text('Xem thêm'), findsOneWidget);
        await tester.tap(more);
        await tester.pumpAndSettle();
      }
      await tester.scrollUntilVisible(_hit(60), 400, scrollable: scrollable);
      await tester.ensureVisible(_hit(60));
      await tester.tap(_hit(60));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(_target),
          matching: find.text('Dãy trang có kết quả số 0'),
        ),
        findsOneWidget,
      );
      await f.unchanged();
    },
  );

  testWidgets(
    'pending deletion invalidates live context; undo restores exact hit',
    (tester) async {
      final f = _Fixture.seed([
        _Archive('removed', 'Chờ xóa', [
          ('pending-message', 1, 'Cụm từ phục hồi'),
        ]),
      ]);
      await f.mount(tester);
      await _openSearch(tester);
      await _search(tester, 'cum tu phuc hoi');
      await tester.tap(_hit(0));
      await tester.pumpAndSettle();
      expect(find.byKey(_target), findsOneWidget);

      await f.store.deleteConversation('removed');
      await tester.pumpAndSettle();
      expect(find.byKey(_stale), findsOneWidget);
      expect(find.byKey(_target), findsNothing);
      await _backFrom(tester, find.byKey(_stale));
      expect(_hit(0), findsNothing);
      expect(find.byKey(_empty), findsOneWidget);

      await f.store.restoreLastDeletedConversation();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(_hit(0), findsOneWidget);
      await tester.tap(_hit(0));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(_target),
          matching: find.text('Cụm từ phục hồi'),
        ),
        findsOneWidget,
      );
      expect(f.credentials.accessed, 0);
    },
  );
}
