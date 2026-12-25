import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/widgets.dart';
import 'package:opus_dart/opus_dart.dart';

import '../models/xiaozhi_config.dart';
import '../utils/audio_util.dart';
import '../utils/pcm_frame_buffer.dart';
import 'voice_home_controller.dart';
import 'voice_wake_diagnostics.dart';
import 'voice_wake_vad.dart';
import 'xiaozhi_connection_check.dart';
import 'xiaozhi_service.dart';
import 'xiaozhi_websocket_manager.dart';

abstract interface class VoiceWakeCapture {
  Future<void> open(
    bool Function() isCurrent,
    void Function(Uint8List) onPcm,
    VoidCallback onInputLost,
  );
  Future<void> close();
}

class _DeviceWakeCapture implements VoiceWakeCapture {
  @override
  Future<void> open(
    bool Function() isCurrent,
    void Function(Uint8List) onPcm,
    VoidCallback onInputLost,
  ) => AudioUtil.startWakeCapture(
    this,
    mayStart: isCurrent,
    onPcm: onPcm,
    onInputLost: onInputLost,
  );

  @override
  Future<void> close() => AudioUtil.stopWakeCapture(this);
}

abstract interface class VoiceWakePlayback implements XiaozhiPlaybackDrain {
  Future<bool> acquire();
  Future<void> release();
  Future<void> play(Uint8List packet);
  Future<void> stop();
}

class _DeviceWakePlayback implements VoiceWakePlayback {
  _DeviceWakePlayback(VoiceWakeDiagnostics diagnostics)
    : _queueDiagnostics =
          kDebugMode ? VoiceWakePlayerQueueDiagnostics(diagnostics) : null;

  final VoiceWakePlayerQueueDiagnostics? _queueDiagnostics;
  @override
  Future<bool> acquire() async => (await AudioSession.instance).setActive(true);
  @override
  Future<void> release() async =>
      (await AudioSession.instance).setActive(false);
  @override
  Future<void> play(Uint8List packet) =>
      AudioUtil.playOpusData(packet, onPlayerFeed: _queueDiagnostics?.accepted);
  @override
  Future<void> stop() async {
    try {
      await AudioUtil.stopPlaying();
    } finally {
      _queueDiagnostics?.finish();
    }
  }

  @override
  Future<bool> waitForPlaybackDrain() => AudioUtil.waitForPlaybackDrain();
}

enum VoiceWakeDecision { quiet, speech, hangover }

abstract interface class VoiceWakeDetector {
  VoiceWakeDecision classify(Uint8List pcm20ms);
  void reset();
  void close();
}

class _DeviceWakeDetector implements VoiceWakeDetector {
  final _vad = NativeVoiceWakeVad();
  @override
  VoiceWakeDecision classify(Uint8List pcm20ms) => switch (_vad.classify(
    pcm20ms,
  )) {
    0 => VoiceWakeDecision.quiet,
    1 => VoiceWakeDecision.speech,
    2 => VoiceWakeDecision.hangover,
    _ => throw StateError('Invalid voice activity result.'),
  };
  @override
  void reset() => _vad.reset();
  @override
  void close() => _vad.close();
}

/// A foreground-only port. Captures once, then switches from local VAD to
/// one isolated wire turn without reopening the recorder or replaying a
/// cancelled candidate. The controller owns lifecycle and final teardown.
abstract interface class VoiceWakeBargeVerifier {
  Future<bool> prepare();
  Future<bool> verify(Uint8List capturedPcm);
}

abstract interface class VoiceWakeDuckPlayback {
  Future<bool> setBargeDuck(bool enabled);
}

abstract interface class VoiceWakeInterruptPlayback {
  Future<void> interruptForFollowup();
  Future<void> prepareForFollowup();
  bool get bargeInReady;
}

class AndroidVoiceWakePort implements HomeWakePort, HomeInterruptPort {
  AndroidVoiceWakePort(
    this.profile, {
    VoiceWakeCapture? capture,
    VoiceWakePlayback? playback,
    VoiceWakeDetector Function()? detector,
    XiaozhiSocketOpener? openSocket,
    XiaozhiNetworkActivity? activity,
    Uint8List Function(Uint8List)? encodeForTest,
    bool Function()? isForeground,
    VoiceWakeDiagnostics? diagnostics,
    // The lock controller supplies only post-keyword/post-cue PCM from an
    // already running mic. Its first command frames must not be discarded.
    bool postKeyword = false,
    this.stopOnIdle = false,
    this.firstSpeechLimit,
    this.continuous = false,
    this.voiceBargeIn = false,
    this.bargeProbeOnly = false,
    this.playbackBargeOnly = false,
    bool Function()? canVoiceBargeIn,
    VoiceWakeBargeVerifier? bargeVerifier,
    this.followupWindow = const Duration(seconds: 15),
    this.beforeFollowup,
    this.followupHandshakeLimit = const Duration(seconds: 2),
    this.coldLimit = const Duration(seconds: 4),
    this.turnLimit = const Duration(seconds: 60),
    this.recognitionLimit = const Duration(seconds: 10),
  }) : _capture = capture ?? _DeviceWakeCapture(),
       _createDetector = detector ?? _DeviceWakeDetector.new,
       _canVoiceBargeIn = canVoiceBargeIn ?? (() => true),
       _bargeVerifier = bargeVerifier,
       _isForeground =
           isForeground ??
           (() =>
               WidgetsBinding.instance.lifecycleState ==
               AppLifecycleState.resumed),
       _openSocket = openSocket,
       _activity = activity,
       _testEncode = encodeForTest,
       _diagnostics = diagnostics ?? VoiceWakeDiagnostics(),
       _postKeyword = postKeyword,
       _settlingLeft = postKeyword ? 0 : _settlingFrames,
       _device = capture == null {
    _playback = playback ?? _DeviceWakePlayback(_diagnostics);
  }

