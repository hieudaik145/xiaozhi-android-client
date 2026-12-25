import '../models/wake_phrase.dart';
import 'dart:async';
import 'dart:collection';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/xiaozhi_config.dart';
import '../utils/audio_util.dart';
import 'android_voice_wake_port.dart';
import 'voice_home_controller.dart';
import 'voice_wake_diagnostics.dart';
import 'xiaozhi_service.dart';

typedef LockWakeMessage = void Function(String event, Object? data);

abstract interface class LockWakeBridge {
  void attach(LockWakeMessage receive);
  void detach();
  Future<void> call(String action, [Object? arguments]);
}

class AndroidLockWakeBridge implements LockWakeBridge {
  static const _channel = MethodChannel('robotai/lock-wake');
  static AndroidLockWakeBridge? _attached;

  @override
  void attach(LockWakeMessage receive) {
    _attached = this;
    _channel.setMethodCallHandler((call) async {
      if (identical(_attached, this)) receive(call.method, call.arguments);
    });
  }

  @override
  void detach() {
    if (!identical(_attached, this)) return;
    _attached = null;
    _channel.setMethodCallHandler(null);
  }

  @override
  Future<void> call(String action, [Object? arguments]) async {
    if (await _channel.invokeMethod<bool>(action, arguments) != true) {
      throw StateError('Android chưa xác nhận thao tác mic.');
    }
  }
}

class _OfflineBargeVerifier implements VoiceWakeBargeVerifier {
  static const _channel = MethodChannel('robotai/barge-verifier');
  @override
  Future<bool> prepare() async =>
      await _channel.invokeMethod<bool>('prepare') == true;
  @override
  Future<bool> verify(Uint8List capturedPcm) async =>
      await _channel.invokeMethod<bool>('verify', capturedPcm) == true;
}

typedef LockWakeTurnFactory =
    HomeWakePort Function(
      XiaozhiConfig profile,
      VoiceWakeCapture capture,
      VoiceWakePlayback playback,
      bool Function() current,
    );

/// This controller does not own a physical microphone. Only the Android
/// foreground service decides when to detect a keyword and lets a bounded,
/// strictly post-cue command stream reach the existing single-turn pipeline.
class AndroidLockWakeController extends ChangeNotifier {
  AndroidLockWakeController({
    LockWakeBridge? bridge,
    LockWakeTurnFactory? createTurn,
    VoiceWakePlayback? output,
    VoiceWakeDiagnostics? diagnostics,
  }) : _bridge = bridge ?? AndroidLockWakeBridge(),
       _createTurn = createTurn,
       _testOutput = output,
       _diag = diagnostics ?? VoiceWakeDiagnostics(VoiceWakeDiagScope.lock) {
    _bridge.attach(_receive);
  }

  final LockWakeBridge _bridge;
  final LockWakeTurnFactory? _createTurn;
  bool continuous = false;
  bool _bargeVisible = true;
  // Private debug trial only. Release builds retain tap interruption.
  static const _commProbe =
      kDebugMode && bool.fromEnvironment('ROBOTAI_COMM_AEC_PROBE');
  static const _commAutoCut =
      kDebugMode && bool.fromEnvironment('ROBOTAI_COMM_AEC_AUTO_CUT');
  bool voiceBargeIn =
      kDebugMode && const bool.fromEnvironment('ROBOTAI_EXPERIMENTAL_BARGE_IN');
  bool _manualOnlySession = false;
  bool _manualOnArmed = false;
  bool get _probeSession => _commProbe && _manualOnlySession;
  Duration followupWindow = const Duration(seconds: 15);
  bool allowLocked = true;
  bool cueEnabled = true;
  final VoiceWakePlayback? _testOutput;
  final VoiceWakeDiagnostics _diag;
  var _generation = 0;
  var _enabled = false;
  var _disposed = false;
  var _uncertain = false;
  var _finishingTurn = false;
  var _mayAcceptKeyword = false;
  var _ui = '';
  String _nativeState = '';
  static int _manualSequence = 0;
  int? _pendingManual;
  Completer<void>? _manualReady;
  bool _manualTurn = false;

