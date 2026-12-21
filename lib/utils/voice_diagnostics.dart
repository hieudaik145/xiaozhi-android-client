import 'dart:async';

import 'package:flutter/foundation.dart';

enum VoiceDiagnosticMode { auto, manual, realtime, other }

enum VoiceDiagnosticEnd {
  replyDone,
  replyTimeout,
  stopped,
  aborted,
  disconnected,
  replaced,
  notReady,
  textBusy,
  captureError,
}

enum VoiceMetric {
  micPermissionCheck,
  micAllowed,
  micDenied,
  micPermissionError,
  pcmUnsupported,
  audioFocusDenied,
  foregroundRequired,
  recorderRequested,
  recorderReady,
  recorderAlreadyRunning,
  recorderFailed,
  recorderStopped,
  recorderStopFailed,
  recorderStreamError,
  recorderStreamEnded,
  pcmChunks,
  pcmBytes,
  pcmSignalSeen,
  pcmMutedChunks,
  encodedFrames,
  encodeErrors,
  listenStartQueued,
  listenStopQueued,
  abortQueued,
  uplinkQueuedFrames,
  uplinkQueuedBytes,
  uplinkMutedFrames,
  uplinkGapDrops,
  autoPlaybackGates,
  autoUplinkDropped,
  autoRearmQueued,
  autoPlaybackStalls,
  socketWriteErrors,
  sttEvents,
  sttNonempty,
  ttsStart,
  ttsSentence,
  ttsStop,
  downlinkFrames,
  downlinkBytes,
  decodedFrames,
  decodeErrors,
  playerInitOk,
  playerInitError,
  playerFeedOk,
  playerFeedError,
  playerPcmBytes,
  playbackErrors,
  playbackDiscarded,
  muted,
  unmuted,
  connectionLost,
  connectionEndpoint,
  connectionUnauthorized,
  connectionTimeout,
  connectionUnavailable,
  connectionCancelled,
  connectionProtocol,
}

/// Bounded, debug-only aggregate counters. The API accepts no external strings,
/// IDs, audio, transcript, endpoint or raw exception objects.
class VoiceDiagnostics {
  VoiceDiagnostics._(this._attempt, this.mode, this._replyTimeout);

  static const marker = 'ROBOTAI_VOICE_DIAG';
  static int _nextAttempt = 0;
  final int _attempt;
  final VoiceDiagnosticMode mode;
  final Duration _replyTimeout;
  final _counts = List<int>.filled(VoiceMetric.values.length, 0);
  Timer? _summary;
  Timer? _replyDeadline;
  bool _active = true;
  bool _waitingForReply = false;
  bool _sawTtsStop = false;
  int _pendingPlayback = 0;

  bool get active => _active;
  bool get hasPcmSignal => _counts[VoiceMetric.pcmSignalSeen.index] != 0;

  static VoiceDiagnostics? begin(
    VoiceDiagnosticMode mode, {
    bool enabled = true,
    Duration interval = const Duration(seconds: 4),
    Duration replyTimeout = const Duration(seconds: 25),
  }) {
    if (!kDebugMode || !enabled) return null;
    final d = VoiceDiagnostics._(++_nextAttempt, mode, replyTimeout);
    d._log('begin');
    d._summary = Timer.periodic(interval, (_) => d._log('snapshot'));
    return d;
  }

  void count(VoiceMetric metric, [int amount = 1]) {
    if (_active) _counts[metric.index] += amount;
  }

  // The playback Future is staged, not speaker output. Tracking it lets the
  // manual final snapshot include decoder/player results after TTS stop.
  void trackPlayback(Future<void> result) {
    if (!_active) return;
    _pendingPlayback++;
    unawaited(
      result.then<void>(
        (_) => _playbackFinished(),
        onError: (Object _, StackTrace _) => _playbackFinished(),
      ),
    );
  }

  void _playbackFinished() {
    _pendingPlayback--;
    _finishReplyIfReady();
  }

  void waitForManualReply() {
    if (!_active || mode != VoiceDiagnosticMode.manual || _waitingForReply) {
      return;
    }
    _waitingForReply = true;
    _replyDeadline = Timer(
      _replyTimeout,
      () => finish(VoiceDiagnosticEnd.replyTimeout),
    );
    _finishReplyIfReady();
  }

  void observeTtsStop() {
    if (!_active) return;
    count(VoiceMetric.ttsStop);
    if (mode == VoiceDiagnosticMode.manual) {
      _sawTtsStop = true;
      _finishReplyIfReady();
    }
  }

  void _finishReplyIfReady() {
    if (_waitingForReply && _sawTtsStop && _pendingPlayback == 0) {
      finish(VoiceDiagnosticEnd.replyDone);
    }
  }

  void finish(VoiceDiagnosticEnd end) {
    if (!_active) return;
    _log('final', end);
    _active = false;
    _summary?.cancel();
    _replyDeadline?.cancel();
  }

  void _log(String event, [VoiceDiagnosticEnd? end]) {
    if (!kDebugMode || !_active) return;
    debugPrint(
      [
        marker,
        'attempt=$_attempt',
        'mode=${mode.name}',
        'event=$event',
        if (end != null) 'end=${end.name}',
        for (final metric in VoiceMetric.values)
          if (_counts[metric.index] != 0)
            '${metric.name}=${_counts[metric.index]}',
      ].join(' '),
    );
  }
}