  final XiaozhiConfig profile;
  final VoiceWakeCapture _capture;
  late final VoiceWakePlayback _playback;
  final VoiceWakeDetector Function() _createDetector;
  final bool Function() _isForeground;
  final XiaozhiSocketOpener? _openSocket;
  final XiaozhiNetworkActivity? _activity;
  final Uint8List Function(Uint8List)? _testEncode;
  final bool _device;
  final bool _postKeyword;
  final VoiceWakeDiagnostics _diagnostics;
  VoiceWakeDiagReason? _failure;
  final bool stopOnIdle;
  final Duration? firstSpeechLimit;
  final bool continuous;
  final bool voiceBargeIn;
  final bool bargeProbeOnly;
  final bool playbackBargeOnly;
  final bool Function() _canVoiceBargeIn;
  final VoiceWakeBargeVerifier? _bargeVerifier;
  bool _verificationReady = false;
  _BargeCandidate? _candidate;
  bool _verificationLatched = false;
  int _verificationQuiet = 0;
  static const _candidateFrames = 70; // 1.4 s, aligned to the near-end onset.
  static const _candidateCap = 110; // 2.2 s total retained PCM, 70,400 bytes.
  static const _candidateDeadline = Duration(milliseconds: 1800);
  final Duration followupWindow;
  final Future<void> Function()? beforeFollowup;
  final Duration followupHandshakeLimit;
  final Duration coldLimit;
  final Duration turnLimit;
  final Duration recognitionLimit;
  final _listeners = <XiaozhiServiceListener>{};
  final _framer = PcmFrameBuffer(bytesPerFrame: 640);
  final _ring = ListQueue<Uint8List>();
  final _vadWindow = ListQueue<VoiceWakeDecision>();
  final _bargeFramer = PcmFrameBuffer(bytesPerFrame: 640);
  final _bargeRing = ListQueue<Uint8List>();
  final _bargeVotes = ListQueue<bool>();
  VoiceWakeDetector? _bargeVad;
  bool _voiceBargeFaulted = false;
  bool _probeLatched = false;
  int _probeFrames = 0;
  int _probeDirectFrames = 0;
  // Experimental: require 240 ms of direct VAD votes, usable AC and bounded
  // local pre-roll. Hardware AEC acknowledgement is a gate, not a guarantee
  // of acoustic performance. Never upload overlapping PCM on a VAD vote alone.
  static const _bargeVoteFrames = 18;
  static const _bargeDirectFrames = 12;
  // Communication-playback trial: reject isolated noise bursts before cutting.
  // 24 direct 20ms frames within a 32-frame window; retain the onset.
  static const _commBargeVoteFrames = 32;
  static const _commBargeDirectFrames = 24;
  static const _commBargeRingFrames = 38;
  static const _bargePreFrames = 60;
  static const _bargeConfirmWindow = Duration(milliseconds: 1200);
  // Retention ceilings, not behavior promises. 20ms PCM frames at 16kHz.
  static const _maxRing = 15;
  static const _preFrames = 13;
  // A short transient can receive several direct VAD votes. A post-keyword
  // utterance requires 200 ms direct speech within 360 ms. Keep 400 ms of
  // pre-roll so waiting for those votes does not clip the onset.
  static const _postKeywordMaxRing = 22;
  static const _postKeywordPreFrames = 20;
  static const _postKeywordVoteWindowFrames = 18;
  static const _postKeywordRequiredDirectFrames = 10;
  static const _maxQueue = 250;
  // 400 ms of actual PCM, independent of callback pacing or chunk size.
  static const _settlingFrames = 20;
  static const _settlingLimit = Duration(seconds: 2);
  static const _voteWindowFrames = 9;
  static const _requiredSpeechFrames = 6;
  static const _requiredDirectSpeechFrames = 4;
  // Reject silence / DC and extremely small signal even inside VAD hangover.
  static const _minimumAcRms = 24; // About -63 dBFS.

  int _settlingLeft;
  VoiceWakeDetector? _vad;
  void Function(VoiceHomePhase)? _phase;
  _WakeWire? _wire;
  Future<void>? _retiring;
  _WakeWire? _closingWire;
  Future<void>? _audioAcquire;
  Future<void>? _boot;
  Timer? _deadline;
  StreamSubscription<AudioInterruptionEvent>? _interruptions;
  StreamSubscription<void>? _noisy;
  StreamSubscription<AudioDevicesChangedEvent>? _routes;
  bool _closed = false;
  bool _faulted = false;
  bool _armed = false;
  bool _focus = false;
  bool get _current => !_closed && !_faulted && _isForeground();
  bool _owns(_WakeWire wire) => _current && identical(_wire, wire);

  @override
  void addListener(XiaozhiServiceListener listener) => _listeners.add(listener);

  @override
  void removeListener(XiaozhiServiceListener listener) =>
      _listeners.remove(listener);

  void _emit(XiaozhiServiceEvent event) {
    for (final listener in List.of(_listeners)) {
      listener(event);
    }
  }

  // Legacy Home calls connect/start; wake must start the local port explicitly.
  @override
  Future<void> connect() async => throw StateError('Chưa có câu nói.');

  @override
  Future<void> start() async => throw StateError('Chưa bật chờ nghe.');

  @override
  Future<void> arm(void Function(VoiceHomePhase) onPhase) {
    if (_boot != null || !_current) throw StateError('Không mở được mic.');
    _diagnostics.begin();
    _phase = onPhase;
    if (playbackBargeOnly && !bargeProbeOnly) {
      unawaited(_prepareBargeVerifier());
    }
    return _boot = _open();
  }

  Future<void> _prepareBargeVerifier() async {
    try {
      final ready = await _bargeVerifier?.prepare() ?? false;
      if (!_current) return;
      _verificationReady = ready;
      _diagnostics.mark(
        ready
            ? VoiceWakeDiagEvent.bargeVerifierReady
            : VoiceWakeDiagEvent.bargeVerifierUnavailable,
      );
    } catch (_) {
      if (_current)
        _diagnostics.mark(VoiceWakeDiagEvent.bargeVerifierUnavailable);
    }
  }

  Future<void> _open() async {
    try {
      _vad = _createDetector();
    } catch (_) {
      _diagnostics.mark(
        VoiceWakeDiagEvent.failed,
        reason: VoiceWakeDiagReason.detectorFailed,
      );
      _failure = VoiceWakeDiagReason.detectorFailed;
      rethrow;
    }
    if (_device) {
      final session = await AudioSession.instance;
      if (!_current) return;
      _interruptions = session.interruptionEventStream.listen((event) {
        if (event.begin) _fail(VoiceWakeDiagReason.focusLost);
      });
      _noisy = session.becomingNoisyEventStream.listen(
        (_) => _fail(VoiceWakeDiagReason.routeChanged),
      );
      _routes = session.devicesChangedEventStream.listen((event) {
        if (event.devicesAdded.isNotEmpty || event.devicesRemoved.isNotEmpty) {
          _fail(VoiceWakeDiagReason.routeChanged);
        }
      });
    }
    if (!_current) return;
    try {
      await _capture.open(
        () => _current,
        _onPcm,
        () => _fail(VoiceWakeDiagReason.inputLost),
      );
    } catch (_) {
      _diagnostics.mark(
        VoiceWakeDiagEvent.failed,
        reason: VoiceWakeDiagReason.captureFailed,
      );
      _failure = VoiceWakeDiagReason.captureFailed;
      rethrow;
    }
    if (!_current) return;
    _diagnostics.mark(VoiceWakeDiagEvent.recorderReady);
    // Stay in the existing "starting" UI until we have real PCM from the
    // settled recorder. It is still possible to cancel this phase.
    _armed = true;
    if (_settlingLeft == 0) {
      _phase?.call(VoiceHomePhase.wakeStandby);
    } else {
      _deadline = Timer(_settlingLimit, () {
        if (_current && _armed && _settlingLeft > 0) {
          _fail(VoiceWakeDiagReason.inputLost);
        }
      });
    }
  }