  bool get canStartManual =>
      _enabled &&
      !_disposed &&
      !_uncertain &&
      _stopping == null &&
      _nativeState == 'armed' &&
      _mayAcceptKeyword &&
      _turn == null &&
      !_finishingTurn &&
      _pendingManual == null;

  bool get canInterrupt {
    final port = _turn?.port;
    return active &&
        !_disposed &&
        !_finishingTurn &&
        port is HomeInterruptPort &&
        (port as HomeInterruptPort).canInterrupt;
  }

  Future<void> interruptReply() async {
    final port = _turn?.port;
    if (!canInterrupt || port is! HomeInterruptPort) return;
    _caption = null;
    notifyListeners();
    await (port as HomeInterruptPort).interruptReply();
  }

  /// Bypass KWS on the already-owned native recorder. Never open a second mic.
  Future<void> startManual() async {
    if (!canStartManual) return;
    final generation = _generation;
    final request = ++_manualSequence;
    _pendingManual = request;
    final ready = _manualReady = Completer<void>();
    _changed('Đang mở lượt nói…');
    try {
      // Channel ACK and ownership event may be delivered in either order.
      await Future.wait<void>([
        _bridge.call('manualCommand', request),
        ready.future,
      ]).timeout(const Duration(seconds: 2));
    } catch (_) {
      // A keyword can win the main-thread race. Do not tear down its valid turn.
      if (_current(generation) && _turn == null && _nativeState != 'cue') {
        await stop(reason: VoiceWakeDiagReason.nativeFailure);
      }
    } finally {
      if (_pendingManual == request) _pendingManual = null;
      if (identical(_manualReady, ready)) _manualReady = null;
      if (!_disposed) notifyListeners();
    }
  }

  XiaozhiConfig? _profile;
  _LockTurn? _turn;
  _LockTurn? _closingTurn;
  Future<void>? _stopping;
  Future<void>? _retiring;
  XiaozhiVoiceCaption? _caption;

  bool get active => _enabled || _stopping != null || _uncertain;
  String? get status => active ? _ui : null;
  XiaozhiVoiceCaption? get caption => _caption;

  void _changed(String value) {
    _ui = value;
    if (!_disposed) notifyListeners();
  }

  /// An Activity/engine recreation never assumes a still-running service is
  /// ours. Prove its microphone stopped before the ordinary Home may start.
  Future<void> clearOrphanedService() async {
    if (active || _disposed) return;
    try {
      await _bridge.call('stop').timeout(const Duration(seconds: 3));
    } catch (_) {
      _uncertain = true;
      _changed('Chưa xác nhận mic đã tắt');
    }
  }

  Future<void> start(
    XiaozhiConfig profile, {
    bool manualOnArmed = false,
  }) async {
    if (active || _disposed) return;
    final generation = ++_generation;
    _enabled = true;
    _manualOnlySession = manualOnArmed;
    _manualOnArmed = manualOnArmed;
    _mayAcceptKeyword = false;
    _profile = profile;
    _caption = null;
    _diag.begin();
    _diag.mark(VoiceWakeDiagEvent.armRequested);
    _changed(
      manualOnArmed ? 'Đang mở microphone…' : 'Đang bật $robotWakePhrase…',
    );
    try {
      await _bridge.call(
        _probeSession
            ? (cueEnabled
                ? 'startProbeForeground'
                : 'startQuietProbeForeground')
            : (allowLocked && !manualOnArmed)
            ? (cueEnabled ? 'start' : 'startQuiet')
            : (cueEnabled ? 'startForeground' : 'startQuietForeground'),
      );
      if (_current(generation)) _diag.mark(VoiceWakeDiagEvent.armAccepted);
    } catch (_) {
      if (generation == _generation)
        await stop(reason: VoiceWakeDiagReason.startFailed);
      throw StateError('Không bật được $robotWakePhrase.');
    }
  }

  void noteLifecycle(VoiceWakeDiagReason reason) {
    _bargeVisible = reason == VoiceWakeDiagReason.foreground;
    if (!_bargeVisible && _turn?.port is AndroidVoiceWakePort) {
      (_turn!.port as AndroidVoiceWakePort).cancelVoiceBargeIn();
    }
    _diag.mark(VoiceWakeDiagEvent.lifecycle, reason: reason);
    if ((_manualOnlySession || !allowLocked || _pendingManual != null) &&
        reason != VoiceWakeDiagReason.foreground &&
        active) {
      // stop() invalidates the generation synchronously before its first await.
      // Reject queued native frames while Android propagates pause/lock.
      unawaited(stop(reason: reason).catchError((Object _) {}));
    }
  }

