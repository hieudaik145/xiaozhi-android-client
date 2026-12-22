import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/services/voice_home_history.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Locked transitive dependency used only to inject a failing storage backend.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

XiaozhiConfig _profile(String id) => XiaozhiConfig(
  id: id,
  name: 'Trợ lý $id',
  websocketUrl: 'wss://synthetic.invalid/xiaozhi/',
  macAddress: 'fake-device',
  token: 'fake',
);

XiaozhiServiceEvent _speech(XiaozhiCaptionSpeaker role, String text) =>
    XiaozhiServiceEvent(
      XiaozhiServiceEventType.voiceCaption,
      XiaozhiVoiceCaption(role, text),
    );

const _listening = XiaozhiServiceEvent(
  XiaozhiServiceEventType.autoVoicePhase,
  XiaozhiAutoVoicePhase.listening,
);
const _interrupted = XiaozhiServiceEvent(
  XiaozhiServiceEventType.autoVoicePhase,
  XiaozhiAutoVoicePhase.interrupted,
);
const _user = XiaozhiCaptionSpeaker.user;
const _assistant = XiaozhiCaptionSpeaker.assistant;

String _map(String profile) =>
    'robotai.voiceHome.thread.${Uri.encodeComponent(profile)}';

Conversation _old(String id, String owner, ConversationType type) =>
    Conversation(
      id: id,
      title: id,
      type: type,
      configId: owner,
      lastMessageTime: DateTime.utc(2025),
      lastMessage: '',
    );

class _BlockingStore extends InMemorySharedPreferencesStore {
  _BlockingStore() : super.empty();