  // Only the native service's AEC-confirmed, foreground HELD path calls
  // this entrypoint. These frames cannot enter the ordinary uplink.
  void acceptBargeInPcm(Uint8List pcm) {
    final wire = _wire;
    final playback = _playback;
    if (!_current ||
        !voiceBargeIn ||
        !_canVoiceBargeIn() ||
        _voiceBargeFaulted ||
        wire == null ||
        !wire.replying ||
        playback is! VoiceWakeInterruptPlayback ||
        !(playback as VoiceWakeInterruptPlayback).bargeInReady ||
        pcm.isEmpty ||
        pcm.length > 1280 ||
        pcm.length.isOdd)
      return;
    for (final frame in _bargeFramer.add(pcm)) {
      if (!_owns(wire)) return;
      if (wire.interrupting) {
        if (wire.bargePreRoll.isNotEmpty) _appendBargePreRoll(wire, frame);
      } else if (!wire.awaitingFollowup) {
        _detectBarge(wire, frame);
      }
    }
  }

  void _detectBarge(_WakeWire wire, Uint8List frame) {
    if (!voiceBargeIn ||
        !_canVoiceBargeIn() ||
        _voiceBargeFaulted ||
        !canInterrupt ||
        (playbackBargeOnly && !wire.replying))
      return;
    if (playbackBargeOnly && !bargeProbeOnly && !_verificationReady) return;
    final voteLimit =
        playbackBargeOnly ? _commBargeVoteFrames : _bargeVoteFrames;
    // The verifier replaces the duration-only destructive gate in B49.
    final requiredDirect =
        playbackBargeOnly && !bargeProbeOnly
            ? _bargeDirectFrames
            : playbackBargeOnly
            ? _commBargeDirectFrames
            : _bargeDirectFrames;
    final ringLimit =
        playbackBargeOnly ? _commBargeRingFrames : _postKeywordMaxRing;
    try {
      final detector = _bargeVad ??= _createDetector();
      final direct =
          detector.classify(frame) == VoiceWakeDecision.speech &&
          _hasUsableSignal(frame, minimumRms: 200);
      if ((bargeProbeOnly || playbackBargeOnly) && wire.replying) {
        _probeFrames++;
        if (direct) _probeDirectFrames++;
        if (_probeFrames % 50 == 0) {
          _diagnostics.mark(
            VoiceWakeDiagEvent.bargeProbeFrames,
            frames: _probeFrames,
          );
          _diagnostics.mark(
            VoiceWakeDiagEvent.bargeProbeDirect,
            frames: _probeDirectFrames,
          );
        }
      }
      if (bargeProbeOnly) {
        if (!wire.replying) return;
        _bargeVotes.add(direct);
        if (_bargeVotes.length > voteLimit) _bargeVotes.removeFirst();
        final votes = _bargeVotes.where((v) => v).length;
        if (votes == 0) _probeLatched = false;
        if (!_probeLatched && direct && votes >= requiredDirect) {
          _probeLatched = true;
          _diagnostics.mark(VoiceWakeDiagEvent.bargeCandidate, frames: votes);
        }
        return; // Measurement only: no PCM retention or interrupt.
      }
      if (playbackBargeOnly) {
        final candidate = _candidate;
        if (candidate != null) {
          if (wire.bargePreRoll.length >= _candidateCap) {
            _endCandidate(candidate, accepted: false);
          } else {
            wire.bargePreRoll.add(Uint8List.fromList(frame));
            _tryVerify(candidate);
          }
          return;
        }
        if (_verificationLatched) {
          _verificationQuiet = direct ? 0 : _verificationQuiet + 1;
          if (_verificationQuiet < 12) return;
          _verificationLatched = false;
          _verificationQuiet = 0;
          _bargeVotes.clear();
        }
      }
      _bargeRing.add(Uint8List.fromList(frame));
      if (_bargeRing.length > ringLimit) {
        _wipe(_bargeRing.removeFirst());
      }
      _bargeVotes.add(direct);
      if (_bargeVotes.length > voteLimit) _bargeVotes.removeFirst();
      if (direct && _bargeVotes.where((v) => v).length >= requiredDirect) {
        if (playbackBargeOnly) {
          // Votes describe the tail of the ring. Keep 100 ms before the
          // first direct vote, not hundreds of ms of unrelated quiet.
          final firstDirect = _bargeVotes.toList().indexOf(true);
          final trim = _bargeRing.length - _bargeVotes.length + firstDirect - 5;
          for (var i = 0; i < trim; i++) {
            _wipe(_bargeRing.removeFirst());
          }
        }
        while (_bargeRing.isNotEmpty) {
          wire.bargePreRoll.add(_bargeRing.removeFirst());
        }
        _bargeVotes.clear();
        _diagnostics.mark(
          VoiceWakeDiagEvent.bargeCandidate,
          frames: wire.bargePreRoll.length,
        );
        if (playbackBargeOnly) {
          _beginCandidate(wire);
        } else {
          unawaited(interruptReply());
        }
      }
    } catch (_) {
      // Experimental detector failure must not degrade manual Home.
      _voiceBargeFaulted = true;
      _clearBargeDetector();
      _discardBargePreRoll(wire);
    }
  }

  void _beginCandidate(_WakeWire wire) {
    final output = _playback;
    if (output is! VoiceWakeDuckPlayback || _bargeVerifier == null) {
      _discardBargePreRoll(wire);
      _verificationReady = false;
      return;
    }
    final candidate = _BargeCandidate(wire);
    _candidate = candidate;
    _verificationLatched = true;
    _verificationQuiet = 0;
    candidate.deadline = Timer(
      _candidateDeadline,
      () => _endCandidate(candidate, accepted: false),
    );
    unawaited(_duckCandidate(candidate, output as VoiceWakeDuckPlayback));
  }