  bool _current(int generation) =>
      _enabled && !_disposed && _stopping == null && generation == _generation;

  void _receive(String event, Object? data) {
    if (_disposed || !_enabled) return;
    switch (event) {
      case 'state':
        if (data is String) _nativeState = data;
        switch (data) {
          case 'armed':
            if (_turn == null && !_finishingTurn) {
              _mayAcceptKeyword = true;
              _diag.mark(VoiceWakeDiagEvent.rearmed);
              if (_manualOnArmed) {
                _manualOnArmed = false;
                unawaited(startManual());
              } else {
                _changed('Đang chờ $robotWakePhrase · tối đa 10 phút');
              }
            }
          case 'cue':
            _diag.mark(VoiceWakeDiagEvent.cueStarted);
            _changed('Sắp đến lượt bạn…');
          case 'command':
            _diag.mark(VoiceWakeDiagEvent.commandOpened);
            if (_pendingManual == null)
              _changed(
                cueEnabled && !_manualTurn
                    ? 'Nói câu hỏi sau tiếng báo'
                    : 'Mời bạn nói câu hỏi',
              );
          case 'stopping':
          case 'off':
          case 'error':
            _mayAcceptKeyword = false;
            unawaited(
              stop(
                reason:
                    data == 'error'
                        ? VoiceWakeDiagReason.nativeFailure
                        : VoiceWakeDiagReason.nativeStopping,
              ).catchError((Object _) {}),
            );
        }
      case 'keyword':
        if (!_mayAcceptKeyword || _turn != null || _finishingTurn) return;
        _mayAcceptKeyword = false;
        _pendingManual = null;
        if (_manualReady?.isCompleted == false) _manualReady!.complete();
        _manualTurn = false;
        _diag.mark(VoiceWakeDiagEvent.keywordAccepted);
        _openTurn();
      case 'manualCommand':
        if (data is! int ||
            data != _pendingManual ||
            _nativeState != 'command' ||
            !_mayAcceptKeyword ||
            _turn != null ||
            _finishingTurn)
          return;
        _mayAcceptKeyword = false;
        _manualTurn = true;
        _openTurn();
        if (_manualReady?.isCompleted == false) _manualReady!.complete();
      case 'pcm':
        final turn = _turn;
        if (turn != null && data is Uint8List && _current(turn.generation)) {
          if (!turn.capture.add(data)) {
            unawaited(
              stop(
                reason: VoiceWakeDiagReason.queueLimit,
              ).catchError((Object _) {}),
            );
          }
        }
      case 'bargePcm':
        final turn = _turn;
        if ((voiceBargeIn || _probeSession) &&
            _bargeVisible &&
            turn != null &&
            data is Uint8List &&
            _current(turn.generation) &&
            turn.port is AndroidVoiceWakePort) {
          (turn.port as AndroidVoiceWakePort).acceptBargeInPcm(data);
        }
      case 'bargeUnavailable':
        if (_turn?.port is AndroidVoiceWakePort) {
          (_turn!.port as AndroidVoiceWakePort).cancelVoiceBargeIn();
        }
      case 'commandExpired':
        _diag.mark(
          VoiceWakeDiagEvent.commandExpired,
          reason: VoiceWakeDiagReason.commandWindow,
        );
        final turn = _turn;
        if (turn == null) {
          // A cue arrived but there was no accepted command owner.
          if (!_finishingTurn)
            unawaited(
              stop(
                reason: VoiceWakeDiagReason.commandWindow,
              ).catchError((Object _) {}),
            );
        } else if (turn.phase != VoiceHomePhase.wakeRecognizing &&
            turn.phase != VoiceHomePhase.wakeProcessing &&
            turn.phase != VoiceHomePhase.replying &&
            turn.phase != VoiceHomePhase.wakeReturning) {
          _finishTurn(turn);
        }
    }
  }

