import 'package:flutter/foundation.dart';

/// Debug diagnostics are restricted to a closed set of labels and counters.
/// Do not add arbitrary text, payload, time-of-day, or any identifier here.
enum VoiceWakeDiagScope {
  foregroundEntry,
  foreground,
  lockEntry,
  lock,
  lockTurn,
}

enum VoiceWakeDiagEvent {
  attemptStarted,
  attemptEnded,
  armRequested,
  armAccepted,
  armBlocked,
  recorderReady,
  keywordAccepted,
  cueStarted,
  commandOpened,
  commandExpired,
  commandRetired,
  vadAccepted,
  inputSummary,
  inputSealed,
  inputDrained,
  dialStart,
  socketOpened,
  helloAccepted,
  connectionFailed,
  listenStartQueued,
  listenStopQueued,
  sttAccepted,
  ttsStart,
  ttsStop,
  ttsSentence,
  uplinkSummary,
  socketWriteFailed,
  replyTerminalTimeout,
  audioQueued,
  playerFeedSummary,
  playbackDrainFailed,
  replyDrained,
  followupOpened,
  followupSpeech,
  followupExpired,
  holdConfirmed,
  postCueSummary,
  lifecycle,
  stopRequested,
  recorderReleased,
  stopConfirmed,
  rearmed,
  failed,
}

enum VoiceWakeDiagReason {
  userStopped,
  nativeStopping,
  nativeFailure,
  background,
  inactive,
  hidden,
  paused,
  detached,
  foreground,
  permissionDenied,
  notificationDenied,
  invalidProfile,
  profileChanged,
  navigation,
  handoff,
  lifecycle,
  disposed,
  startFailed,
  inputLost,
  focusLost,
  routeChanged,
  detectorFailed,
  captureFailed,
  queueLimit,
  encodeFailed,
  coldTimeout,
  turnTimeout,
  commandWindow,
  playbackUnavailable,
  replyInterrupted,
  disconnected,
  wireFailure,
  cleanupFailed,
  stopped,
  invalidEndpoint,
  unauthorized,
  timedOut,
  unavailable,
  cancelled,
  protocol,
  httpRejected,
  closedBeforeHello,
  tls,
  helloMissing,
  checkInProgress,
  completed,
}

final class VoiceWakeDiagRecord {
  const VoiceWakeDiagRecord._(
    this.scope,
    this.event,
    this.elapsedMs,
    this.reason,
    this.frames,
    this.bytes,
  );

  final VoiceWakeDiagScope scope;
  final VoiceWakeDiagEvent event;
  final int elapsedMs;
  final VoiceWakeDiagReason? reason;
  final int? frames;
  final int? bytes;

  static final _upper = RegExp('[A-Z]');
  static String _label(Enum value) =>
      value.name.replaceAllMapped(_upper, (m) => '_${m[0]!.toLowerCase()}');

  String toLogLine() {
    final why = reason;
    return [
      'wake_diag',
      'scope=${_label(scope)}',
      'event=${_label(event)}',
      'elapsed_ms=$elapsedMs',
      if (why != null) 'reason=${_label(why)}',
      if (frames != null) 'frames=$frames',
      if (bytes != null) 'bytes=$bytes',
    ].join(' ');
  }
}

/// One monotonic clock per active attempt. There are no serial numbers,
/// persisted counters, wall timestamps, or logs when an attempt is not active.
final class VoiceWakeDiagnostics {
  VoiceWakeDiagnostics([
    this.scope = VoiceWakeDiagScope.foreground,
    this._sink,
  ]);

  final VoiceWakeDiagScope scope;
  final void Function(VoiceWakeDiagRecord)? _sink;
  Stopwatch? _clock;

  void begin() {
    if (!kDebugMode || _clock != null) return;
    _clock = Stopwatch()..start();
    mark(VoiceWakeDiagEvent.attemptStarted);
  }

  void mark(
    VoiceWakeDiagEvent event, {
    VoiceWakeDiagReason? reason,
    int? frames,
    int? bytes,
  }) {
    if (!kDebugMode || _clock == null) return;
    final record = VoiceWakeDiagRecord._(
      scope,
      event,
      _bounded(_clock!.elapsedMilliseconds)!,
      reason,
      _bounded(frames),
      _bounded(bytes),
    );
    final sink = _sink;
    try {
      if (sink != null) {
        sink(record);
      } else {
        debugPrintSynchronously(record.toLogLine());
      }
    } catch (_) {
      // The diagnostic sink must never affect the audio/routing path.
    }
  }

  void end(VoiceWakeDiagReason reason, {int? frames, int? bytes}) {
    if (!kDebugMode || _clock == null) return;
    mark(
      VoiceWakeDiagEvent.attemptEnded,
      reason: reason,
      frames: frames,
      bytes: bytes,
    );
    _clock = null;
  }

  static int? _bounded(int? value) {
    const max = 1000000000;
    if (value == null) return null;
    if (value < 0) return 0;
    return value > max ? max : value;
  }
}

/// Decoded PCM accepted by the player plugin, not proof of physical output.
final class VoiceWakePlayerQueueDiagnostics {
  VoiceWakePlayerQueueDiagnostics(this._diag);
  final VoiceWakeDiagnostics _diag;
  int _frames = 0;
  int _bytes = 0;

  void accepted(int bytes) {
    if (!kDebugMode || bytes <= 0) return;
    if (_frames == 0) _diag.mark(VoiceWakeDiagEvent.audioQueued);
    _frames = VoiceWakeDiagnostics._bounded(_frames + 1)!;
    _bytes = VoiceWakeDiagnostics._bounded(_bytes + bytes)!;
  }

  void finish() {
    if (!kDebugMode || _frames == 0) return;
    _diag.mark(
      VoiceWakeDiagEvent.playerFeedSummary,
      frames: _frames,
      bytes: _bytes,
    );
    _frames = 0;
    _bytes = 0;
  }
}