  bool _candidateCurrent(_BargeCandidate candidate) =>
      identical(_candidate, candidate) &&
      _owns(candidate.wire) &&
      candidate.wire.replying &&
      !candidate.wire.interrupting &&
      !candidate.wire.awaitingFollowup &&
      _canVoiceBargeIn() &&
      (_playback as VoiceWakeInterruptPlayback).bargeInReady;

  Future<void> _duckCandidate(
    _BargeCandidate candidate,
    VoiceWakeDuckPlayback output,
  ) async {
    try {
      final ok = await output.setBargeDuck(true);
      if (!_candidateCurrent(candidate) || !ok) {
        _endCandidate(candidate, accepted: false);
        return;
      }
      candidate.ducked = true;
      _diagnostics.mark(VoiceWakeDiagEvent.bargeDucked);
      _tryVerify(candidate);
    } catch (_) {
      _endCandidate(candidate, accepted: false);
    }
  }

  void _tryVerify(_BargeCandidate candidate) {
    if (!_candidateCurrent(candidate) ||
        !candidate.ducked ||
        candidate.verifying ||
        candidate.wire.bargePreRoll.length < _candidateFrames)
      return;
    candidate.verifying = true;
    final pcm = Uint8List(_candidateFrames * 640);
    var offset = 0;
    for (final frame in candidate.wire.bargePreRoll.take(_candidateFrames)) {
      pcm.setRange(offset, offset + 640, frame);
      offset += 640;
    }
    candidate.snapshot = pcm;
    unawaited(_verifyCandidate(candidate, pcm));
  }

  Future<void> _verifyCandidate(
    _BargeCandidate candidate,
    Uint8List pcm,
  ) async {
    bool accepted = false;
    try {
      accepted = await _bargeVerifier!.verify(pcm);
    } catch (_) {
      // An exception or missing verifier can never permit destructive abort.
    } finally {
      _wipe(pcm);
    }
    _endCandidate(
      candidate,
      accepted: accepted && _candidateCurrent(candidate),
    );
  }

  void _endCandidate(_BargeCandidate candidate, {required bool accepted}) {
    if (!identical(_candidate, candidate)) return;
    final valid = accepted && _candidateCurrent(candidate);
    _candidate = null;
    candidate.deadline?.cancel();
    if (candidate.snapshot case final bytes?) _wipe(bytes);
    candidate.snapshot = null;
    final playback = _playback;
    if (playback is VoiceWakeDuckPlayback) {
      unawaited(
        (playback as VoiceWakeDuckPlayback)
            .setBargeDuck(false)
            .catchError((Object _) => false),
      );
    }
    _diagnostics.mark(
      valid
          ? VoiceWakeDiagEvent.bargeLexicalAccepted
          : VoiceWakeDiagEvent.bargeLexicalRejected,
    );
    if (!valid) {
      _discardBargePreRoll(candidate.wire);
      return;
    }
    candidate.wire.bargeVerified = true;
    unawaited(interruptReply());
  }

  void cancelVoiceBargeIn() {
    if (playbackBargeOnly) _verificationReady = false;
    _clearBargeDetector();
    if (_wire case final wire?) _discardBargePreRoll(wire);
  }

  void _appendBargePreRoll(_WakeWire wire, Uint8List frame) {
    if (!_canVoiceBargeIn()) {
      _discardBargePreRoll(wire);
      return;
    }
    if (wire.bargePreRoll.length >=
        (wire.bargeVerified ? _candidateCap : _bargePreFrames)) {
      // An overly slow abort is not a reliable contiguous onset.
      _discardBargePreRoll(wire);
      return;
    }
    wire.bargePreRoll.add(Uint8List.fromList(frame));
  }

  void _discardBargePreRoll(_WakeWire wire) {
    wire.bargeVerified = false;
    wire.bargeConfirmDeadline?.cancel();
    wire.bargeConfirmDeadline = null;
    while (wire.bargePreRoll.isNotEmpty) {
      _wipe(wire.bargePreRoll.removeFirst());
    }
  }

  void _clearBargeDetector() {
    if (_candidate case final pending?) _endCandidate(pending, accepted: false);
    _verificationLatched = false;
    _verificationQuiet = 0;
    if ((bargeProbeOnly || playbackBargeOnly) && _probeFrames > 0) {
      _diagnostics.mark(
        VoiceWakeDiagEvent.bargeProbeFrames,
        frames: _probeFrames,
      );
      _diagnostics.mark(
        VoiceWakeDiagEvent.bargeProbeDirect,
        frames: _probeDirectFrames,
      );
    }
    _probeFrames = 0;
    _probeDirectFrames = 0;
    _probeLatched = false;
    _bargeFramer.finish(flush: false);
    while (_bargeRing.isNotEmpty) {
      _wipe(_bargeRing.removeFirst());
    }
    _bargeVotes.clear();
    try {
      _bargeVad?.close();
    } catch (_) {}
    _bargeVad = null;
  }

  @override
  bool get canInterrupt {
    final wire = _wire;
    return _current &&
        wire != null &&
        !wire.interrupting &&
        !wire.awaitingFollowup &&
        (wire.replying || wire.audio.inputDrained);
  }

  @override
  Future<void> interruptReply() async {
    final wire = _wire;
    if (!canInterrupt || wire == null) return;
    wire.interrupting = true;
    wire.followupRevision++;
    _deadline?.cancel();
    wire.recognitionDeadline?.cancel();
    _clearLocalBuffers();
    _clearBargeDetector();
    wire.audio.setMuted(true);
    _phase?.call(VoiceHomePhase.interrupted);
    try {
      final output = _playback;
      final stopped = await wire.engine.abortEndpointedAutoReply(
        output is VoiceWakeInterruptPlayback
            ? (output as VoiceWakeInterruptPlayback).interruptForFollowup
            : output.stop,
      );
      if (!_owns(wire)) return;
      if (!stopped) {
        _fail(VoiceWakeDiagReason.replyInterrupted);
        return;
      }
      _diagnostics.mark(VoiceWakeDiagEvent.bargeAbortReady);
      _diagnostics.endVoiceTurn();
      await _beginFollowup(wire);
    } catch (_) {
      if (_owns(wire)) _fail(VoiceWakeDiagReason.replyInterrupted);
    } finally {
      wire.interrupting = false;
    }
  }

