import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:path_provider/path_provider.dart';

class ConversationProvider extends ChangeNotifier {
  List<Conversation> _conversations = [];
  Map<String, List<Message>> _messages = {};
  final Map<String, String> _archivedMetadata = {};

  static const undoWindow = Duration(seconds: 5);
  static const _pendingPrefix = 'robotai.pending_delete.';
  final Future<Directory> Function() _documents;
  final Map<String, Timer> _deleteTimers = {};
  Conversation? _lastDeletedConversation;
  List<Message>? _lastDeletedMessages;
  bool _disposed = false;
  late final Future<void> initialized;
  Future<void> _deleteWork = Future.value();
  Future<void> _saveWork = Future.value();

  List<Conversation> get conversations => _conversations;
  List<Conversation> get pinnedConversations =>
      _conversations.where((conv) => conv.isPinned).toList();
  List<Conversation> get unpinnedConversations =>
      _conversations.where((conv) => !conv.isPinned).toList();

  ConversationProvider({Future<Directory> Function()? documents})
    : _documents = documents ?? getApplicationDocumentsDirectory {
    initialized = _loadConversations();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final timer in _deleteTimers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  Future<void> _loadConversations() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList('conversations') ?? [];
    for (final record in raw) {
      final conversation = Conversation.fromJson(jsonDecode(record));
      _conversations.add(conversation);
      // Preserve unrecognized legacy fields/encoding even when an unrelated
      // active chat later causes the conversations list to be rewritten.
      if (conversation.isArchived) _archivedMetadata[conversation.id] = record;
    }
    for (final conversation in _conversations) {
      final messages = prefs.getStringList('messages_${conversation.id}') ?? [];
      _messages[conversation.id] =
          messages.map((json) => Message.fromJson(jsonDecode(json))).toList();
    }
    for (final key
        in prefs
            .getKeys()
            .where((key) => key.startsWith(_pendingPrefix))
            .toList()) {
      final id = key.substring(_pendingPrefix.length);
      // If the app was closed after restore but before clearing the tombstone,
      // the active conversation takes precedence; never delete its images.
      try {
        if (_conversations.any((c) => c.id == id)) {
          await prefs.remove(key);
        } else {
          await _finalizeDelete(id, prefs);
        }
      } catch (_) {
        // Keep the durable marker to retry failed cleanup next launch.
      }
    }
    _changed();
  }

  List<String> _conversationRecords([Conversation? initial]) => [
    ..._conversations.map(
      (c) => _archivedMetadata[c.id] ?? jsonEncode(c.toJson()),
    ),
    if (initial != null) jsonEncode(initial.toJson()),
  ];

