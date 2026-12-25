import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/screens/chat_screen.dart';
import 'package:ai_assistant/screens/home_screen.dart';
import 'package:ai_assistant/screens/settings_screen.dart';
import 'package:ai_assistant/screens/xiaozhi_config_selector_screen.dart';
import 'package:ai_assistant/screens/xiaozhi_ota_screen.dart';
import 'package:ai_assistant/services/xiaozhi_ota_service.dart';
import 'package:ai_assistant/widgets/discovery_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

class _Fixture {
  _Fixture(MemoryCredentials credentials)
    : profiles = ConfigProvider(credentials: credentials);

  final ConfigProvider profiles;
  final chats = ConversationProvider();
  final theme = ThemeProvider();

  static Future<_Fixture> create({
    Map<String, Object> saved = const {},
    MemoryCredentials? credentials,
  }) async {
    SharedPreferences.setMockInitialValues(saved);
    final fixture = _Fixture(credentials ?? MemoryCredentials());
    await fixture.profiles.initialized;
    await fixture.chats.initialized;
    addTearDown(fixture.profiles.dispose);
    addTearDown(fixture.chats.dispose);
    addTearDown(fixture.theme.dispose);
    return fixture;
  }

  Future<void> openHome(WidgetTester tester) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: profiles),
          ChangeNotifierProvider.value(value: chats),
          ChangeNotifierProvider.value(value: theme),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }
}

final _newChat = find.byTooltip('Tạo trò chuyện Xiaozhi');

Future<void> _openNew(WidgetTester tester) async {
  await tester.tap(_newChat);
  await tester.pumpAndSettle();
  expect(find.byType(XiaozhiConfigSelectorScreen), findsOneWidget);
  expect(find.text('Chọn loại trò chuyện'), findsNothing);
}