  void _onPcm(Uint8List pcm) {
    if (!_current || !_armed) return;
    try {
      for (final view in _framer.add(pcm)) {
        if (!_current || !_armed) return;
        // Own only exact frames, not subviews retaining the plugin's chunk.
        final wire = _wire;
        if (wire?.interrupting == true) {
          if (wire!.bargePreRoll.isNotEmpty) _appendBargePreRoll(wire, view);
          continue;
        }
        if (wire != null && !wire.awaitingFollowup) {
          if (wire.audio.muted || wire.sealed) {
            // Thinking has no speaker echo; observe only post-endpoint input.
            if (wire.audio.inputDrained && !wire.replying) {
              _detectBarge(wire, view);
            }
            continue;
          }
          // Continue local VAD during upload. Retain a bounded silence tail
          // and send an explicit endpoint after the final complete Opus frame.
          // The server need not infer utterance end from the client's silence.
          final decision = _vad!.classify(view);
          if (decision == VoiceWakeDecision.speech) {
            _diagnostics.noteDirectSpeech();
          }
          wire.quietFrames =
              decision == VoiceWakeDecision.quiet ? wire.quietFrames + 1 : 0;
          if (!wire.audio.enqueue(Uint8List.fromList(view), _maxQueue)) {
            _fail(VoiceWakeDiagReason.queueLimit);
          }
          wire.inputFrames++;
          if (wire.quietFrames >= 75 || wire.inputFrames >= 750) {
            wire.sealed = true;
            _diagnostics.mark(
              VoiceWakeDiagEvent.inputSealed,
              reason:
                  wire.quietFrames >= 75
                      ? VoiceWakeDiagReason.silenceTail
                      : VoiceWakeDiagReason.inputLimit,
              frames: wire.inputFrames,
              bytes: wire.inputFrames * 640,
            );
            wire.audio.seal(() {
              if (_owns(wire) && !wire.replying) {
                _diagnostics.mark(VoiceWakeDiagEvent.inputDrained);
                if (!wire.engine.finishEndpointedAutoInput()) {
                  _fail(VoiceWakeDiagReason.wireFailure);
                  return;
                }
                _awaitRecognition(wire);
              }
            });
          }
          continue;
        }
        if (_settlingLeft > 0) {
          // Discard initial frames altogether; even the detector must not
          // carry startup noise or its hangover into the candidate window.
          if (--_settlingLeft == 0) {
            _deadline?.cancel();
            _phase?.call(VoiceHomePhase.wakeStandby);
            if (firstSpeechLimit != null)
              _deadline = Timer(firstSpeechLimit!, () {
                if (_current && _wire == null)
                  _phase?.call(VoiceHomePhase.standby);
              });
          }
          continue;
        }
        final decision = _vad!.classify(view);
        final vote =
            decision == VoiceWakeDecision.quiet || !_hasUsableSignal(view)
                ? VoiceWakeDecision.quiet
                : decision;
        _ring.addLast(Uint8List.fromList(view));
        if (_ring.length > (_postKeyword ? _postKeywordMaxRing : _maxRing)) {
          _wipe(_ring.removeFirst());
        }
        _vadWindow.addLast(vote);
        final windowFrames =
            _postKeyword ? _postKeywordVoteWindowFrames : _voteWindowFrames;
        if (_vadWindow.length > windowFrames) _vadWindow.removeFirst();
        final direct =
            _vadWindow.where((v) => v == VoiceWakeDecision.speech).length;
        // Post-cue/manual bypass is not evidence of a question: require fresh
        // direct speech with AC signal, not hangover or the beep's tail.
        // Ordinary foreground wake retains its existing direct + total gate.
        final qualified =
            _postKeyword
                ? vote == VoiceWakeDecision.speech &&
                    direct >= _postKeywordRequiredDirectFrames
                : vote != VoiceWakeDecision.quiet &&
                    direct >= _requiredDirectSpeechFrames &&
                    _vadWindow
                            .where((v) => v != VoiceWakeDecision.quiet)
                            .length >=
                        _requiredSpeechFrames;
        if (qualified) {
          _wake();
          if (vote == VoiceWakeDecision.speech) {
            _diagnostics.noteDirectSpeech();
          }
        }
      }
    } catch (_) {
      _fail(VoiceWakeDiagReason.detectorFailed);
    }
  }

  static bool _hasUsableSignal(
    Uint8List frame, {
    int minimumRms = _minimumAcRms,
  }) {
    final samples = ByteData.sublistView(frame);
    final count = frame.length ~/ 2;
    var sum = 0;
    var squared = 0;
    for (var i = 0; i < frame.length; i += 2) {
      final value = samples.getInt16(i, Endian.little);
      sum += value;
      squared += value * value;
    }
    // Compare mean-centered energy without a square root or integer division.
    // This excludes a constant mic offset from qualifying as voice.
    return squared * count - sum * sum >=
        count * count * minimumRms * minimumRms;
  }

  void _wake() {
    if (!_current || !_armed) return;
    _deadline?.cancel();
    final existing = _wire;
    if (existing != null) {
      if (existing.awaitingFollowup) _resumeFollowup(existing);
      return;
    }
    final audio = _WakeWireAudio(
      _playback,
      () => _fail(VoiceWakeDiagReason.encodeFailed),
      _testEncode,
      _diagnostics,
    );
    late final _WakeWire wire;
    final engine = XiaozhiService(
      websocketUrl: profile.websocketUrl,
      macAddress: profile.macAddress,
      clientId: profile.clientId,
      token: profile.token,
      audio: audio,
      openSocket: _openSocket,
      networkActivity: _activity,
      requestMicInAudio: false,
      clientEndpointedAutoVoice: true,
      onAutoReplyDrained: () {
        if (_owns(wire) && !wire.interrupting) {
          _diagnostics.mark(VoiceWakeDiagEvent.replyDrained);
          _diagnostics.endVoiceTurn();
          if (continuous) {
            unawaited(_beginFollowup(wire));
          } else {
            _retire(wire);
          }
        }
      },
      voiceDiagnosticsEnabled: false,
      wakeDiagnostics: _diagnostics,
      connectionTimeout: coldLimit,
      retryDelays: const [],
    );
    wire = _WakeWire(engine, audio);
    _wire = wire;
    // Only the suffix around the fresh candidate, never the whole ring.
    final preFrames = _postKeyword ? _postKeywordPreFrames : _preFrames;
    while (_ring.length > preFrames) {
      _wipe(_ring.removeFirst());
    }
    _diagnostics.beginVoiceTurn();
    _diagnostics.mark(
      VoiceWakeDiagEvent.vadAccepted,
      frames: _ring.length,
      bytes: _ring.length * 640,
    );
    while (_ring.isNotEmpty) {
      audio.enqueue(_ring.removeFirst(), _maxQueue);
    }
    _vadWindow.clear();
    engine.addListener((event) => _onWire(wire, event));
    _deadline = Timer(coldLimit, () {
      if (_owns(wire)) _fail(VoiceWakeDiagReason.coldTimeout);
    });
    _phase?.call(VoiceHomePhase.connecting);
    unawaited(_openWire(wire));
  }