  void _openTurn() {
    final generation = _generation;
    final profile = _profile;
    if (profile == null || !_current(generation)) return;
    final capture = _PostCueCapture(_diag);
    final turnDiagnostics = VoiceWakeDiagnostics(VoiceWakeDiagScope.lockTurn);
    late final _LockTurn turn;
    bool current() =>
        _current(generation) && identical(_turn, turn) && !_finishingTurn;
    final playback = _HeldWakePlayback(
      bridge: _bridge,
      delegate:
          _testOutput ??
          _LockWakeOutput(turnDiagnostics, (reason) {
            if (current())
              unawaited(stop(reason: reason).catchError((Object _) {}));
          }, communicationProbe: _probeSession),
      isCurrent: current,
      experimentalBargeIn: voiceBargeIn || _probeSession,
      onAec:
          (ready) => turnDiagnostics.mark(
            ready
                ? VoiceWakeDiagEvent.bargeAecReady
                : VoiceWakeDiagEvent.bargeAecUnavailable,
          ),
      onHold: () => _diag.mark(VoiceWakeDiagEvent.holdConfirmed),
      unavailable: () {
        if (current())
          unawaited(
            stop(
              reason: VoiceWakeDiagReason.playbackUnavailable,
            ).catchError((Object _) {}),
          );
      },
    );
    try {
      final port =
          _createTurn?.call(profile, capture, playback, current) ??
          AndroidVoiceWakePort(
            profile,
            capture: capture,
            playback: playback,
            postKeyword: true,
            isForeground: current,
            continuous: continuous,
            voiceBargeIn: voiceBargeIn || _probeSession,
            bargeProbeOnly: _probeSession && !_commAutoCut,
            playbackBargeOnly: _probeSession,
            bargeVerifier:
                _probeSession && _commAutoCut ? _OfflineBargeVerifier() : null,
            canVoiceBargeIn: () => _bargeVisible,
            followupWindow: followupWindow,
            beforeFollowup: () async {
              await playback.prepareForFollowup();
              if (!current()) throw StateError('Lượt nói đã kết thúc.');
              await _bridge.call('followup${followupWindow.inSeconds}');
            },
            diagnostics: turnDiagnostics,
          );
      turn = _LockTurn(generation, port, capture);
      _turn = turn;
      turn.listener = (event) {
        if (!current()) return;
        if (event.type == XiaozhiServiceEventType.error ||
            event.type == XiaozhiServiceEventType.disconnected) {
          _finishTurn(turn);
        } else if (event.type == XiaozhiServiceEventType.voiceCaption &&
            event.data is XiaozhiVoiceCaption) {
          _caption = event.data as XiaozhiVoiceCaption;
          notifyListeners();
        } else if (event.type == XiaozhiServiceEventType.autoVoicePhase &&
            event.data == XiaozhiAutoVoicePhase.playing) {
          turn.phase = VoiceHomePhase.replying;
          _changed('Robot đang trả lời');
        }
      };
      port.addListener(turn.listener);
      unawaited(_armTurn(turn));
    } catch (_) {
      capture.invalidate();
      unawaited(
        stop(reason: VoiceWakeDiagReason.startFailed).catchError((Object _) {}),
      );
    }
  }

  Future<void> _armTurn(_LockTurn turn) async {
    bool isTurn() =>
        _current(turn.generation) && identical(_turn, turn) && !_finishingTurn;
    try {
      await turn.port.arm((phase) {
        if (!isTurn()) return;
        final previous = turn.phase;
        turn.phase = phase;
        switch (phase) {
          case VoiceHomePhase.wakeStandby:
            if (previous == VoiceHomePhase.wakeReturning) {
              _finishTurn(turn);
            } else {
              _changed(
                cueEnabled && !_manualTurn
                    ? 'Nói câu hỏi sau tiếng báo'
                    : 'Mời bạn nói câu hỏi',
              );
            }
          case VoiceHomePhase.interrupted:
            _caption = null;
            _changed('Đang ngắt lời…');
          case VoiceHomePhase.awaitingFollowup:
            _caption = null;
            _changed('Mời bạn nói tiếp');
          case VoiceHomePhase.connecting:
            unawaited(_extendSpeech(turn));
            _changed('Đang kết nối cho câu hỏi…');
          case VoiceHomePhase.listening:
            unawaited(_extendSpeech(turn));
            _changed('Đang gửi câu hỏi…');
          case VoiceHomePhase.wakeRecognizing:
            _changed('Đang nhận diện câu hỏi…');
          case VoiceHomePhase.wakeProcessing:
            _changed('Đang đợi phản hồi…');
          case VoiceHomePhase.wakeReturning:
            _changed('Quay về chờ $robotWakePhrase…');
          default:
            break;
        }
      });
      if (isTurn()) turn.capture.release();
    } catch (_) {
      if (isTurn()) _finishTurn(turn);
    }
  }