  bool failMetadata = false;
  bool failFirstMessage = false;
  Completer<void>? blockMetadata;
  final enteredMetadata = Completer<void>();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.conversations') {
      if (blockMetadata case final block?) {
        blockMetadata = null;
        if (!enteredMetadata.isCompleted) enteredMetadata.complete();
        await block.future;
      }
      if (failMetadata) {
        failMetadata = false;
        return false;
      }
    }
    if (key.startsWith('flutter.messages_') && failFirstMessage) {
      failFirstMessage = false;
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late ConversationProvider store;
  late VoiceHomeHistory history;
  final profile = _profile('alpha');

  Future<void> open({
    Map<String, Object> initial = const {},
    _BlockingStore? backend,
  }) async {
    SharedPreferences.setMockInitialValues(initial);
    if (backend != null) SharedPreferencesStorePlatform.instance = backend;
    prefs = await SharedPreferences.getInstance();
    store = ConversationProvider(
      documents:
          () async =>
              throw const FileSystemException(
                'Synthetic test does not use files',
              ),
    );
    await store.initialized;
    history = VoiceHomeHistory(store, prefs);
    addTearDown(history.dispose);
    addTearDown(store.dispose);
  }

  List<Message> messages(String profileId) {
    final thread = prefs.getString(_map(profileId))!;
    return store.getMessages(thread);
  }

  test(
    'idle, LLM, blanks and assistant-only captions never allocate a thread',
    () async {
      await open();
      history.accept(profile, _listening);
      history.accept(
        profile,
        _speech(_assistant, 'Phản hồi trước lượt của bạn.'),
      );
      history.accept(profile, _speech(_user, '  \n  '));
      history.accept(
        profile,
        const XiaozhiServiceEvent(
          XiaozhiServiceEventType.textMessage,
          'Fallback',
        ),
      );
      history.resetSession();
      await history.settled;
      expect(store.conversations, isEmpty);
      expect(prefs.getKeys(), isEmpty);
    },
  );

  test(
    'one mapped thread for accepted turns; duplicate caption per turn not saved',
    () async {
      await open();
      history.accept(profile, _speech(_user, '  Xin chào!  '));
      history.accept(profile, _speech(_user, 'Xin chào!'));
      history.accept(profile, _speech(_assistant, 'Chào bạn.'));
      history.accept(profile, _speech(_assistant, 'Chào bạn.'));
      history.accept(profile, _speech(_assistant, 'Bạn khỏe không?'));
      history.accept(profile, _listening);
      history.accept(profile, _speech(_assistant, 'Gói tới muộn.'));
      history.accept(profile, _speech(_user, 'Xin chào!'));
      await history.settled;

      expect(store.conversations.single.configId, profile.id);
      final entries = messages(profile.id);
      expect(entries.map((m) => m.role), [
        MessageRole.user,
        MessageRole.assistant,
        MessageRole.assistant,
        MessageRole.user,
      ]);
      expect(entries.map((m) => m.content), [
        'Xin chào!',
        'Chào bạn.',
        'Bạn khỏe không?',
        'Xin chào!',
      ]);
      expect(entries.map((m) => m.id).toSet(), hasLength(4));
      expect(store.conversations.single.lastMessage, 'Xin chào!');
    },
  );

  test(
    'stable mapping survives fresh controller and profiles do not cross',
    () async {
      await open();
      final beta = _profile('beta');
      history.accept(profile, _speech(_user, 'Một'));
      await history.settled;
      final originalId = prefs.getString(_map(profile.id));

      final fresh = ConversationProvider();
      addTearDown(fresh.dispose);
      await fresh.initialized;
      final afterRestart = VoiceHomeHistory(fresh, prefs);
      addTearDown(afterRestart.dispose);
      afterRestart.accept(profile, _speech(_user, 'Hai'));
      afterRestart.accept(
        beta,
        _speech(_assistant, 'Không được gán cho alpha'),
      );
      afterRestart.accept(beta, _speech(_user, 'Khác hồ sơ'));
      afterRestart.accept(beta, _speech(_assistant, 'Phản hồi hồ sơ beta'));
      await afterRestart.settled;

      expect(prefs.getString(_map(profile.id)), originalId);
      final betaId = prefs.getString(_map(beta.id));
      expect(betaId, isNot(originalId));
      expect(fresh.conversations, hasLength(2));
      expect(fresh.getMessages(originalId!).map((m) => m.content), [
        'Một',
        'Hai',
      ]);
      expect(fresh.getMessages(betaId!).map((m) => m.content), [
        'Khác hồ sơ',
        'Phản hồi hồ sơ beta',
      ]);
    },
  );

  test(
    'mapping to legacy and mapping to another profile are both rejected',
    () async {
      final other = _old('other', 'beta', ConversationType.xiaozhi);
      final archived = _old('archive', 'beta', ConversationType.dify);
      final old = jsonEncode({
        ...archived.toJson(),
        'legacy': 'preserve exactly',
      });
      final oldMessage = jsonEncode(
        Message(
          id: 'old-message',
          conversationId: archived.id,
          role: MessageRole.assistant,
          content: 'Lịch sử cũ duy nhất.',
          timestamp: DateTime.utc(2025),
        ).toJson(),
      );
      await open(
        initial: {
          'conversations': [jsonEncode(other.toJson()), old],
          'messages_archive': [oldMessage],
          _map(profile.id): other.id,
          _map('beta'): archived.id,
        },
      );
      history.accept(profile, _speech(_user, 'Nội dung riêng'));
      history.accept(_profile('beta'), _speech(_user, 'Hồ sơ thứ hai'));
      await history.settled;
      expect(store.conversations, hasLength(4));
      expect(prefs.getString(_map(profile.id)), isNot(other.id));
      expect(prefs.getString(_map('beta')), isNot(archived.id));
      expect(store.getMessages(other.id), isEmpty);
      expect(prefs.getStringList('conversations'), contains(old));
      expect(prefs.getStringList('messages_archive'), [oldMessage]);
    },
  );

  test('ambiguous stored IDs cannot modify a legacy row', () async {
    final legacy = _old('duplicate', profile.id, ConversationType.dify);
    final active = _old('duplicate', profile.id, ConversationType.xiaozhi);
    final rawLegacy = jsonEncode(legacy.toJson());
    await open(
      initial: {
        'conversations': [rawLegacy, jsonEncode(active.toJson())],
        _map(profile.id): 'duplicate',
      },
    );
    history.accept(profile, _speech(_user, 'Nội dung mới'));
    await history.settled;
    expect(prefs.getString(_map(profile.id)), isNot('duplicate'));
    expect(prefs.getStringList('conversations'), contains(rawLegacy));
    expect(store.getMessages('duplicate'), isEmpty);
    expect(messages(profile.id).single.content, 'Nội dung mới');
  });

  test(
    'paused or interrupted turn rejects future replies but preserves queued history',
    () async {
      await open();
      history.accept(profile, _speech(_user, 'Một lượt đã nhận'));
      history.resetSession();
      history.accept(profile, _speech(_assistant, 'Gói cũ'));
      history.accept(profile, _speech(_user, 'Lượt mới'));
      history.accept(profile, _speech(_assistant, 'Phản hồi đã nhận'));
      history.accept(profile, _interrupted);
      history.accept(profile, _speech(_assistant, 'Gói cũ nữa'));
      history.dispose();
      history.accept(profile, _speech(_user, 'Đã đóng'));
      await history.settled;
      expect(messages(profile.id).map((m) => m.content), [
        'Một lượt đã nhận',
        'Lượt mới',
        'Phản hồi đã nhận',
      ]);
    },
  );

  test(
    'a removed conversation is not resurrected by an assistant caption',
    () async {
      await open();
      history.accept(profile, _speech(_user, 'Nói trước khi xóa'));
      await history.settled;
      final oldId = prefs.getString(_map(profile.id))!;
      await store.deleteConversation(oldId);
      history.accept(profile, _speech(_assistant, 'Muộn sau khi xóa'));
      await history.settled;
      expect(store.conversations, isEmpty);
      history.accept(profile, _listening);
      history.accept(profile, _speech(_user, 'Nói sau khi xóa'));
      await history.settled;
      expect(store.conversations.single.id, isNot(oldId));
      expect(messages(profile.id).single.content, 'Nói sau khi xóa');
    },
  );

  for (final failedPart in ['message', 'metadata']) {
    test('first $failedPart write failure publishes no empty thread', () async {
      final backend = _BlockingStore();
      await open(backend: backend);
      final existing = await store.createConversation(
        title: 'Cuộc khác',
        type: ConversationType.xiaozhi,
        configId: 'other',
      );
      final originalIndex = prefs.getStringList('conversations');
      final originalKeys = prefs.getKeys();
      backend.failFirstMessage = failedPart == 'message';
      backend.failMetadata = failedPart == 'metadata';
      history.accept(profile, _speech(_user, 'Mạng thử lỗi'));
      history.accept(profile, _speech(_assistant, 'Phản hồi không có lượt'));
      await history.settled;
      expect(store.conversations.single.id, existing.id);
      expect(prefs.getStringList('conversations'), originalIndex);
      expect(prefs.getKeys(), unorderedEquals(originalKeys));

      history.accept(profile, _listening);
      history.accept(profile, _speech(_user, 'Thử lại bằng lượt mới'));
      await history.settled;
      expect(store.conversations, hasLength(2));
      expect(messages(profile.id).single.content, 'Thử lại bằng lượt mới');
    });
  }

  test('concurrent queued save cannot overwrite newly seeded row', () async {
    final backend = _BlockingStore();
    await open(backend: backend);
    final existing = await store.createConversation(
      title: 'Cuộc khác',
      type: ConversationType.xiaozhi,
      configId: 'other',
    );
    final block = Completer<void>();
    backend.blockMetadata = block;
    history.accept(profile, _speech(_user, 'Tin nhắn đầu'));
    await backend.enteredMetadata.future;
    expect(store.conversations.single.id, existing.id); // No half-built row.
    final pin = store.togglePinConversation(existing.id);
    block.complete();
    await history.settled;
    await pin;
    final records =
        prefs
            .getStringList('conversations')!
            .map((raw) => Conversation.fromJson(jsonDecode(raw)))
            .toList();
    expect(records, hasLength(2));
    expect(records.firstWhere((c) => c.id == existing.id).isPinned, isTrue);
    expect(
      records.firstWhere((c) => c.configId == profile.id).lastMessage,
      'Tin nhắn đầu',
    );
  });
}