  Future<void> _saveConversations({String? messagesFor}) {
    final operation = _saveWork.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      // Snapshot inside the same serialized queue as seeded thread creation.
      // A save queued while a new voice row is being committed cannot later
      // overwrite it with metadata captured before its commit.
      final metadata = _conversationRecords();
      final records =
          messagesFor == null
              ? null
              : (_messages[messagesFor] ?? [])
                  .map((message) => jsonEncode(message.toJson()))
                  .toList();
      if (messagesFor != null &&
          !await prefs.setStringList('messages_$messagesFor', records!)) {
        throw StateError('Không thể lưu tin nhắn.');
      }
      if (!await prefs.setStringList('conversations', metadata)) {
        throw StateError('Không thể lưu các cuộc trò chuyện.');
      }
    });
    _saveWork = operation.catchError((Object _) {});
    return operation;
  }

  Future<Conversation> createConversation({
    required String title,
    required ConversationType type,
    String configId = '',
    String? initialUserMessage,
  }) async {
    if (type != ConversationType.xiaozhi) {
      throw UnsupportedError('Chỉ có thể tạo trò chuyện Xiaozhi.');
    }
    final initial = initialUserMessage?.trim();
    if (initial != null && initial.isEmpty) {
      throw ArgumentError('Tin nhắn đầu tiên không được để trống.');
    }
    await initialized;
    if (_disposed) throw StateError('Đã đóng kho hội thoại.');
    final uuid = const Uuid();
    final conversationId = uuid.v4();
    final now = DateTime.now();

    final newConversation = Conversation(
      id: conversationId,
      title: title,
      type: type,
      configId: configId,
      lastMessageTime: now,
      lastMessage: initial ?? '',
      unreadCount: 0,
      isPinned: false,
    );

    if (initial != null) {
      await _saveSeededConversation(
        newConversation,
        Message(
          id: uuid.v4(),
          conversationId: conversationId,
          role: MessageRole.user,
          content: initial,
          timestamp: now,
          isRead: true,
        ),
      );
      return newConversation;
    }

    _conversations.add(newConversation);
    _messages[newConversation.id] = [];

    await _saveConversations();
    _changed();
    return newConversation;
  }

  Future<void> _saveSeededConversation(
    Conversation conversation,
    Message first,
  ) {
    final operation = _saveWork.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed) throw StateError('Đã đóng kho hội thoại.');
      final messageKey = 'messages_${conversation.id}';
      final oldMetadata = prefs.getStringList('conversations');
      var metadataStarted = false;
      try {
        // SharedPreferences cannot transact across two keys. Write the
        // message before publishing the row, so even an interrupted write
        // cannot expose an empty voice conversation on the next launch.
        if (!await prefs.setStringList(messageKey, [
          jsonEncode(first.toJson()),
        ])) {
          throw StateError('Không thể lưu tin nhắn đầu tiên.');
        }
        metadataStarted = true;
        if (!await prefs.setStringList(
          'conversations',
          _conversationRecords(conversation),
        )) {
          throw StateError('Không thể lưu cuộc trò chuyện mới.');
        }
      } catch (_) {
        var reverted = !metadataStarted;
        if (metadataStarted) {
          try {
            reverted =
                oldMetadata == null
                    ? await prefs.remove('conversations')
                    : await prefs.setStringList('conversations', oldMetadata);
          } catch (_) {
            // Retain the message if metadata could not be rolled back.
          }
        }
        if (reverted) {
          try {
            await prefs.remove(messageKey);
          } catch (_) {
            // An unindexed message is not exposed in the conversation list.
          }
        }
        rethrow;
      }
      _conversations.add(conversation);
      _messages[conversation.id] = [first];
      _changed();
    });
    _saveWork = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> _serializeDeletion(Future<void> Function() action) {
    final operation = _deleteWork.then((_) async {
      await initialized;
      await action();
    });
    _deleteWork = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> _finalizeDelete(String id, SharedPreferences prefs) async {
    if (_conversations.any((conversation) => conversation.id == id)) return;
    // Image folders are allocated by this provider from UUID conversation IDs.
    if (RegExp(
      r'^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$',
    ).hasMatch(id)) {
      final base = await _documents();
      final folder = Directory('${base.path}/conversations/$id');
      if (await FileSystemEntity.type(folder.path, followLinks: false) ==
          FileSystemEntityType.directory) {
        await folder.delete(recursive: true);
      }
    }
    if (!await prefs.remove('messages_$id'))
      throw StateError('Không thể xóa tin nhắn của cuộc trò chuyện.');
    if (!await prefs.remove('$_pendingPrefix$id'))
      throw StateError('Không thể hoàn tất việc dọn dữ liệu trò chuyện.');
  }

  Future<void> deleteConversation(String id) => _serializeDeletion(() async {
    final index = _conversations.indexWhere((c) => c.id == id);
    if (index < 0 || _conversations[index].isArchived) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool('$_pendingPrefix$id', true)) {
      throw StateError('Không thể lên lịch dọn dữ liệu trò chuyện.');
    }
    final conversation = _conversations.removeAt(index);
    final messages = _messages.remove(id);
    try {
      await _saveConversations();
    } catch (_) {
      _conversations.insert(index, conversation);
      if (messages != null) _messages[id] = messages;
      await prefs.remove('$_pendingPrefix$id');
      rethrow;
    }
    _lastDeletedConversation = conversation;
    _lastDeletedMessages = messages;
    if (!_disposed) {
      _deleteTimers[id] = Timer(undoWindow, () {
        _deleteTimers.remove(id);
        unawaited(
          _serializeDeletion(() async {
            if (_lastDeletedConversation?.id == id) {
              _lastDeletedConversation = null;
              _lastDeletedMessages = null;
            }
            await _finalizeDelete(id, prefs);
          }).catchError((Object _) {}),
        );
      });
    }
    _changed();
  });

  Future<void> restoreLastDeletedConversation() => _serializeDeletion(() async {
    final conversation = _lastDeletedConversation;
    if (conversation == null) return;
    final id = conversation.id;
    _conversations.add(conversation);
    _messages[id] = _lastDeletedMessages ?? [];
    try {
      await _saveConversations(messagesFor: id);
    } catch (_) {
      _conversations.remove(conversation);
      _messages.remove(id);
      rethrow;
    }
    _deleteTimers.remove(id)?.cancel();
    _lastDeletedConversation = null;
    _lastDeletedMessages = null;
    await (await SharedPreferences.getInstance()).remove('$_pendingPrefix$id');
    _changed();
  });

  Future<void> togglePinConversation(String id) async {
    await initialized;
    final index = _conversations.indexWhere(
      (conversation) => conversation.id == id,
    );
    if (index != -1 && !_conversations[index].isArchived) {
      final updatedConversation = _conversations[index].copyWith(
        isPinned: !_conversations[index].isPinned,
      );
      final previous = _conversations[index];
      _conversations[index] = updatedConversation;
      try {
        await _saveConversations();
      } catch (_) {
        _conversations[index] = previous;
        rethrow;
      }
      _changed();
    }
  }

  List<Message> getMessages(String conversationId) {
    final messages = _messages[conversationId] ?? const <Message>[];
    // Message lists are replaced, never mutated in place. Keep archive reads
    // immutable without copying the full list for each search or context view.
    return _archivedMetadata.containsKey(conversationId)
        ? UnmodifiableListView(messages)
        : messages;
  }

  Future<void> addMessage({
    required String conversationId,
    required MessageRole role,
    required String content,
    String? id,
    bool isImage = false,
    String? imageLocalPath,
    String? fileId,
  }) async {
    await initialized;
    if (_disposed ||
        !_conversations.any((c) => c.id == conversationId && !c.isArchived)) {
      return;
    }
    final messageId = id ?? const Uuid().v4();

    // 如果是图片消息，确保目录存在
    if (isImage && imageLocalPath != null) {
      try {
        final appDir = await _documents();
        final conversationDir = Directory(
          '${appDir.path}/conversations/$conversationId/images',
        );
        if (!await conversationDir.exists()) {
          await conversationDir.create(recursive: true);
        }

        // 检查图片文件是否存在
        final imageFile = File(imageLocalPath);
        if (!await imageFile.exists()) {}
      } catch (e) {}
    }

    final newMessage = Message(
      id: messageId,
      conversationId: conversationId,
      role: role,
      content: content,
      timestamp: DateTime.now(),
      isRead: role == MessageRole.user,
      isImage: isImage,
      imageLocalPath: imageLocalPath,
      fileId: fileId,
    );

    _messages[conversationId] = [
      ...(_messages[conversationId] ?? []),
      newMessage,
    ];

    // Update conversation last message
    final index = _conversations.indexWhere(
      (conversation) => conversation.id == conversationId,
    );
    if (index != -1) {
      final updatedConversation = _conversations[index].copyWith(
        lastMessage: content,
        lastMessageTime: DateTime.now(),
        unreadCount:
            role == MessageRole.assistant
                ? _conversations[index].unreadCount + 1
                : _conversations[index].unreadCount,
      );
      _conversations[index] = updatedConversation;
    }

    await _saveConversations(messagesFor: conversationId);
    _changed();
  }

  Future<void> markConversationAsRead(String conversationId) async {
    await initialized;
    final index = _conversations.indexWhere(
      (conversation) => conversation.id == conversationId,
    );
    if (index != -1 && !_conversations[index].isArchived) {
      final updatedConversation = _conversations[index].copyWith(
        unreadCount: 0,
      );
      _conversations[index] = updatedConversation;

      // Mark all messages as read
      if (_messages.containsKey(conversationId)) {
        _messages[conversationId] =
            _messages[conversationId]!.map((message) {
              return Message(
                id: message.id,
                conversationId: message.conversationId,
                role: message.role,
                content: message.content,
                timestamp: message.timestamp,
                isRead: true,
                isImage: message.isImage,
                imageLocalPath: message.imageLocalPath,
                fileId: message.fileId,
              );
            }).toList();
      }

      await _saveConversations(messagesFor: conversationId);
      _changed();
    }
  }
}