  Future<void> _openWire(_WakeWire wire) async {
    try {
      if (!_owns(wire)) return;
      _diagnostics.mark(VoiceWakeDiagEvent.dialStart);
      await wire.engine.connect();
      if (!_owns(wire)) return;
      _diagnostics.mark(VoiceWakeDiagEvent.helloAccepted);
      final acquire = _audioAcquire = _acquirePlayback();
      try {
        await acquire;
      } catch (_) {
        if (_owns(wire)) _fail(VoiceWakeDiagReason.playbackUnavailable);
        rethrow;
      }
      if (!_owns(wire)) return;
      // startListeningCall queues listen.start, and subscribes to audio.frames,
      // before release() is allowed to encode or emit the held PCM.
      await wire.engine.startListeningCall();
      if (!_owns(wire)) return;
      wire.audio.release();
      if (!_owns(wire)) return;
      _deadline?.cancel();
      _deadline = Timer(turnLimit, () {
        if (_owns(wire)) _fail(VoiceWakeDiagReason.turnTimeout);
      });
      if (!wire.replying) {
        _phase?.call(
          wire.audio.inputDrained
              ? wire.recognized
                  ? VoiceHomePhase.wakeProcessing
                  : VoiceHomePhase.wakeRecognizing
              : VoiceHomePhase.listening,
        );
      }
    } on XiaozhiConnectionException catch (error) {
      if (_owns(wire)) _fail(voiceWakeConnectionReason(error.failure));
    } catch (_) {
      if (_owns(wire)) _fail(VoiceWakeDiagReason.wireFailure);
    }
  }

  Future<void> _acquirePlayback() async {
    if (!await _playback.acquire()) {
      throw StateError('Phiên âm thanh hiện không khả dụng.');
    }
    _focus = true;
    _diagnostics.mark(VoiceWakeDiagEvent.playbackFocusReady);
  }

  void _awaitRecognition(_WakeWire wire) {
    if (!_owns(wire) || wire.replying) return;
    if (wire.recognized) {
      _phase?.call(VoiceHomePhase.wakeProcessing);
      return;
    }
    _phase?.call(VoiceHomePhase.wakeRecognizing);
    wire.recognitionDeadline?.cancel();
    wire.recognitionDeadline = Timer(recognitionLimit, () {
      if (_owns(wire) && !wire.recognized && !wire.replying) {
        _diagnostics.mark(VoiceWakeDiagEvent.recognitionTimeout);
        _diagnostics.endVoiceTurn();
        _retire(wire);
      }
    });
  }

  void _onWire(_WakeWire wire, XiaozhiServiceEvent event) {
    if (!_owns(wire)) return;
    if (event.type == XiaozhiServiceEventType.disconnected ||
        event.type == XiaozhiServiceEventType.error) {
      _fail(
        event.type == XiaozhiServiceEventType.disconnected
            ? VoiceWakeDiagReason.disconnected
            : VoiceWakeDiagReason.wireFailure,
      );
      return;
    }
    if (event.type == XiaozhiServiceEventType.userMessage &&
        event.data is String &&
        (event.data as String).trim().isNotEmpty &&
        !wire.awaitingFollowup &&
        !wire.replying) {
      wire.recognized = true;
      wire.recognitionDeadline?.cancel();
      if (wire.audio.inputDrained) _phase?.call(VoiceHomePhase.wakeProcessing);
    }
    if (event.type == XiaozhiServiceEventType.autoVoicePhase) {
      switch (event.data) {
        case XiaozhiAutoVoicePhase.playing:
          wire.recognitionDeadline?.cancel();
          if (!wire.replying || wire.awaitingFollowup) {
            _clearBargeDetector();
            if (!wire.interrupting) _discardBargePreRoll(wire);
          }
          wire.replying = true;
          wire.awaitingFollowup = false;
          wire.followupRevision++;
          _deadline?.cancel();
          _deadline = Timer(turnLimit, () {
            if (_owns(wire)) _fail(VoiceWakeDiagReason.turnTimeout);
          });
          _clearLocalBuffers();
        case XiaozhiAutoVoicePhase.interrupted:
          _fail(VoiceWakeDiagReason.replyInterrupted);
          return;
      }
    }
    _emit(event);
  }

  Future<void> _beginFollowup(_WakeWire wire) async {
    if (!_owns(wire) || wire.awaitingFollowup) return;
    if (_candidate case final pending?) _endCandidate(pending, accepted: false);
    final revision = ++wire.followupRevision;
    _deadline?.cancel();
    wire.audio.setMuted(true);
    _clearLocalBuffers();
    try {
      final prepare = beforeFollowup;
      if (prepare != null) await prepare().timeout(followupHandshakeLimit);
      if (!_owns(wire) || revision != wire.followupRevision) return;
      _vad!.reset();
      wire.replying = false;
      wire.awaitingFollowup = true;
      if (wire.bargePreRoll.isNotEmpty) {
        // Confirm continued near-end speech *after* acoustic tail. A false
        // detection may silence the reply, but cannot upload its own echo.
        wire.bargeConfirmDeadline = Timer(_bargeConfirmWindow, () {
          _diagnostics.mark(VoiceWakeDiagEvent.bargeExpired);
          _discardBargePreRoll(wire);
        });
      }
      wire.deadlineGraceUsed = false;
      _diagnostics.mark(VoiceWakeDiagEvent.followupOpened);
      _phase?.call(VoiceHomePhase.awaitingFollowup);
      _deadline = Timer(followupWindow, () => _expireFollowup(wire));
      // Offline-confirmed short correction may have ended before the flush.
      // Commit exactly the verified onset once; do not require extra speech.
      if (wire.bargeVerified &&
          wire.bargePreRoll.isNotEmpty &&
          _canVoiceBargeIn())
        _resumeFollowup(wire);
    } catch (_) {
      if (_owns(wire)) _fail(VoiceWakeDiagReason.playbackUnavailable);
    }
  }

