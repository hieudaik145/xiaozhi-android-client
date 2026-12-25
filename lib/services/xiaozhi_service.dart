import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode;

import '../utils/audio_util.dart';
import '../utils/voice_diagnostics.dart';
import 'voice_wake_diagnostics.dart';
import 'xiaozhi_connection_check.dart';
import 'xiaozhi_websocket_manager.dart';

VoiceWakeDiagReason voiceWakeConnectionReason(
  XiaozhiConnectionFailure failure,
) => switch (failure) {
  XiaozhiConnectionFailure.invalidEndpoint =>
    VoiceWakeDiagReason.invalidEndpoint,
  XiaozhiConnectionFailure.unauthorized => VoiceWakeDiagReason.unauthorized,
  XiaozhiConnectionFailure.timedOut => VoiceWakeDiagReason.timedOut,
  XiaozhiConnectionFailure.unavailable => VoiceWakeDiagReason.unavailable,
  XiaozhiConnectionFailure.cancelled => VoiceWakeDiagReason.cancelled,
  XiaozhiConnectionFailure.protocol => VoiceWakeDiagReason.protocol,
  XiaozhiConnectionFailure.httpRejected => VoiceWakeDiagReason.httpRejected,
  XiaozhiConnectionFailure.closedBeforeHello =>
    VoiceWakeDiagReason.closedBeforeHello,
  XiaozhiConnectionFailure.tls => VoiceWakeDiagReason.tls,
  XiaozhiConnectionFailure.helloMissing => VoiceWakeDiagReason.helloMissing,
  XiaozhiConnectionFailure.checkInProgress =>
    VoiceWakeDiagReason.checkInProgress,
};

enum XiaozhiServiceEventType {
  connected,
  disconnected,
  textMessage,
  error,
  userMessage,
  autoVoicePhase,
  voiceCaption,
}

enum XiaozhiAutoVoicePhase { listening, playing, interrupted }

enum XiaozhiCaptionSpeaker { user, assistant }

/// Ephemeral display data for hands-free calls, distinct from chat messages.
class XiaozhiVoiceCaption {
  const XiaozhiVoiceCaption(this.speaker, this.text);

  final XiaozhiCaptionSpeaker speaker;
  final String text;
}

class XiaozhiServiceEvent {
  const XiaozhiServiceEvent(this.type, [this.data]);
  final XiaozhiServiceEventType type;
  final Object? data;
}

typedef XiaozhiServiceListener = void Function(XiaozhiServiceEvent event);

class XiaozhiTextTurnException implements Exception {
  const XiaozhiTextTurnException(this.message);
  final String message;

  @override
  String toString() => message;
}

class _TextTurn {
  final result = Completer<({String text, Object? error})>();
  final sentences = <String>[];
  final legacyText = <String>[];
  Timer? deadline;
  Timer? legacyQuiet;
  bool started = false;
  bool sawTts = false;
  bool retireSocket = false;

  bool get hasText => sentences.isNotEmpty || legacyText.isNotEmpty;

  void cancelTimers() {
    deadline?.cancel();
    legacyQuiet?.cancel();
  }
}

abstract interface class XiaozhiAudio {
  Stream<Uint8List> get frames;
  Future<void> start();
  Future<void> stop({required bool flush});
  Future<void> play(Uint8List bytes);
  Future<void> stopPlaying();
  void setMuted(bool muted);
}

/// Optional native playback fence; a mocked audio sink may implement it too.
abstract interface class XiaozhiPlaybackDrain {
  Future<bool> waitForPlaybackDrain();
}

class _AutoVoiceTurn {
  _AutoVoiceTurn(this.sessionId);
  final String? sessionId;
  bool gated = false;
  // Only client-endpointed Home turns use these per-turn flags.
  bool inputEnded = false;
  bool hasUplink = false;
  bool terminal = false;
  bool draining = false;
  bool interrupting = false;
  bool captionWaitingForSpeech = false;
  bool suppressAbortedReply = false;
  bool warned = false;
  int revision = 0;
  int? verifiedDrainRevision;
  Timer? watchdog;
  Future<void> lastPlayback = Future.value();
}

class _DeviceAudio implements XiaozhiAudio, XiaozhiPlaybackDrain {
  const _DeviceAudio();
  @override
  Stream<Uint8List> get frames => AudioUtil.audioStream;
  @override
  Future<void> start({
    VoiceDiagnostics? diagnostics,
    bool requestPermission = true,
    bool Function()? mayStart,
  }) => AudioUtil.startRecording(
    diagnostics: diagnostics,
    requestPermission: requestPermission,
    mayStart: mayStart,
  );
  @override
  Future<void> stop({required bool flush, VoiceDiagnostics? diagnostics}) =>
      AudioUtil.stopRecording(flush: flush, diagnostics: diagnostics);
  @override
  Future<void> play(Uint8List bytes, {VoiceDiagnostics? diagnostics}) =>
      AudioUtil.playOpusData(bytes, diagnostics: diagnostics);
  @override
  Future<void> stopPlaying() => AudioUtil.stopPlaying();
  @override
  Future<bool> waitForPlaybackDrain() => AudioUtil.waitForPlaybackDrain();
  @override
  void setMuted(bool muted) => AudioUtil.setMuted(muted);
}