  Future<void> _extendSpeech(_LockTurn turn) async {
    if (!_current(turn.generation) || !identical(_turn, turn)) return;
    try {
      await _bridge.call('speechStarted');
    } catch (_) {
      if (identical(_turn, turn))
        await stop(reason: VoiceWakeDiagReason.inputLost);
    }
  }

  void _finishTurn(_LockTurn turn) {
    if (!identical(_turn, turn) || _finishingTurn) return;
    _finishingTurn = true;
    _turn = null;
    _caption = null;
    turn.capture.invalidate();
    turn.port.removeListener(turn.listener);
    _closingTurn = turn;
    final close = _retiring = Future<void>.sync(turn.port.stop);
    _changed('Quay về chờ $robotWakePhrase…');
    unawaited(
      close
          .then<void>(
            (_) async {
              if (!identical(_retiring, close)) return;
              _retiring = null;
              _closingTurn = null;
              _finishingTurn = false;
              _diag.mark(VoiceWakeDiagEvent.commandRetired);
              if (!_current(turn.generation)) return;
              if (_manualOnlySession) {
                await stop(reason: VoiceWakeDiagReason.completed);
                return;
              }
              try {
                // The wire has been retired before native KWS resumes. The native
                // callback "armed", not the preceding command or hold, enables a hit.
                await _bridge.call('rearm');
              } catch (_) {
                if (_current(turn.generation))
                  await stop(reason: VoiceWakeDiagReason.startFailed);
              }
            },
            onError: (Object _) async {
              if (_current(turn.generation))
                await stop(
                  reason: VoiceWakeDiagReason.cleanupFailed,
                ).catchError((Object _) {});
            },
          )
          .catchError((Object _) {}),
    );
  }

  Future<void> stop({
    VoiceWakeDiagReason reason = VoiceWakeDiagReason.userStopped,
  }) {
    if (_stopping case final pending?) return pending;
    if (!active) return Future.value();
    _diag.mark(VoiceWakeDiagEvent.stopRequested, reason: reason);
    ++_generation;
    _enabled = false;
    _manualOnlySession = false;
    _manualOnArmed = false;
    _nativeState = '';
    if (_manualReady?.isCompleted == false) _manualReady!.complete();
    _pendingManual = null;
    _manualTurn = false;
    _mayAcceptKeyword = false;
    _profile = null;
    _caption = null;
    final turn = _turn;
    _turn = null;
    if (turn != null) {
      turn.capture.invalidate();
      turn.port.removeListener(turn.listener);
      _closingTurn = turn;
    }
    final settling = _retiring;
    final stop =
        _stopping = _settleStop(
          settling == null ? _closingTurn : null,
          settling,
          reason,
        );
    _changed('Đang tắt mic $robotWakePhrase…');
    return stop;
  }

  Future<void> _settleStop(
    _LockTurn? turn,
    Future<void>? settling,
    VoiceWakeDiagReason reason,
  ) async {
    try {
      await Future.wait<void>([
        Future<void>.sync(() => _bridge.call('stop')),
        if (turn != null) Future<void>.sync(turn.port.stop),
        if (settling != null) settling,
      ]);
      _closingTurn = null;
      _uncertain = false;
      _diag.mark(VoiceWakeDiagEvent.stopConfirmed, reason: reason);
      _diag.end(reason);
    } catch (_) {
      _uncertain = true;
      _diag.mark(
        VoiceWakeDiagEvent.failed,
        reason: VoiceWakeDiagReason.cleanupFailed,
      );
      throw StateError('Chưa xác nhận đã tắt mic $robotWakePhrase.');
    } finally {
      _finishingTurn = false;
      _stopping = null;
      _retiring = null;
      _changed(_uncertain ? 'Chưa xác nhận mic đã tắt' : '');
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    final closing = stop(reason: VoiceWakeDiagReason.disposed);
    _disposed = true;
    _bridge.detach();
    unawaited(closing.catchError((Object _) {}));
    super.dispose();
  }
}

class _LockTurn {
  _LockTurn(this.generation, this.port, this.capture);
  final int generation;
  final HomeWakePort port;
  final _PostCueCapture capture;
  late final XiaozhiServiceListener listener;
  VoiceHomePhase phase = VoiceHomePhase.wakeStarting;
}

class _PostCueCapture implements VoiceWakeCapture {
  _PostCueCapture(this._diag);
  final VoiceWakeDiagnostics _diag;
  int _frames = 0;
  int _bytes = 0;
  static const _limit = 8;
  final _buffer = ListQueue<Uint8List>();
  void Function(Uint8List)? _pcm;
  bool _ready = false;
  bool _valid = true;