  void _expireFollowup(_WakeWire wire) {
    if (!_owns(wire) || !wire.awaitingFollowup) return;
    // A candidate that began just before the deadline may finish its short
    // VAD decision window. Noise cannot extend the wait repeatedly.
    if (!wire.deadlineGraceUsed &&
        _vadWindow.any((v) => v == VoiceWakeDecision.speech)) {
      wire.deadlineGraceUsed = true;
      _deadline = Timer(
        const Duration(milliseconds: 200),
        () => _expireFollowup(wire),
      );
      return;
    }
    _diagnostics.mark(VoiceWakeDiagEvent.followupExpired);
    _retire(wire);
  }

  void _resumeFollowup(_WakeWire wire) {
    if (!_owns(wire) || !wire.awaitingFollowup) return;
    _deadline?.cancel();
    wire.awaitingFollowup = false;
    wire.sealed = false;
    wire.recognized = false;
    wire.recognitionDeadline?.cancel();
    wire.recognitionDeadline = null;
    wire.quietFrames = 0;
    wire.inputFrames = 0;
    wire.audio.resetInput();
    _diagnostics.beginVoiceTurn();
    if (!wire.engine.resumeAutoVoiceAfterDrain()) {
      _fail(VoiceWakeDiagReason.wireFailure);
      return;
    }
    // Accepted new VAD after the speaker flush is the first moment we may
    // send the bounded overlapping onset. Never send pre-roll if confirmation
    // timed out; normal follow-up remains available.
    wire.bargeConfirmDeadline?.cancel();
    wire.bargeConfirmDeadline = null;
    if (!_canVoiceBargeIn()) _discardBargePreRoll(wire);
    if (wire.bargePreRoll.isNotEmpty) {
      _diagnostics.mark(
        VoiceWakeDiagEvent.bargeConfirmed,
        frames: wire.bargePreRoll.length,
      );
    }
    wire.bargeVerified = false;
    while (wire.bargePreRoll.isNotEmpty) {
      if (!wire.audio.enqueue(wire.bargePreRoll.removeFirst(), _maxQueue)) {
        _discardBargePreRoll(wire);
        _fail(VoiceWakeDiagReason.queueLimit);
        return;
      }
    }
    while (_ring.length > (_postKeyword ? _postKeywordPreFrames : _preFrames)) {
      _wipe(_ring.removeFirst());
    }
    while (_ring.isNotEmpty) {
      wire.audio.enqueue(_ring.removeFirst(), _maxQueue);
    }
    _vadWindow.clear();
    _deadline = Timer(turnLimit, () {
      if (_owns(wire)) _fail(VoiceWakeDiagReason.turnTimeout);
    });
    _diagnostics.mark(VoiceWakeDiagEvent.followupSpeech);
    _phase?.call(VoiceHomePhase.listening);
  }

  void _retire(_WakeWire wire) {
    _deadline?.cancel();
    wire.recognitionDeadline?.cancel();
    _armed = false;
    wire.audio.invalidate();
    _discardBargePreRoll(wire);
    _clearBargeDetector();
    _wire = null;
    _clearLocalBuffers();
    _closingWire = wire;
    final task = _retiring = _closeWire(wire);
    _phase?.call(VoiceHomePhase.wakeReturning);
    unawaited(
      task.then<void>(
        (_) {
          if (!identical(_retiring, task)) return;
          _retiring = null;
          _closingWire = null;
          if (!_current) return;
          try {
            _vad!.reset();
            _armed = true;
            _diagnostics.mark(VoiceWakeDiagEvent.rearmed);
            _phase?.call(
              stopOnIdle ? VoiceHomePhase.standby : VoiceHomePhase.wakeStandby,
            );
          } catch (_) {
            _fail(VoiceWakeDiagReason.detectorFailed);
          }
        },
        onError: (Object _) {
          // Retain the uncertain cleanup for stop to observe.
          if (_current) _fail(VoiceWakeDiagReason.cleanupFailed);
        },
      ),
    );
  }

  void _fail(VoiceWakeDiagReason reason) {
    if (_closed || _faulted) return;
    _failure = reason;
    _diagnostics.mark(VoiceWakeDiagEvent.failed, reason: reason);
    _diagnostics.endVoiceTurn();
    _faulted = true;
    _armed = false;
    _deadline?.cancel();
    _wire?.recognitionDeadline?.cancel();
    _wire?.audio.invalidate();
    if (_wire case final wire?) _discardBargePreRoll(wire);
    _clearBargeDetector();
    _clearLocalBuffers();
    _emit(
      const XiaozhiServiceEvent(
        XiaozhiServiceEventType.error,
        'Chưa nghe trọn câu. Hãy bật lại.',
      ),
    );
  }

  void _clearLocalBuffers() {
    _framer.finish(flush: false);
    while (_ring.isNotEmpty) {
      _wipe(_ring.removeFirst());
    }
    _vadWindow.clear();
  }

  Future<void> _closeWire(_WakeWire wire) async {
    try {
      await wire.engine.closeHomeVoice();
    } finally {
      try {
        await _audioAcquire;
      } catch (_) {
        // A failed focus request cannot authorize audio upload.
      }
      if (_focus) {
        await _playback.release();
        _focus = false;
      }
      _audioAcquire = null;
    }
  }

  @override
  Future<void> stop() async {
    if (!_closed) {
      _diagnostics.mark(VoiceWakeDiagEvent.stopRequested, reason: _failure);
    }
    _diagnostics.endVoiceTurn();
    _closed = true;
    _armed = false;
    _deadline?.cancel();
    _phase = null;
    _clearLocalBuffers();
    final wire = _wire;
    if (wire != null) _discardBargePreRoll(wire);
    _clearBargeDetector();
    wire?.recognitionDeadline?.cancel();
    wire?.audio.invalidate();
    // Start both stops without waiting for a late hello to release mic.
    final stopCapture = _stopCapture();
    _closingWire ??= wire;
    final closing = _closingWire;
    _retiring ??= closing == null ? null : _closeWire(closing);
    _wire = null;
    try {
      await Future.wait<void>([stopCapture, if (_retiring != null) _retiring!]);
      _closingWire = null;
    } catch (_) {
      _failure = VoiceWakeDiagReason.cleanupFailed;
      rethrow;
    } finally {
      // A retained uncertain closing wire is retried on explicit stop.
      _retiring = null;
      await _interruptions?.cancel();
      await _noisy?.cancel();
      await _routes?.cancel();
      _routes = null;
      _interruptions = null;
      _noisy = null;
      _vad?.close();
      _vad = null;
      _diagnostics.end(_failure ?? VoiceWakeDiagReason.stopped);
    }
  }