/// One instance per chat/profile. Its call screen borrows this exact instance.
class XiaozhiService {
  XiaozhiService({
    required this.websocketUrl,
    required this.macAddress,
    required this.token,
    this.clientId,
    XiaozhiSocketOpener? openSocket,
    XiaozhiAudio? audio,
    XiaozhiNetworkActivity? networkActivity,
    bool voiceDiagnosticsEnabled = true,
    VoiceWakeDiagnostics? wakeDiagnostics,
    this.requestMicInAudio = true,
    this.onAutoReplyDrained,
    this.clientEndpointedAutoVoice = false,
    Duration connectionTimeout = const Duration(seconds: 10),
    Duration firstTextTimeout = const Duration(seconds: 15),
    Duration textStopTimeout = const Duration(seconds: 30),
    Duration legacyTextQuietPeriod = const Duration(milliseconds: 1500),
    Duration autoVoiceTerminalTimeout = const Duration(seconds: 15),
    List<Duration> retryDelays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
    ],
  }) : _networkActivity = networkActivity ?? XiaozhiNetworkActivity.shared,
       _audio = audio ?? const _DeviceAudio(),
       _voiceDiagnosticsEnabled = voiceDiagnosticsEnabled,
       _wakeDiagnostics = wakeDiagnostics,
       _firstTextTimeout = firstTextTimeout,
       _textStopTimeout = textStopTimeout,
       _legacyTextQuietPeriod = legacyTextQuietPeriod,
       _autoVoiceTerminalTimeout = autoVoiceTerminalTimeout {
    _socket = XiaozhiWebSocketManager(
      deviceId: macAddress,
      clientId: clientId,
      onState: _onConnection,
      onMessage: _onMessage,
      openSocket: openSocket,
      timeout: connectionTimeout,
      retryDelays: retryDelays,
    );
  }

  final String websocketUrl;
  final String macAddress;
  final String token;
  final String? clientId;
  final XiaozhiNetworkActivity _networkActivity;
  void Function()? _networkUse;
  Future<void>? _disconnecting;
  final XiaozhiAudio _audio;
  final bool requestMicInAudio;
  // A single-turn foreground wake can retire its wire before a rearm rather
  // than sending a second listen.start to the server while returning to VAD.
  final void Function()? onAutoReplyDrained;
  // Home already owns local VAD/end-of-utterance; use the wire's manual
  // endpoint protocol while retaining the local auto playback/follow-up state.
  final bool clientEndpointedAutoVoice;
  bool _homeRecorderAttempted = false;
  final bool _voiceDiagnosticsEnabled;
  VoiceDiagnostics? _voiceDiagnostics;
  final VoiceWakeDiagnostics? _wakeDiagnostics;
  int _wakeUplinkFrames = 0;
  int _wakeUplinkBytes = 0;
  late final XiaozhiWebSocketManager _socket;
  final Set<XiaozhiServiceListener> _listeners = {};
  final Duration _firstTextTimeout;
  final Duration _textStopTimeout;
  final Duration _legacyTextQuietPeriod;
  final Duration _autoVoiceTerminalTimeout;
  static const _autoDrainLimit = Duration(seconds: 5);
  static const _interruptTail = Duration(milliseconds: 120);
  _AutoVoiceTurn? _autoVoice;
  int _autoGeneration = 0;
  int _manualStartGeneration = 0;
  String? _manualCaptureSession;
  bool _manualQueuedAudio = false;
  bool _dropManualFrames = false;
  bool _discardLateAutoReply = false;
  _TextTurn? _textTurn;
  bool _startingCapture = false;
  bool _voiceReplyUncertain = false;
  StreamSubscription<Uint8List>? _capture;
  bool _capturing = false;
  bool _muted = false;
  bool _disposed = false;
  String? _mode;
  Future<void> _audioWork = Future.value();

  bool get isConnected => _socket.isReady;
  bool get isMuted => _muted;
  bool get isRecording => _capturing;

  void addListener(XiaozhiServiceListener listener) => _listeners.add(listener);
  void removeListener(XiaozhiServiceListener listener) =>
      _listeners.remove(listener);
  void _emit(XiaozhiServiceEvent event) {
    if (_disposed) return;
    for (final listener in List.of(_listeners)) {
      listener(event);
    }
  }

  Future<void> connect() async {
    final disconnecting = _disconnecting;
    if (disconnecting != null) await disconnecting;
    if (_disposed) {
      throw const XiaozhiConnectionException(
        XiaozhiConnectionFailure.cancelled,
      );
    }
    _networkUse ??= _networkActivity.beginConversation();
    if (_networkUse == null) {
      throw const XiaozhiConnectionException(
        XiaozhiConnectionFailure.checkInProgress,
      );
    }
    await _socket.connect(websocketUrl, token);
  }

  void _onConnection(
    XiaozhiConnectionState state,
    XiaozhiConnectionException? error,
  ) {
    if (state == XiaozhiConnectionState.awaitingHello && !_disposed) {
      _wakeDiagnostics?.mark(VoiceWakeDiagEvent.socketOpened);
    }
    if (state == XiaozhiConnectionState.ready) {
      _voiceReplyUncertain = false;
      _discardLateAutoReply = false;
      _emit(const XiaozhiServiceEvent(XiaozhiServiceEventType.connected));
    } else if (state == XiaozhiConnectionState.failed ||
        state == XiaozhiConnectionState.disconnected) {
      final turn = _textTurn;
      if (turn != null && turn.started) {
        _finishText(
          turn,
          error:
              error ??
              const XiaozhiConnectionException(
                XiaozhiConnectionFailure.cancelled,
              ),
        );
      }
      if (!_disposed) {
        _wakeDiagnostics?.mark(
          VoiceWakeDiagEvent.connectionFailed,
          reason:
              error == null
                  ? VoiceWakeDiagReason.disconnected
                  : voiceWakeConnectionReason(error.failure),
        );
      }
      _emit(const XiaozhiServiceEvent(XiaozhiServiceEventType.disconnected));
      if (error != null)
        _emit(XiaozhiServiceEvent(XiaozhiServiceEventType.error, error));
      final diagnostics = _activeVoiceDiagnostics;
      diagnostics?.count(VoiceMetric.connectionLost);
      if (error != null) {
        diagnostics?.count(switch (error.failure) {
          XiaozhiConnectionFailure.invalidEndpoint =>
            VoiceMetric.connectionEndpoint,
          XiaozhiConnectionFailure.unauthorized =>
            VoiceMetric.connectionUnauthorized,
          XiaozhiConnectionFailure.timedOut => VoiceMetric.connectionTimeout,
          XiaozhiConnectionFailure.unavailable =>
            VoiceMetric.connectionUnavailable,
          XiaozhiConnectionFailure.cancelled => VoiceMetric.connectionCancelled,
          XiaozhiConnectionFailure.protocol ||
          XiaozhiConnectionFailure.closedBeforeHello ||
          XiaozhiConnectionFailure
              .helloMissing => VoiceMetric.connectionProtocol,
          XiaozhiConnectionFailure.httpRejected =>
            VoiceMetric.connectionUnauthorized,
          XiaozhiConnectionFailure.tls => VoiceMetric.connectionUnavailable,
          XiaozhiConnectionFailure.checkInProgress =>
            VoiceMetric.connectionCancelled,
        });
      }
      final captureStop = _endCapture(flush: false).catchError((Object _) {});
      unawaited(captureStop);
      if (diagnostics != null) {
        unawaited(
          captureStop.then(
            (_) => diagnostics.finish(VoiceDiagnosticEnd.disconnected),
          ),
        );
      }
      unawaited(stopPlayback().catchError((Object _) {}));
    }
  }

  void _finishText(_TextTurn turn, {Object? error, bool retireSocket = false}) {
    if (turn.result.isCompleted) return;
    turn.cancelTimers();
    turn.retireSocket = retireSocket;
    final tts = turn.sentences;
    final text = (tts.isEmpty ? turn.legacyText : tts).join('\n');
    turn.result.complete((text: text, error: error));
    // Real TTS sentences have already been delivered once as they arrived.
    // Bare LLM text is a fallback for servers that don't provide TTS text.
    if (tts.isEmpty && text.isNotEmpty) {
      _emit(XiaozhiServiceEvent(XiaozhiServiceEventType.textMessage, text));
    }
  }

  void _markTextReceived(_TextTurn turn) {
    if (turn.hasText) return;
    turn.deadline?.cancel();
    turn.deadline = Timer(
      _textStopTimeout,
      () => _finishText(turn, retireSocket: true),
    );
  }

  void _markTts(_TextTurn turn) {
    turn.sawTts = true;
    turn.legacyQuiet?.cancel();
  }

  VoiceDiagnostics? get _activeVoiceDiagnostics =>
      _voiceDiagnostics?.active == true ? _voiceDiagnostics : null;

  bool _isCurrentAuto(_AutoVoiceTurn call) =>
      identical(_autoVoice, call) &&
      _capturing &&
      !_disposed &&
      isConnected &&
      _socket.sessionId == call.sessionId;

  void _cancelAutoVoice() {
    _autoGeneration++;
    final auto = _autoVoice;
    if (auto != null) {
      auto.watchdog?.cancel();
      _discardLateAutoReply = true;
      _autoVoice = null;
    }
  }

  void _autoPhase(XiaozhiAutoVoicePhase phase) =>
      _emit(XiaozhiServiceEvent(XiaozhiServiceEventType.autoVoicePhase, phase));

  void _gateAutoMic(_AutoVoiceTurn call) {
    if (call.gated) {
      // A late packet invalidates any local follow-up window just opened after
      // an earlier drain snapshot. The microphone must not race the speaker.
      _autoPhase(XiaozhiAutoVoicePhase.playing);
      return;
    }
    call.gated = true;
    call.warned = false;
    // Native input may keep running, but buffered PCM is discarded and no
    // mic audio is encoded/forwarded while our speaker is playing.
    _audio.setMuted(true);
    _activeVoiceDiagnostics?.count(VoiceMetric.autoPlaybackGates);
    _autoPhase(XiaozhiAutoVoicePhase.playing);
  }

  void _warnAutoVoice(_AutoVoiceTurn call) {
    if (!_isCurrentAuto(call) || call.warned) return;
    call.warned = true;
    _activeVoiceDiagnostics?.count(VoiceMetric.autoPlaybackStalls);
    _autoPhase(XiaozhiAutoVoicePhase.interrupted);
  }

  void _observeAutoOutput(_AutoVoiceTurn call, {bool start = false}) {
    if (!_isCurrentAuto(call) || call.interrupting) return;
    _gateAutoMic(call);
    call.revision++;
    // Raw Opus can follow stop because consumers are asynchronous. Include
    // that tail in the drain; an explicit new start instead needs its own stop.
    if (start) call.terminal = false;
    if (!call.terminal && !call.warned) {
      call.watchdog?.cancel();
      call.watchdog = Timer(_autoVoiceTerminalTimeout, () {
        if (_isCurrentAuto(call) && !call.terminal) {
          _wakeDiagnostics?.mark(VoiceWakeDiagEvent.replyTerminalTimeout);
        }
        _warnAutoVoice(call);
      });
    }
  }

  void _observeAutoStop(_AutoVoiceTurn call) {
    if (!_isCurrentAuto(call) ||
        !call.gated ||
        call.interrupting ||
        call.terminal) {
      return;
    }
    call.terminal = true;
    call.watchdog?.cancel();
    _requestAutoDrain(call);
  }

  void _requestAutoDrain(_AutoVoiceTurn call) {
    if (!_isCurrentAuto(call) ||
        !call.terminal ||
        call.draining ||
        call.interrupting) {
      return;
    }
    call.draining = true;
    final revision = call.revision;
    unawaited(_finishAutoDrain(call, revision));
  }

  Future<void> _finishAutoDrain(_AutoVoiceTurn call, int revision) async {
    try {
      final audio = _audio;
      bool drained = false;
      try {
        await call.lastPlayback.timeout(_autoDrainLimit);
        // Native audio must prove completion, not merely acceptance by feed().
        drained =
            audio is! XiaozhiPlaybackDrain ||
            await (audio as XiaozhiPlaybackDrain)
                .waitForPlaybackDrain()
                .timeout(_autoDrainLimit);
      } catch (_) {
        // Fail closed; the user can explicitly interrupt and try again.
      }
      if (!_isCurrentAuto(call) ||
          !call.terminal ||
          call.interrupting ||
          revision != call.revision) {
        return;
      }
      if (drained) {
        call.verifiedDrainRevision = revision;
        final retire = onAutoReplyDrained;
        if (retire == null) {
          _resumeAutoVoice(call);
        } else {
          retire();
        }
      } else {
        _wakeDiagnostics?.mark(VoiceWakeDiagEvent.playbackDrainFailed);
        _warnAutoVoice(call);
      }
    } finally {
      call.draining = false;
      // More audio or a newer TTS turn invalidated the old drain snapshot.
      if (call.terminal && revision != call.revision) _requestAutoDrain(call);
    }
  }

  /// Resume an already-drained authenticated auto turn only after local VAD
  /// accepted fresh speech. No reconnect and no idle audio upload.
  bool resumeAutoVoiceAfterDrain() {
    final call = _autoVoice;
    if (call == null ||
        !_isCurrentAuto(call) ||
        !call.gated ||
        !call.terminal ||
        call.interrupting ||
        call.verifiedDrainRevision != call.revision)
      return false;
    call.captionWaitingForSpeech = true;
    _resumeAutoVoice(call);
    return _isCurrentAuto(call) && !call.gated;
  }

  void _resumeAutoVoice(_AutoVoiceTurn call) {
    if (!_isCurrentAuto(call) || !call.gated) return;
    final diagnostics = _activeVoiceDiagnostics;
    try {
      _writeVoiceControl(
        {
          'type': 'listen',
          'state': 'start',
          'mode': clientEndpointedAutoVoice ? 'manual' : 'auto',
          'session_id': call.sessionId,
        },
        diagnostics,
        VoiceMetric.autoRearmQueued,
      );
    } catch (_) {
      _warnAutoVoice(call);
      return;
    }
    call.watchdog?.cancel();
    call.terminal = false;
    call.verifiedDrainRevision = null;
    call.gated = false;
    call.inputEnded = false;
    call.hasUplink = false;
    call.warned = false;
    _audio.setMuted(_muted);
    _autoPhase(XiaozhiAutoVoicePhase.listening);
  }

  void _emitVoiceCaption(
    _AutoVoiceTurn? call,
    XiaozhiCaptionSpeaker speaker,
    String rawText,
  ) {
    final text = rawText.trim();
    if (call == null || !_isCurrentAuto(call) || text.isEmpty) return;
    if (call.captionWaitingForSpeech) {
      // No turn IDs are available. After an explicit abort, require the next
      // recognized speech while listening before showing reply fragments again.
      // This only gates captions; audio and chat events are unchanged.
      if (speaker != XiaozhiCaptionSpeaker.user || call.gated) return;
      call.captionWaitingForSpeech = false;
    }
    _emit(
      XiaozhiServiceEvent(
        XiaozhiServiceEventType.voiceCaption,
        XiaozhiVoiceCaption(speaker, text),
      ),
    );
  }

  void _onMessage(Object? packet) {
    final turn = _textTurn;
    final diagnostics = _activeVoiceDiagnostics;
    if (turn != null && turn.result.isCompleted && turn.retireSocket) return;
    final auto = _autoVoice;
    if (_discardLateAutoReply || auto?.interrupting == true) return;
    // Xiaozhi has no per-turn IDs. Suppress old output until fresh, submitted
    // speech is recognized. A same-wire late STT after submission remains
    // indistinguishable without server-side turn IDs.
    if (auto?.suppressAbortedReply == true) {
      if (packet is! Map<String, dynamic> ||
          packet['type'] != 'stt' ||
          packet['text'] is! String ||
          (packet['text'] as String).trim().isEmpty ||
          auto!.gated ||
          !auto.inputEnded ||
          !auto.hasUplink) {
        return;
      }
      auto.suppressAbortedReply = false;
    }
    if (packet is List<int>) {
      if (auto != null) {
        if (_isCurrentAuto(auto)) {
          _wakeDiagnostics?.noteReplyPacket(packet.length);
        }
        _observeAutoOutput(auto);
      }
      diagnostics?.count(VoiceMetric.downlinkFrames);
      diagnostics?.count(VoiceMetric.downlinkBytes, packet.length);
      final bytes = Uint8List.fromList(packet);
      final deviceAudio = _audio;
      final playing = (deviceAudio is _DeviceAudio
              ? deviceAudio.play(bytes, diagnostics: diagnostics)
              : deviceAudio.play(bytes))
          .catchError((Object _) {
            diagnostics?.count(VoiceMetric.playbackErrors);
            _emit(
              const XiaozhiServiceEvent(
                XiaozhiServiceEventType.error,
                'Không thể phát âm thanh.',
              ),
            );
          });
      if (auto != null) {
        auto.lastPlayback = playing;
        _requestAutoDrain(auto);
      }
      diagnostics?.trackPlayback(playing);
      unawaited(playing);
      return;
    }
    if (packet is! Map<String, dynamic>) return;
    final text = packet['text'];
    switch (packet['type']) {
      case 'stt':
        diagnostics?.count(VoiceMetric.sttEvents);
        if (text is String && text.isNotEmpty) {
          diagnostics?.count(VoiceMetric.sttNonempty);
          if (auto != null)
            _wakeDiagnostics?.mark(VoiceWakeDiagEvent.sttAccepted);
          _emit(XiaozhiServiceEvent(XiaozhiServiceEventType.userMessage, text));
          _emitVoiceCaption(auto, XiaozhiCaptionSpeaker.user, text);
        }
      case 'tts':
        final state = packet['state'];
        if (state == 'stop') {
          diagnostics?.observeTtsStop();
          if (auto != null) _wakeDiagnostics?.mark(VoiceWakeDiagEvent.ttsStop);
          if (auto != null) _observeAutoStop(auto);
          if (turn == null) {
            if (!_capturing && !_startingCapture) _voiceReplyUncertain = false;
          } else if (turn.started && (turn.sawTts || turn.hasText)) {
            _finishText(
              turn,
              error:
                  turn.hasText
                      ? null
                      : const XiaozhiTextTurnException(
                        'Xiaozhi đã kết thúc lượt nhưng không trả về văn bản.',
                      ),
            );
          }
        } else if (state == 'start' || state == 'sentence_start') {
          if (auto != null) {
            _observeAutoOutput(auto, start: state == 'start');
            _wakeDiagnostics?.mark(
              state == 'start'
                  ? VoiceWakeDiagEvent.ttsStart
                  : VoiceWakeDiagEvent.ttsSentence,
            );
          }
          diagnostics?.count(
            state == 'start' ? VoiceMetric.ttsStart : VoiceMetric.ttsSentence,
          );
          if (turn != null && turn.started && !turn.result.isCompleted) {
            _markTts(turn);
            if (state == 'sentence_start' &&
                text is String &&
                text.isNotEmpty) {
              _markTextReceived(turn);
              turn.sentences.add(text);
              _emit(
                XiaozhiServiceEvent(XiaozhiServiceEventType.textMessage, text),
              );
            }
          } else if (turn == null &&
              state == 'sentence_start' &&
              text is String &&
              text.isNotEmpty) {
            _emit(
              XiaozhiServiceEvent(XiaozhiServiceEventType.textMessage, text),
            );
            _emitVoiceCaption(auto, XiaozhiCaptionSpeaker.assistant, text);
          }
        }
      case 'llm':
        // Firmware servers commonly send an emotion or emoji, not reply text.
        final emotion = packet['emotion'];
        if (emotion is String && emotion.isNotEmpty) return;
        if (text is! String || text.isEmpty) return;
        if (turn == null) {
          _emit(XiaozhiServiceEvent(XiaozhiServiceEventType.textMessage, text));
        } else if (turn.started && !turn.result.isCompleted) {
          _markTextReceived(turn);
          turn.legacyText.add(text);
          if (!turn.sawTts) {
            turn.legacyQuiet?.cancel();
            turn.legacyQuiet = Timer(
              _legacyTextQuietPeriod,
              () => _finishText(turn, retireSocket: true),
            );
          }
        }
    }
  }

  void _json(Map<String, Object?> payload) => _socket.send(jsonEncode(payload));

  Future<String> sendTextMessage(String text) async {
    if (_textTurn != null || _capturing || _startingCapture) {
      throw const XiaozhiTextTurnException(
        'Hãy chờ lượt Xiaozhi đang thực hiện kết thúc.',
      );
    }
    if (!isConnected) {
      throw const XiaozhiConnectionException(
        XiaozhiConnectionFailure.unavailable,
      );
    }
    final turn = _TextTurn();
    _textTurn = turn;
    try {
      // Voice replies have no turn IDs either. If a mic turn stopped without a
      // confirmed server terminal, old voice packets must not answer this text.
      if (_voiceReplyUncertain) {
        await _socket.disconnect();
        if (!turn.result.isCompleted) await connect();
      }
      if (!turn.result.isCompleted) {
        turn.started = true;
        turn.deadline = Timer(
          _firstTextTimeout,
          () => _finishText(
            turn,
            retireSocket: true,
            error: const XiaozhiTextTurnException(
              'Xiaozhi không trả lời trong thời gian chờ. Hãy gửi lại.',
            ),
          ),
        );
        try {
          _json({
            'type': 'listen',
            'state': 'detect',
            'session_id': _socket.sessionId,
            'text': text,
            'source': 'text',
          });
        } catch (error) {
          _finishText(turn, error: error, retireSocket: true);
        }
      }
      final result = await turn.result.future;
      if (result.error case final error?) throw error;
      return result.text;
    } finally {
      try {
        // No terminal => no safe next turn on this stream. Normal UI calls
        // connect() on the next send; it will handshake a fresh socket then.
        if (turn.retireSocket) await _socket.disconnect();
      } finally {
        turn.cancelTimers();
        _textTurn = null;
      }
    }
  }

  Future<void> _serial(Future<void> Function() action) {
    final next = _audioWork.then((_) => action());
    _audioWork = next.catchError((Object _) {});
    return next;
  }

  Future<void> _stopAudio({
    required bool flush,
    required VoiceDiagnostics? diagnostics,
  }) async {
    final deviceAudio = _audio;
    try {
      if (deviceAudio is _DeviceAudio) {
        await deviceAudio.stop(flush: flush, diagnostics: diagnostics);
      } else {
        await deviceAudio.stop(flush: flush);
      }
      diagnostics?.count(VoiceMetric.recorderStopped);
    } catch (_) {
      diagnostics?.count(VoiceMetric.recorderStopFailed);
      rethrow;
    }
  }

  void _writeVoiceControl(
    Map<String, Object?> message,
    VoiceDiagnostics? diagnostics,
    VoiceMetric success,
  ) {
    try {
      _json(message);
      diagnostics?.count(success);
      // Socket acceptance is not delivery or acknowledgment by the server.
      if (success == VoiceMetric.listenStartQueued ||
          success == VoiceMetric.autoRearmQueued) {
        _wakeDiagnostics?.mark(VoiceWakeDiagEvent.listenStartQueued);
      } else if (success == VoiceMetric.listenStopQueued) {
        _wakeDiagnostics?.mark(VoiceWakeDiagEvent.listenStopQueued);
      }
    } catch (_) {
      diagnostics?.count(VoiceMetric.socketWriteErrors);
      _wakeDiagnostics?.mark(VoiceWakeDiagEvent.socketWriteFailed);
      rethrow;
    }
  }

  /// Supersedes unfinished push-to-talk starts synchronously. An already
  /// established capture is unaffected; use [stopListening] or
  /// [abortListening] for that capture.
  void cancelPendingManualStart() => _manualStartGeneration++;

  Future<void> startListening({String mode = 'manual'}) {
    final autoGeneration = _autoGeneration;
    final manualGeneration = _manualStartGeneration;
    bool currentGeneration() => switch (mode) {
      'auto' => autoGeneration == _autoGeneration,
      'manual' => manualGeneration == _manualStartGeneration,
      _ => true,
    };
    const cancelled = XiaozhiConnectionException(
      XiaozhiConnectionFailure.cancelled,
    );
    return _serial(() async {
      if (!currentGeneration()) {
        if (mode == 'manual') throw cancelled;
        return;
      }
      if (_capturing) return;
      _activeVoiceDiagnostics?.finish(VoiceDiagnosticEnd.replaced);
      final diagnostics =
          _voiceDiagnostics = VoiceDiagnostics.begin(switch (mode) {
            'auto' => VoiceDiagnosticMode.auto,
            'manual' => VoiceDiagnosticMode.manual,
            'realtime' => VoiceDiagnosticMode.realtime,
            _ => VoiceDiagnosticMode.other,
          }, enabled: _voiceDiagnosticsEnabled);
      if (!isConnected || _disposed) {
        diagnostics?.finish(VoiceDiagnosticEnd.notReady);
        throw const XiaozhiConnectionException(
          XiaozhiConnectionFailure.unavailable,
        );
      }
      if (_textTurn != null) {
        diagnostics?.finish(VoiceDiagnosticEnd.textBusy);
        throw const XiaozhiTextTurnException(
          'Hãy chờ Xiaozhi trả lời xong trước khi dùng mic.',
        );
      }
      final sessionId = _socket.sessionId;
      bool mayStart() =>
          !_disposed &&
          isConnected &&
          _socket.sessionId == sessionId &&
          currentGeneration();
      _startingCapture = true;
      bool recorderReady = false;
      try {
        _audio.setMuted(_muted);
        if (_muted) diagnostics?.count(VoiceMetric.muted);
        final deviceAudio = _audio;
        if (!mayStart()) throw cancelled;
        diagnostics?.count(VoiceMetric.recorderRequested);
        if (deviceAudio is _DeviceAudio) {
          if (!requestMicInAudio) _homeRecorderAttempted = true;
          await deviceAudio.start(
            diagnostics: diagnostics,
            requestPermission: requestMicInAudio,
            mayStart: mayStart,
          );
        } else {
          await deviceAudio.start();
        }
        recorderReady = true;
        diagnostics?.count(VoiceMetric.recorderReady);
        if (!mayStart()) {
          if (currentGeneration()) {
            diagnostics?.count(VoiceMetric.connectionLost);
          }
          throw cancelled;
        }
        _voiceReplyUncertain = true;
        _discardLateAutoReply = false;
        _writeVoiceControl(
          {
            'type': 'listen',
            'state': 'start',
            'mode':
                mode == 'auto' && clientEndpointedAutoVoice ? 'manual' : mode,
            'session_id': sessionId,
          },
          diagnostics,
          VoiceMetric.listenStartQueued,
        );
        _mode = mode;
        _manualCaptureSession = mode == 'manual' ? sessionId : null;
        _manualQueuedAudio = false;
        _dropManualFrames = false;
        if (mode == 'auto') _autoVoice = _AutoVoiceTurn(sessionId);
        _capture = _audio.frames.listen(
          (bytes) {
            if (!_capturing ||
                _muted ||
                !isConnected ||
                _socket.sessionId != sessionId) {
              diagnostics?.count(
                _muted
                    ? VoiceMetric.uplinkMutedFrames
                    : VoiceMetric.uplinkGapDrops,
              );
              return;
            }
            if (mode == 'auto' &&
                (_autoVoice == null ||
                    _autoVoice!.gated ||
                    _autoVoice!.inputEnded)) {
              diagnostics?.count(VoiceMetric.autoUplinkDropped);
              return;
            }
            if (mode == 'manual' && (_dropManualFrames || bytes.isEmpty)) {
              return;
            }
            try {
              _socket.send(bytes);
              if (mode == 'auto' &&
                  clientEndpointedAutoVoice &&
                  bytes.isNotEmpty) {
                _autoVoice?.hasUplink = true;
              }
              if (kDebugMode && _wakeDiagnostics != null) {
                if (_wakeUplinkFrames < 100000) _wakeUplinkFrames++;
                _wakeUplinkBytes =
                    (_wakeUplinkBytes + bytes.length)
                        .clamp(0, 100000000)
                        .toInt();
              }
              if (mode == 'manual') _manualQueuedAudio = true;
              // A synchronous channel acceptance, not server receipt.
              diagnostics?.count(VoiceMetric.uplinkQueuedFrames);
              diagnostics?.count(VoiceMetric.uplinkQueuedBytes, bytes.length);
            } catch (_) {
              diagnostics?.count(VoiceMetric.socketWriteErrors);
              _wakeDiagnostics?.mark(VoiceWakeDiagEvent.socketWriteFailed);
              unawaited(_endCapture(flush: false).catchError((Object _) {}));
            }
          },
          onError: (Object _) {
            _emit(
              const XiaozhiServiceEvent(
                XiaozhiServiceEventType.error,
                'Luồng ghi âm bị lỗi.',
              ),
            );
            unawaited(abortListening().catchError((Object _) {}));
          },
        );
        _capturing = true;
      } catch (error) {
        final manualPreempted = mode == 'manual' && !currentGeneration();
        if (!manualPreempted) _cancelAutoVoice();
        if (!recorderReady && !manualPreempted) {
          diagnostics?.count(VoiceMetric.recorderFailed);
        }
        try {
          await _stopAudio(flush: false, diagnostics: diagnostics);
        } finally {
          diagnostics?.finish(
            manualPreempted
                ? VoiceDiagnosticEnd.aborted
                : VoiceDiagnosticEnd.captureError,
          );
        }
        if (manualPreempted) throw cancelled;
        rethrow;
      } finally {
        _startingCapture = false;
      }
    });
  }

  Future<void> startListeningCall() => startListening(mode: 'auto');

  /// Called only after the Home VAD-owned PCM queue has synchronously
  /// emitted its final complete packet. End the upstream utterance without
  /// cancelling the local auto turn, its TTS receiver or its same-wire followup.
  bool finishEndpointedAutoInput() {
    final call = _autoVoice;
    if (!clientEndpointedAutoVoice ||
        call == null ||
        !_isCurrentAuto(call) ||
        _mode != 'auto' ||
        call.interrupting ||
        call.gated ||
        _muted ||
        !call.hasUplink)
      return false;
    if (call.inputEnded) return true;
    call.inputEnded =
        true; // deny subsequent frames, including on write failure.
    try {
      _writeVoiceControl(
        {
          'type': 'listen',
          'state': 'stop',
          'mode': 'manual',
          'session_id': call.sessionId,
        },
        _activeVoiceDiagnostics,
        VoiceMetric.listenStopQueued,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _stopCapture({
    required bool flush,
    bool abort = false,
    String? expectedSessionId,
  }) async {
    if (!_capturing) return false;
    final mode = _mode;
    // An explicit cancellation is not another successful utterance endpoint.
    // Normal Chat/Call modes retain their existing stop semantics.
    final sendAbort = abort || (mode == 'auto' && clientEndpointedAutoVoice);
    if (_autoVoice != null) _cancelAutoVoice();
    final diagnostics = _activeVoiceDiagnostics;
    bool stopQueued = false;
    try {
      await _stopAudio(
        flush: flush && !_muted && isConnected,
        diagnostics: diagnostics,
      );
    } finally {
      try {
        _capturing = false;
        _mode = null;
        _manualCaptureSession = null;
        _manualQueuedAudio = false;
        _dropManualFrames = false;
        await _capture?.cancel();
        _capture = null;
        if (isConnected &&
            (expectedSessionId == null ||
                _socket.sessionId == expectedSessionId)) {
          _writeVoiceControl(
            sendAbort
                ? {'type': 'abort', 'session_id': _socket.sessionId}
                : {
                  'type': 'listen',
                  'state': 'stop',
                  'mode': mode,
                  'session_id': _socket.sessionId,
                },
            diagnostics,
            sendAbort ? VoiceMetric.abortQueued : VoiceMetric.listenStopQueued,
          );
          stopQueued = !sendAbort;
        }
      } finally {
        _wakeDiagnostics?.mark(
          VoiceWakeDiagEvent.uplinkSummary,
          frames: _wakeUplinkFrames,
          bytes: _wakeUplinkBytes,
        );
        _wakeUplinkFrames = 0;
        _wakeUplinkBytes = 0;
        if (mode == 'manual' && flush && stopQueued) {
          // The manual diagnostic attempt outlives mic release; TTS follows stop.
          diagnostics?.waitForManualReply();
        } else {
          diagnostics?.finish(
            sendAbort
                ? VoiceDiagnosticEnd.aborted
                : isConnected
                ? VoiceDiagnosticEnd.stopped
                : VoiceDiagnosticEnd.disconnected,
          );
        }
      }
    }
    return stopQueued;
  }

  Future<void> _endCapture({required bool flush, bool abort = false}) {
    // Invalidate synchronously; a queued drain must not rearm after hang-up.
    _cancelAutoVoice();
    if (!flush && _mode == 'manual') _dropManualFrames = true;
    return _serial(() async {
      await _stopCapture(flush: flush, abort: abort);
    });
  }

  /// Completes an explicit Chat push-to-talk turn only when a nonempty audio
  /// frame was queued to its own socket. This does not imply server receipt.
  Future<bool> finishManualChatCapture() async {
    var submitted = false;
    await _serial(() async {
      final sessionId = _manualCaptureSession;
      if (!_capturing || _mode != 'manual') return;
      if (sessionId == null || !isConnected || _socket.sessionId != sessionId) {
        _dropManualFrames = true;
        await _stopCapture(
          flush: false,
          abort: true,
          expectedSessionId: sessionId,
        );
        return;
      }
      final hasAudio = _manualQueuedAudio;
      if (!hasAudio) _dropManualFrames = true;
      final stopQueued = await _stopCapture(
        flush: hasAudio,
        abort: !hasAudio,
        expectedSessionId: sessionId,
      );
      submitted =
          hasAudio &&
          stopQueued &&
          isConnected &&
          _socket.sessionId == sessionId;
    });
    return submitted;
  }

  Future<void> stopListening() => _endCapture(flush: true);
  Future<void> abortListening() => _endCapture(flush: false, abort: true);
  Future<void> switchToVoiceCallMode() => connect();
  Future<void> switchToChatMode() async {
    await abortListening();
    await stopPlayback();
    _muted = false;
  }

  void toggleMute() {
    _muted = !_muted;
    _audio.setMuted(_muted || (_mode == 'auto' && (_autoVoice?.gated ?? true)));
    _activeVoiceDiagnostics?.count(
      _muted ? VoiceMetric.muted : VoiceMetric.unmuted,
    );
    // Filtering occurs locally before a frame reaches the socket. Server-side
    // notification is optional and is not relied on for privacy.
  }

  /// Cancel a client-endpointed reply but leave its authenticated channel
  /// idle. The Home port resumes only when local VAD accepts fresh speech.
  Future<bool> abortEndpointedAutoReply(
    Future<void> Function() stopOutput,
  ) async {
    final call = _autoVoice;
    if (!clientEndpointedAutoVoice ||
        call == null ||
        !_isCurrentAuto(call) ||
        call.interrupting ||
        (!call.gated && !call.inputEnded)) {
      return false;
    }
    call.interrupting = true;
    call.suppressAbortedReply = true;
    call.captionWaitingForSpeech = true;
    call.revision++;
    call.terminal = false;
    call.verifiedDrainRevision = null;
    call.watchdog?.cancel();
    call.gated = true;
    _audio.setMuted(true);
    try {
      // Start local silence before the socket write. Never wait for a server
      // response to stop audio. Stop errors keep the input gate closed.
      final stopping = Future<void>.sync(stopOutput);
      bool abortQueued = false;
      try {
        _writeVoiceControl(
          {'type': 'abort', 'session_id': call.sessionId},
          _activeVoiceDiagnostics,
          VoiceMetric.abortQueued,
        );
        abortQueued = true;
      } finally {
        await stopping.timeout(_autoDrainLimit);
      }
      if (!abortQueued || !_isCurrentAuto(call)) return false;
      await Future<void>.delayed(_interruptTail);
      if (!_isCurrentAuto(call)) return false;
      call.terminal = true;
      call.verifiedDrainRevision = call.revision;
      return true;
    } catch (_) {
      return false;
    } finally {
      call.interrupting = false;
    }
  }

  Future<void> sendAbortMessage() async {
    final auto = _autoVoice;
    if (auto != null && _isCurrentAuto(auto)) {
      if (auto.interrupting) return;
      auto.interrupting = true;
      auto.captionWaitingForSpeech = true;
      auto.terminal = false;
      auto.revision++;
      auto.watchdog?.cancel();
      _gateAutoMic(auto);
      try {
        _writeVoiceControl(
          {'type': 'abort', 'session_id': auto.sessionId},
          _activeVoiceDiagnostics,
          VoiceMetric.abortQueued,
        );
        await stopPlayback().timeout(_autoDrainLimit);
        // The device can still render samples already in its mixer pipeline.
        await Future<void>.delayed(_interruptTail);
        if (_isCurrentAuto(auto)) _resumeAutoVoice(auto);
      } catch (_) {
        _warnAutoVoice(auto);
        rethrow;
      } finally {
        auto.interrupting = false;
      }
      return;
    }
    if (isConnected) {
      _writeVoiceControl(
        {'type': 'abort', 'session_id': _socket.sessionId},
        _activeVoiceDiagnostics,
        VoiceMetric.abortQueued,
      );
    }
    await stopPlayback();
  }

  Future<void> stopPlayback() => _audio.stopPlaying();
  Future<void> disconnect() {
    final pending = _disconnecting;
    if (pending != null) return pending;
    _cancelAutoVoice();
    return _disconnecting = Future<void>.microtask(
      _disconnectSession,
    ).whenComplete(() => _disconnecting = null);
  }

  Future<void> _disconnectSession() async {
    final turn = _textTurn;
    if (turn != null) {
      _finishText(
        turn,
        error: const XiaozhiConnectionException(
          XiaozhiConnectionFailure.cancelled,
        ),
      );
    }
    try {
      await _socket.disconnect();
      await _endCapture(flush: false);
      await stopPlayback();
    } finally {
      _activeVoiceDiagnostics?.finish(VoiceDiagnosticEnd.disconnected);
      final release = _networkUse;
      _networkUse = null;
      if (release != null) {
        _socket.releaseWhenQuiescent(release);
      }
    }
  }

  /// Terminal stop for the Home-owned service. Unlike ordinary call-screen
  /// reuse, wait for cancelled dials and verify release of native capture.
  Future<void> closeHomeVoice() async {
    _disposed = true;
    _listeners.clear();
    try {
      await disconnect();
    } finally {
      try {
        if (_homeRecorderAttempted) {
          // Also release playback when stopRecording failed before _disconnectSession
          // reached its ordinary stopPlayback call.
          try {
            await stopPlayback();
          } finally {
            await AudioUtil.releaseHomeRecorder();
          }
          _homeRecorderAttempted = false;
        }
      } finally {
        await _socket.waitForQuiescence();
      }
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _listeners.clear();
    await disconnect();
  }
}