  @override
  Future<void> open(
    bool Function() current,
    void Function(Uint8List) pcm,
    VoidCallback onInputLost,
  ) async {
    if (!_valid || !current()) throw StateError('Lượt nói đã hủy.');
    _pcm = pcm;
  }

  bool add(Uint8List bytes) {
    if (!_valid) return true;
    if (bytes.isEmpty || bytes.length > 1280 || bytes.length.isOdd)
      return false;
    if (_ready) {
      _pcm?.call(bytes);
    } else {
      if (_buffer.length >= _limit) return false;
      _buffer.addLast(Uint8List.fromList(bytes));
    }
    if (kDebugMode) {
      _frames++;
      _bytes += bytes.length;
    }
    return true;
  }

  void release() {
    if (!_valid) return;
    _ready = true;
    while (_buffer.isNotEmpty) {
      final frame = _buffer.removeFirst();
      try {
        _pcm?.call(frame);
      } finally {
        frame.fillRange(0, frame.length, 0);
      }
    }
  }

  void invalidate() {
    if (_valid)
      _diag.mark(
        VoiceWakeDiagEvent.postCueSummary,
        frames: _frames,
        bytes: _bytes,
      );
    _valid = false;
    _pcm = null;
    while (_buffer.isNotEmpty) {
      final frame = _buffer.removeFirst();
      frame.fillRange(0, frame.length, 0);
    }
  }