  Future<void> _stopCapture() async {
    try {
      await _boot;
    } catch (_) {
      // The platform may have started before reporting an error.
    }
    await _capture.close();
    _diagnostics.mark(VoiceWakeDiagEvent.recorderReleased);
  }
}

class _WakeWire {
  _WakeWire(this.engine, this.audio);
  final XiaozhiService engine;
  final _WakeWireAudio audio;
  bool awaitingFollowup = false;
  bool deadlineGraceUsed = false;
  int followupRevision = 0;
  bool replying = false;
  bool interrupting = false;
  final bargePreRoll = ListQueue<Uint8List>();
  Timer? bargeConfirmDeadline;
  bool bargeVerified = false;
  bool sealed = false;
  bool recognized = false;
  Timer? recognitionDeadline;
  int quietFrames = 0;
  int inputFrames = 0;
}

class _BargeCandidate {
  _BargeCandidate(this.wire);
  final _WakeWire wire;
  Timer? deadline;
  bool ducked = false;
  bool verifying = false;
  Uint8List? snapshot;
}

void _wipe(Uint8List bytes) => bytes.fillRange(0, bytes.length, 0);

/// The Xiaozhi wire consumes the already-owned mic. Before release(), it sees
/// no Opus frames. Its stop() never stops/reopens the physical recorder.
class _WakeWireAudio implements XiaozhiAudio, XiaozhiPlaybackDrain {
  _WakeWireAudio(
    this._playback,
    this._fail,
    this._testEncode,
    this._diagnostics,
  );
  final VoiceWakePlayback _playback;
  final VoidCallback _fail;
  final Uint8List Function(Uint8List)? _testEncode;
  final VoiceWakeDiagnostics _diagnostics;
  int _acceptedPcmFrames = 0;
  bool _reported = false;
  final _pending = ListQueue<Uint8List>();
  final _out = StreamController<Uint8List>.broadcast(sync: true);
  SimpleOpusEncoder? _encoder;
  Timer? _pacer;
  bool _valid = true;
  bool _released = false;
  bool _muted = false;
  bool get muted => _muted || !_valid;
  bool get released => _released && _valid;
  bool inputDrained = false;
  VoidCallback? _whenInputDrained;

  @override
  Stream<Uint8List> get frames => _out.stream;

  bool enqueue(Uint8List frame, int limit) {
    if (muted) {
      _wipe(frame);
      return true;
    }
    if (_pending.length >= limit) {
      _wipe(frame);
      return false;
    }
    _pending.addLast(frame);
    if (kDebugMode && _acceptedPcmFrames < 1000) _acceptedPcmFrames++;
    _pump();
    return true;
  }

  @override
  Future<void> start() async {
    if (!_valid) throw StateError('Lượt nói đã hủy.');
  }

  void release() {
    if (!_valid || _released) return;
    _released = true;
    _pump();
  }

  void resetInput() {
    _whenInputDrained = null;
    inputDrained = false;
    _clear();
  }

  void seal(VoidCallback whenDrained) {
    _whenInputDrained = whenDrained;
    _pump();
  }

  void _finishSealed() {
    final callback = _whenInputDrained;
    if (callback == null || !released || muted || _pending.length >= 3) return;
    _whenInputDrained = null;
    inputDrained = true;
    _clear(); // Drop only an incomplete PCM frame, not an already sent packet.
    callback();
  }

  void _pump() {
    if (!_released || muted || _pacer != null) return;
    if (_pending.length < 3) {
      _finishSealed();
      return;
    }
    final pcm = Uint8List(1920);
    for (var i = 0; i < 3; i++) {
      final next = _pending.removeFirst();
      pcm.setRange(i * 640, (i + 1) * 640, next);
      _wipe(next);
    }
    try {
      final packet = _testEncode?.call(pcm) ?? _encode(pcm);
      if (!muted && packet.isNotEmpty) _out.add(packet);
    } catch (_) {
      _fail();
    } finally {
      _wipe(pcm);
    }
    if (!muted && _pending.length >= 3) {
      // Catch up at no more than 3x realtime; preserve order and yield so a
      // stop/downstream failure can invalidate the remaining backlog.
      _pacer = Timer(const Duration(milliseconds: 20), () {
        _pacer = null;
        _pump();
      });
    } else {
      _finishSealed();
    }
  }

  Uint8List _encode(Uint8List pcm) {
    final values = Int16List(960);
    final view = ByteData.sublistView(pcm);
    for (var i = 0; i < values.length; i++) {
      values[i] = view.getInt16(i * 2, Endian.little);
    }
    try {
      final encoder =
          _encoder ??= SimpleOpusEncoder(
            sampleRate: 16000,
            channels: 1,
            application: Application.voip,
          );
      return Uint8List.fromList(encoder.encode(input: values));
    } finally {
      values.fillRange(0, values.length, 0);
    }
  }

  void _clear() {
    _pacer?.cancel();
    _pacer = null;
    while (_pending.isNotEmpty) {
      _wipe(_pending.removeFirst());
    }
  }

  void invalidate() {
    if (!_valid) return;
    _valid = false;
    if (kDebugMode && !_reported) {
      _reported = true;
      _diagnostics.mark(
        VoiceWakeDiagEvent.inputSummary,
        frames: _acceptedPcmFrames,
        bytes: _acceptedPcmFrames * 640,
      );
    }
    _whenInputDrained = null;
    _clear();
    _encoder?.destroy();
    _encoder = null;
    unawaited(_out.close());
  }

  @override
  Future<void> stop({required bool flush}) async => invalidate();

  @override
  void setMuted(bool muted) {
    _muted = muted;
    if (muted) _clear();
  }

  @override
  Future<void> play(Uint8List bytes) async {
    // After hello the service may receive unsolicited binary before the
    // half-duplex gate exists. Never play that into the held mic.
    if (released && _muted) await _playback.play(bytes);
  }

  @override
  Future<void> stopPlaying() => _playback.stop();
  @override
  Future<bool> waitForPlaybackDrain() => _playback.waitForPlaybackDrain();
}
