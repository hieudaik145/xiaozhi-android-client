import 'package:shared_preferences/shared_preferences.dart';

import '../models/conversation.dart';
import '../models/message.dart';
import '../models/xiaozhi_config.dart';
import '../providers/conversation_provider.dart';
import 'xiaozhi_service.dart';

/// Stores only accepted Home voice captions, not network/session metadata.
/// A thread is allocated only once the server recognized the first utterance.
class VoiceHomeHistory {
  VoiceHomeHistory(this._conversations, this._preferences);

  final ConversationProvider _conversations;
  final SharedPreferences _preferences;
  final _mappedIds = <String, String>{};
  Future<void> _pending = Future.value();
  _VoiceHistoryTurn? _turn;
  bool _closed = false;

  /// Exposed for deterministic local validation and graceful handoff.
  Future<void> get settled => _pending;

  void accept(XiaozhiConfig profile, XiaozhiServiceEvent event) {
    if (_closed || profile.id.trim().isEmpty) return;
    if (event.type == XiaozhiServiceEventType.autoVoicePhase) {
      if (event.data == XiaozhiAutoVoicePhase.listening ||
          event.data == XiaozhiAutoVoicePhase.interrupted) {
        resetSession();
      }
      return;
    }
    if (event.type != XiaozhiServiceEventType.voiceCaption ||
        event.data is! XiaozhiVoiceCaption) {
      return;
    }
    final caption = event.data! as XiaozhiVoiceCaption;
    final text = caption.text.trim();
    if (text.isEmpty) return;

    switch (caption.speaker) {
      case XiaozhiCaptionSpeaker.user:
        // Consecutive STT repeats for one turn are ignored. Once the service
        // re-arms, the same phrase is eligible again as a new user turn.
        if (_turn?.profileId == profile.id && _turn?.userText == text) return;
        final turn = _VoiceHistoryTurn(profile.id, text);
        _turn = turn;
        final title = profile.name.trim();
        _enqueue(() => _recordUser(turn, title.isEmpty ? 'Xiaozhi' : title));
      case XiaozhiCaptionSpeaker.assistant:
        final turn = _turn;
        if (turn == null ||
            turn.profileId != profile.id ||
            turn.lastAssistantText == text) {
          return;
        }
        turn.lastAssistantText = text;
        _enqueue(() => _recordAssistant(turn, text));
    }
  }

  /// Future events cannot attach to an old turn after a pause or profile
  /// change. Already accepted utterances keep their original place in queue.
  void resetSession() => _turn = null;

  void dispose() {
    _closed = true;
    resetSession();
  }

  void _enqueue(Future<void> Function() action) {
    _pending = _pending.then((_) => action()).catchError((Object _) {
      // A history storage error must not affect capture or playback, and must
      // not print message text or profile information.
    });
  }

  Conversation? _eligible(String profileId, String? threadId) {
    if (threadId == null || threadId.isEmpty) return null;
    // A damaged store can contain duplicate IDs. addMessage addresses by ID
    // alone, so never let an ambiguous match modify an archived or wrong row.
    final matches = _conversations.conversations.where(
      (thread) => thread.id == threadId,
    );
    final iterator = matches.iterator;
    if (!iterator.moveNext()) return null;
    final thread = iterator.current;
    if (iterator.moveNext() ||
        thread.type != ConversationType.xiaozhi ||
        thread.configId != profileId) {
      return null;
    }
    return thread;
  }

  String? _preferredId(String profileId, String key) {
    if (_mappedIds[profileId] case final id?) return id;
    // Ignore an invalid setting without looking up arbitrary chat history.
    try {
      return _preferences.getString(key);
    } on TypeError {
      return null;
    }
  }

  Future<void> _recordUser(_VoiceHistoryTurn turn, String title) async {
    await _conversations.initialized;
    final key =
        'robotai.voiceHome.thread.${Uri.encodeComponent(turn.profileId)}';
    final existing = _eligible(
      turn.profileId,
      _preferredId(turn.profileId, key),
    );
    if (existing != null) {
      await _conversations.addMessage(
        conversationId: existing.id,
        role: MessageRole.user,
        content: turn.userText,
      );
      turn.threadId = _eligible(turn.profileId, existing.id)?.id;
      return;
    }

    final created = await _conversations.createConversation(
      title: title,
      type: ConversationType.xiaozhi,
      configId: turn.profileId,
      initialUserMessage: turn.userText,
    );
    if (_eligible(turn.profileId, created.id) == null) return;
    turn.threadId = _mappedIds[turn.profileId] = created.id;

    // An already recorded user message remains usable this app session even if
    // the narrow mapping preference fails. Only the conversation ID is stored.
    await _preferences.setString(key, created.id);
  }

  Future<void> _recordAssistant(_VoiceHistoryTurn turn, String text) async {
    final thread = _eligible(turn.profileId, turn.threadId);
    if (thread == null) return;
    await _conversations.addMessage(
      conversationId: thread.id,
      role: MessageRole.assistant,
      content: text,
    );
  }
}

class _VoiceHistoryTurn {
  _VoiceHistoryTurn(this.profileId, this.userText);
  final String profileId;
  final String userText;
  String? threadId;
  String? lastAssistantText;
}