  @override
  Future<void> close() async => invalidate();
}

/// Do not play a downlink packet until native has synchronously closed its
/// microphone command gate and promoted the explicitly started service.
class _HeldWakePlayback
    implements
        VoiceWakePlayback,
        VoiceWakeInterruptPlayback,
        VoiceWakeDuckPlayback {
  _HeldWakePlayback({
    required LockWakeBridge bridge,
    required VoiceWakePlayback delegate,
    required bool Function() isCurrent,
    required bool experimentalBargeIn,
    required void Function(bool) onAec,
    required VoidCallback onHold,
    required VoidCallback unavailable,
  }) : _bridge = bridge,
       _delegate = delegate,
       _isCurrent = isCurrent,
       _experimentalBargeIn = experimentalBargeIn,
       _onAec = onAec,
       _onHold = onHold,
       _unavailable = unavailable;

  final LockWakeBridge _bridge;
  final VoiceWakePlayback _delegate;
  final bool Function() _isCurrent;
  final bool _experimentalBargeIn;
  final void Function(bool) _onAec;
  final VoidCallback _onHold;
  final VoidCallback _unavailable;
  bool _stopped = false;
  bool _focus = false;
  Future<void>? _prepared;
  int _playRevision = 0;
  bool _aecReady = false;
  bool _bargeReady = false;
  @override
  bool get bargeInReady => _current && _bargeReady;
  bool get _current => !_stopped && _isCurrent();

  @override
  Future<bool> acquire() async => _current;

  @override
  Future<bool> setBargeDuck(bool enabled) async {
    final delegate = _delegate;
    if (enabled && !bargeInReady) return false;
    if (delegate is! VoiceWakeDuckPlayback) return !enabled;
    return (delegate as VoiceWakeDuckPlayback).setBargeDuck(enabled);
  }

  @override
  Future<void> prepareForFollowup() async {
    _bargeReady = false;
    _aecReady = false;
    await _prepared;
    if (!_current) throw StateError('Lượt đã kết thúc.');
    await release();
    _prepared = null;
  }

  Future<void> _prepare() async {
    if (!_current) return;
    if (_experimentalBargeIn) {
      try {
        await _bridge.call('holdBargeIn');
        _aecReady = true;
        _onAec(true);
      } catch (_) {
        _onAec(false);
        // No hardware AEC / foreground route: retain existing half-duplex.
        await _bridge.call('hold');
      }
    } else {
      await _bridge.call('hold');
    }
    if (!_current) return;
    _onHold();
    _focus = await _delegate.acquire();
    if (_current && !_focus) throw StateError('Không mở được âm thanh.');
  }

  @override
  Future<void> play(Uint8List packet) async {
    final revision = _playRevision;
    try {
      await (_prepared ??= _prepare());
      if (_current && _focus && revision == _playRevision) {
        await _delegate.play(packet);
        if (_current && revision == _playRevision) _bargeReady = _aecReady;
      }
    } catch (_) {
      if (_current) _unavailable();
      rethrow;
    }
  }

  @override
  Future<void> interruptForFollowup() async {
    _playRevision++;
    final prepared = _prepared;
    if (prepared != null) {
      await prepared;
    } else {
      await _bridge.call('hold');
    }
    if (!_current) throw StateError('Lượt đã kết thúc.');
    await _delegate.stop();
  }

  @override
  Future<void> stop() async {
    _playRevision++;
    _bargeReady = false;
    _aecReady = false;
    _stopped = true;
    try {
      await _prepared;
    } catch (_) {
      // Focus failure cannot authorize playback.
    }
    await _delegate.stop();
  }

  @override
  Future<void> release() async {
    if (!_focus) return;
    await _delegate.release();
    _focus = false;
  }

  @override
  Future<bool> waitForPlaybackDrain() async {
    await _prepared;
    return _current && await _delegate.waitForPlaybackDrain();
  }
}

class _LockWakeOutput implements VoiceWakePlayback, VoiceWakeDuckPlayback {
  _LockWakeOutput(
    VoiceWakeDiagnostics diagnostics,
    this._interrupt, {
    this.communicationProbe = false,
  }) : _queue = VoiceWakePlayerQueueDiagnostics(diagnostics);
  final bool communicationProbe;
  final VoiceWakePlayerQueueDiagnostics _queue;
  final void Function(VoiceWakeDiagReason) _interrupt;
  StreamSubscription<AudioInterruptionEvent>? _interruptions;
  StreamSubscription<void>? _noisy;

  @override
  Future<bool> acquire() async {
    await _interruptions?.cancel();
    await _noisy?.cancel();
    final session = await AudioSession.instance;
    _interruptions = session.interruptionEventStream.listen((event) {
      if (event.begin) _interrupt(VoiceWakeDiagReason.focusLost);
    });
    _noisy = session.becomingNoisyEventStream.listen(
      (_) => _interrupt(VoiceWakeDiagReason.routeChanged),
    );
    if (communicationProbe) {
      await AudioUtil.stopPlaying();
      await session.configure(
        const AudioSessionConfiguration(
          androidAudioAttributes: AndroidAudioAttributes(
            contentType: AndroidAudioContentType.speech,
            usage: AndroidAudioUsage.voiceCommunication,
          ),
        ),
      );
    } else {
      await session.configure(const AudioSessionConfiguration.speech());
    }
    return session.setActive(true);
  }

  @override
  Future<void> release() async {
    final session = await AudioSession.instance;
    await session.setActive(false);
  }

  @override
  Future<void> play(Uint8List packet) => AudioUtil.playOpusData(
    packet,
    onPlayerFeed: kDebugMode ? _queue.accepted : null,
    communicationProbe: communicationProbe,
  );
  @override
  Future<void> stop() async {
    await _interruptions?.cancel();
    await _noisy?.cancel();
    _interruptions = null;
    _noisy = null;
    try {
      await AudioUtil.stopPlaying();
    } finally {
      _queue.finish();
    }
  }

  @override
  Future<bool> setBargeDuck(bool enabled) => AudioUtil.setBargeDuck(enabled);

  @override
  Future<bool> waitForPlaybackDrain() => AudioUtil.waitForPlaybackDrain();
}