void main() {
  testWidgets('Home is Tin nhắn only; plus never opens the provider picker', (
    tester,
  ) async {
    final f = await _Fixture.create(saved: _retiredProfilePrefs);
    await f.openHome(tester);
    expect(find.text('Tin nhắn'), findsOneWidget);
    expect(find.byType(BottomNavigationBar), findsNothing);
    expect(find.byType(DiscoveryScreen), findsNothing);
    expect(find.text('Khám phá'), findsNothing);
    expect(
      find.byIcon(Icons.settings),
      findsNothing,
    ); // Settings belongs on assistant Home.
    expect(
      find.widgetWithText(TextField, 'Tìm cuộc trò chuyện'),
      findsOneWidget,
    );
    await _openNew(tester);
    expect(find.text('Chưa có hồ sơ Xiaozhi'), findsOneWidget);
    expect(find.text('Kích hoạt qua OTA'), findsOneWidget);
    expect(find.text('Fixture Dify'), findsNothing);
    expect(find.text('Fixture MiniMax'), findsNothing);
    expect(f.chats.conversations, isEmpty);
  });

  testWidgets(
    'empty picker offers OTA, with enrollment still requiring a tap',
    (tester) async {
      final f = await _Fixture.create();
      await f.openHome(tester);
      await _openNew(tester);
      expect(find.byType(XiaozhiOtaScreen), findsNothing);
      await tester.tap(find.text('Kích hoạt qua OTA'));
      await tester.pumpAndSettle();
      expect(find.byType(XiaozhiOtaScreen), findsOneWidget);
      expect(find.byKey(const Key('ota-endpoint')), findsOneWidget);
      expect(find.text('Bắt đầu kích hoạt'), findsOneWidget);
      expect(find.byKey(const Key('ota-activation-code')), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(XiaozhiOtaIdentity.storageKey), isNull);
      expect(f.profiles.xiaozhiConfigs, isEmpty);
      expect(f.chats.conversations, isEmpty);
      Navigator.of(tester.element(find.byType(XiaozhiOtaScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(XiaozhiConfigSelectorScreen), findsOneWidget);
    },
  );

  testWidgets('manual WebSocket remains accessible under Xiaozhi settings', (
    tester,
  ) async {
    final f = await _Fixture.create();
    await f.openHome(tester);
    await _openNew(tester);
    await tester.tap(find.text('Cài đặt WebSocket thủ công'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('Hồ sơ Xiaozhi'), findsOneWidget);
    expect(find.text('Cấu hình thủ công'), findsOneWidget);
    await tester.tap(find.text('Cấu hình thủ công'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsWidgets);
    expect(f.profiles.xiaozhiConfigs, isEmpty);
    expect(f.chats.conversations, isEmpty);
  });

  testWidgets(
    'two profiles: explicitly choosing second creates only that Xiaozhi chat',
    (tester) async {
      Map<String, Object> profile(String id, String name) => {
        'id': id,
        'name': name,
        // Persist a fixture-only invalid scheme so opening ChatScreen cannot
        // dial even if boilerplate status logic tries to connect.
        'websocketUrl': 'fixture://offline.invalid/xiaozhi',
        'macAddress': '02:00:00:00:00:01',
      };
      final f = await _Fixture.create(
        saved: {
          'xiaozhiConfigs': [
            jsonEncode(profile('offline-first', 'Hồ sơ thứ nhất')),
            jsonEncode(profile('offline-second', 'Hồ sơ thứ hai')),
          ],
        },
      );
      await f.openHome(tester);
      await _openNew(tester);
      expect(find.text('Hồ sơ thứ nhất'), findsOneWidget);
      expect(find.text('Hồ sơ thứ hai'), findsOneWidget);
      expect(f.chats.conversations, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('xiaozhi-profile-offline-second')),
      );
      await tester.pumpAndSettle();
      final chat =
          tester.widget<ChatScreen>(find.byType(ChatScreen)).conversation;
      expect(chat.type, ConversationType.xiaozhi);
      expect(chat.configId, 'offline-second');
      expect(f.chats.conversations, hasLength(1));
      expect(f.chats.getMessages(chat.id), isEmpty);
      Navigator.of(tester.element(find.byType(ChatScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(XiaozhiConfigSelectorScreen), findsNothing);
    },
  );

  testWidgets('Dify and MiniMax archives are byte-preserved, local and read-only', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('robotai-archive-');
    addTearDown(() => folder.deleteSync(recursive: true));
    const titles = {
      ConversationType.dify: 'Bản ghi công việc Dify',
      ConversationType.minimax: 'Bản ghi công việc MiniMax',
    };
    const searches = {
      ConversationType.dify: 'tai lieu do an',
      ConversationType.minimax: 'tai lieu thang nay',
    };
    const snippets = {
      ConversationType.dify: 'Tài liệu đồ án',
      ConversationType.minimax: 'Tài liệu tháng này',
    };
    final clock = DateTime.utc(2026, 12, 20, 7);
    final files = <ConversationType, File>{};
    // Valid 1x1 PNG: fixture data only; no external asset or network decoder.
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgbfj/HwAElgKEnA8/GwAAAABJRU5ErkJggg==',
    );
    final saved = <String, Object>{..._retiredProfilePrefs};
    const originalXiaozhiId = 'already-present-xiaozhi';
    final rawConversations = <String>[];
    saved['xiaozhiConfigs'] = [
      jsonEncode({
        'id': 'active-xiaozhi-profile',
        'name': 'Robot thử nghiệm đang dùng',
        'websocketUrl': 'wss://active-xiaozhi.invalid/ws',
        'macAddress': 'fixture-device',
      }),
    ];
    for (final type in titles.keys) {
      final id = _archiveId(type);
      final file = File(
        '${folder.path}/conversations/$id/images/attachment.png',
      );
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(png);
      files[type] = file;
      final archive = Conversation(
        id: id,
        title: titles[type]!,
        type: type,
        configId: 'stored-${type.name}-profile',
        lastMessageTime: clock,
        lastMessage: snippets[type]!,
        unreadCount: 3,
        isPinned: type == ConversationType.dify,
      );
      rawConversations.add(
        const JsonEncoder.withIndent(
          '  ',
        ).convert({...archive.toJson(), 'old_format_field': true}),
      );
      final archiveEntries = [
        Message(
          id: '${type.name}-image',
          conversationId: id,
          role: MessageRole.user,
          content: 'Ảnh lưu ${type.name}',
          timestamp: clock,
          isImage: true,
          imageLocalPath: file.path,
          fileId: 'legacy-file-inactive',
        ),
        if (type == ConversationType.minimax)
          Message(
            id: 'missing-local-archive-image',
            conversationId: id,
            role: MessageRole.user,
            content: 'Tệp ảnh không còn',
            timestamp: clock,
            isImage: true,
            imageLocalPath: '${file.parent.path}/fixture-missing.png',
            fileId: 'fixture-remote-id-must-not-be-used',
          ),
        Message(
          id: '${type.name}-answer',
          conversationId: id,
          role: MessageRole.assistant,
          content: snippets[type]!,
          timestamp: clock.add(const Duration(seconds: 1)),
        ),
      ];
      saved['messages_$id'] =
          archiveEntries.map((m) => jsonEncode(m.toJson())).toList();
    }
    saved['conversations'] = [
      ...rawConversations,
      jsonEncode(
        Conversation(
          id: originalXiaozhiId,
          title: 'Cuộc trò chuyện Xiaozhi cũ',
          type: ConversationType.xiaozhi,
          configId: 'active-xiaozhi-profile',
          lastMessageTime: clock,
          lastMessage: 'Xin chào từ trước khi nâng cấp',
        ).toJson(),
      ),
    ];
    saved['messages_$originalXiaozhiId'] = [
      jsonEncode(
        Message(
          id: 'existing-xiaozhi-message',
          conversationId: originalXiaozhiId,
          role: MessageRole.assistant,
          content: 'Xin chào từ trước khi nâng cấp',
          timestamp: clock,
        ).toJson(),
      ),
    ];
    saved['robotai.dify.stored-dify-profile.${_archiveId(ConversationType.dify)}'] =
        'legacy-dify-server-conversation-id';

    final credentials = _ArchiveCredentialProbe();
    final storedSecure = {
      'robotai.difyConfigs.stored-dify-profile': 'fixture-retired-secure-a',
      'robotai.minimaxConfigs.stored-minimax-profile':
          'fixture-retired-secure-b',
    };
    credentials.values.addAll({
      ...storedSecure,
      _ArchiveCredentialProbe.activeKey: 'synthetic-active-profile-secret',
    });
    var networkAttempts = 0;
    await HttpOverrides.runZoned(
      () async {
        final f = await _Fixture.create(saved: saved, credentials: credentials);
        final prefs = await SharedPreferences.getInstance();
        void expectArchiveUnchanged() {
          expect({for (final key in saved.keys) key: prefs.get(key)}, saved);
          expect(prefs.getKeys(), unorderedEquals(saved.keys));
          expect(credentials.retiredCalls, 0);
          expect(credentials.activeReads, 1);
          expect(credentials.values, {
            ...storedSecure,
            _ArchiveCredentialProbe.activeKey:
                'synthetic-active-profile-secret',
          });
          for (final file in files.values) {
            expect(file.readAsBytesSync(), png);
          }
        }

        await f.openHome(tester);
        expect(f.profiles.loadFailed, isFalse);
        expect(f.profiles.xiaozhiConfigs.single.id, 'active-xiaozhi-profile');
        expect(
          f.chats.getMessages(originalXiaozhiId).single.id,
          'existing-xiaozhi-message',
        );
        expectArchiveUnchanged();
        for (final type in titles.keys) {
          // Search the conversation's stored Vietnamese snippet, not a live provider.
          final searchBar = find.widgetWithText(
            TextField,
            'Tìm cuộc trò chuyện',
          );
          await tester.enterText(searchBar, searches[type]!);
          await tester.pumpAndSettle();
          expect(find.text(titles[type]!), findsOneWidget);
          final other = titles.keys.singleWhere((entry) => entry != type);
          expect(find.text(titles[other]!), findsNothing);
          await tester.tap(find.text(titles[type]!));
          await tester.pumpAndSettle();
          final banner = find.text('Cuộc trò chuyện cũ chỉ đọc');
          expect(banner, findsOneWidget);
          expect(find.text(snippets[type]!), findsOneWidget);
          expect(find.text('Ảnh lưu ${type.name}'), findsOneWidget);
          expect(
            find.byWidgetPredicate((widget) {
              return widget is Image &&
                  widget.image is FileImage &&
                  (widget.image as FileImage).file.path == files[type]!.path;
            }),
            findsOneWidget,
          );
          expect(find.text('Không thể tải ảnh'), findsNothing);
          expect(
            find.text('Ảnh đã bị xóa'),
            type == ConversationType.minimax ? findsOneWidget : findsNothing,
          );
          expect(find.byType(EditableText), findsNothing);
          expect(find.byIcon(Icons.send), findsNothing);
          expect(find.byTooltip('Gọi thoại Xiaozhi'), findsNothing);
          expect(find.byTooltip('Bắt đầu trò chuyện mới'), findsNothing);
          expect(find.text('Thử lại'), findsNothing);
          expect(
            find.byWidgetPredicate((widget) => widget is PopupMenuButton),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
          expectArchiveUnchanged();
          Navigator.of(tester.element(banner)).pop();
          await tester.pumpAndSettle();
        }
        for (final type in titles.keys) {
          await expectLater(
            f.chats.createConversation(title: 'Không tạo chat cũ', type: type),
            throwsUnsupportedError,
          );
          final id = _archiveId(type);
          // The repository boundary remains read-only even when called directly.
          await f.chats.markConversationAsRead(id);
          await f.chats.togglePinConversation(id);
          await f.chats.deleteConversation(id);
          await f.chats.addMessage(
            conversationId: id,
            role: MessageRole.user,
            content: 'blocked archive write',
          );
        }
        expectArchiveUnchanged();
        await f.chats.togglePinConversation(originalXiaozhiId);
        expect(
          f.chats.conversations
              .singleWhere((c) => c.id == originalXiaozhiId)
              .isPinned,
          isTrue,
        );
        // Legitimate Xiaozhi writes must preserve exact serialized archive rows.
        await f.chats.createConversation(
          title: 'Cuộc trò chuyện Xiaozhi mới',
          type: ConversationType.xiaozhi,
        );
        final mixedRows = prefs.getStringList('conversations')!;
        expect(mixedRows, containsAllInOrder(rawConversations));
        final untouched = saved.keys.where((key) => key != 'conversations');
        expect(
          {for (final key in untouched) key: prefs.get(key)},
          {for (final key in untouched) key: saved[key]},
        );
        final reopened = ConversationProvider();
        addTearDown(reopened.dispose);
        await reopened.initialized;
        for (final type in titles.keys) {
          final id = _archiveId(type);
          final row = reopened.conversations.singleWhere((c) => c.id == id);
          expect(row.type, type);
          expect(row.configId, 'stored-${type.name}-profile');
          expect(row.unreadCount, 3);
          expect(row.isPinned, type == ConversationType.dify);
          expect(reopened.getMessages(id).last.content, snippets[type]);
          expect(
            reopened.getMessages(id).first.imageLocalPath,
            files[type]!.path,
          );
          expect(files[type]!.readAsBytesSync(), png);
        }
        expect(prefs.getStringList('conversations'), mixedRows);
        expect(credentials.retiredCalls, 0);
        expect(credentials.activeReads, 1);
        expect(credentials.values, {
          ...storedSecure,
          _ArchiveCredentialProbe.activeKey: 'synthetic-active-profile-secret',
        });
        expect(networkAttempts, 0);
      },
      createHttpClient: (_) {
        networkAttempts++;
        throw StateError('The archive must not instantiate an HTTP client.');
      },
    );
  });
}

const _retiredProfilePrefs = <String, Object>{
  'difyConfig':
      '{"apiKey":"fixture-retired-legacy","apiUrl":"https://retired.invalid"}',
  'difyConfigs': [
    '{"id":"stored-dify-profile","name":"Fixture Dify","apiKey":"fixture-retired-list","apiUrl":"https://retired.invalid"}',
  ],
  'minimaxConfigs': [
    '{"id":"stored-minimax-profile","name":"Fixture MiniMax","apiKey":"fixture-retired-list","model":"fixture"}',
  ],
};

String _archiveId(ConversationType type) => '${type.name}-archive-fixture';

class _ArchiveCredentialProbe extends MemoryCredentials {
  static const activeKey = 'robotai.xiaozhiConfigs.active-xiaozhi-profile';
  int retiredCalls = 0;
  int activeReads = 0;

  Never _fail() {
    retiredCalls++;
    throw StateError('Archive boot/open accessed retired credential storage.');
  }

  @override
  Future<String?> read(String key) async {
    if (key != activeKey) return _fail();
    activeReads++;
    return super.read(key);
  }

  @override
  Future<void> write(String key, String value) async => _fail();
  @override
  Future<void> delete(String key) async => _fail();
}
