import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/xiaozhi_config.dart';
import 'voice_wake_diagnostics.dart';
import 'xiaozhi_service.dart';

enum VoiceHomePhase {
  loading,
  noProfile,
  permissionRequired,
  standby,
  wakeStarting,
  wakeStandby,
  wakeReturning,
  awaitingFollowup,
  wakeRecognizing,
  wakeProcessing,
  connecting,
  listening,
  replying,
  interrupted,
  stopping,
  error,
}

abstract interface class HomeVoicePort {
  Future<void> connect();
  Future<void> start();

  /// Cancel pending work immediately; complete only once transport and audio
  /// have stopped, or throw if the caller cannot rely on successful teardown.
  Future<void> stop();

  void addListener(XiaozhiServiceListener listener);
  void removeListener(XiaozhiServiceListener listener);
}

abstract interface class HomeWakePort implements HomeVoicePort {
  Future<void> arm(void Function(VoiceHomePhase) onPhase);
}

abstract interface class HomeInterruptPort {
  bool get canInterrupt;
  Future<void> interruptReply();
}

class _LiveVoice {
  _LiveVoice(this.port);
  final HomeVoicePort port;
  late final XiaozhiServiceListener listener;
  bool acceptsVoice = false;
}

/// A single foreground voice owner. The app does not yet have a reliable
/// active-speech/inactivity signal: no automatic silence timer is armed here.
class VoiceHomeController extends ChangeNotifier {
  VoiceHomeController({
    required HomeVoicePort Function(XiaozhiConfig) createPort,
    HomeWakePort Function(XiaozhiConfig)? createWakePort,
    required Future<PermissionStatus> Function() micPermissionStatus,
    required Future<PermissionStatus> Function() requestMicPermission,
    required Future<void> Function(bool) persistAutoListen,
    void Function(XiaozhiConfig, XiaozhiServiceEvent)? onAcceptedEvent,
    VoiceWakeDiagnostics? wakeDiagnostics,
  }) : _createPort = createPort,
       _createWakePort = createWakePort,
       _micPermissionStatus = micPermissionStatus,
       _requestMicPermission = requestMicPermission,
       _persistAutoListen = persistAutoListen,
       _onAcceptedEvent = onAcceptedEvent,
       _wakeDiag =
           wakeDiagnostics ??
           VoiceWakeDiagnostics(VoiceWakeDiagScope.foregroundEntry);

  final HomeVoicePort Function(XiaozhiConfig) _createPort;
  final HomeWakePort Function(XiaozhiConfig)? _createWakePort;
  final Future<PermissionStatus> Function() _micPermissionStatus;
  final Future<PermissionStatus> Function() _requestMicPermission;
  final Future<void> Function(bool) _persistAutoListen;
  final void Function(XiaozhiConfig, XiaozhiServiceEvent)? _onAcceptedEvent;
  final VoiceWakeDiagnostics _wakeDiag;

  VoiceHomePhase _phase = VoiceHomePhase.loading;
  XiaozhiConfig? _profile;
  XiaozhiVoiceCaption? _caption;
  _LiveVoice? _live;
  HomeVoicePort? _unsafePort;
  Future<void>? _closing;
  Future<void> _preferencesTail = Future.value();
  bool _trayVisible = false;
  bool _autoListen = false;
  bool _foreground = true;
  PermissionStatus? _permission;
  bool _initialized = false;
  bool _disposed = false;
  bool _requestInFlight = false;
  bool _wakeError = false;
  int _generation = 0;
  int _preferenceGeneration = 0;

  VoiceHomePhase get phase => _phase;
  bool get trayVisible => _trayVisible;
  XiaozhiVoiceCaption? get caption => _caption;
  bool get autoListen => _autoListen;
  XiaozhiConfig? get profile => _profile;
  PermissionStatus? get microphonePermission => _permission;
  bool get foreground => _foreground;
  bool get supportsWake => _createWakePort != null;
  bool get wakeActive =>
      _phase == VoiceHomePhase.wakeStarting ||
      _live?.port is HomeWakePort ||
      _unsafePort is HomeWakePort;
  bool get wakeError => _wakeError;

  bool get canInterrupt {
    final port = _live?.port;
    return _foreground &&
        !_disposed &&
        port is HomeInterruptPort &&
        (port as HomeInterruptPort).canInterrupt;
  }

  Future<void> interruptReply() async {
    final port = _live?.port;
    if (!canInterrupt || port is! HomeInterruptPort) return;
    _caption = null;
    notifyListeners();
    await (port as HomeInterruptPort).interruptReply();
  }

  /// On a teardown error the UI must not claim the microphone is off.
  bool get cleanupUncertain => _unsafePort != null;

  Future<void> initialize({
    required XiaozhiConfig? profile,
    required bool autoListen,
    bool foreground = true,
  }) async {
    if (_initialized || _disposed) return;
    _initialized = true;
    _profile = profile;
    _autoListen = autoListen;
    _foreground = _foreground && foreground;
    _setPhase(_idlePhase);
    if (!_foreground || profile == null) return;
    if (_autoListen) {
      await _start();
    } else {
      await _refreshPermission();
    }
  }

  Future<void> replaceProfile(XiaozhiConfig? profile) async {
    if (_disposed || _sameProfile(_profile, profile)) return;
    _profile = profile;
    _permission = null;
    try {
      await pauseAndHide(reason: VoiceWakeDiagReason.profileChanged);
    } on StateError {
      return;
    }
    if (!_disposed && _foreground && profile != null) {
      await _refreshPermission();
    }
  }

  Future<void> setAutoListen(bool value) async {
    if (_disposed) return;
    final epoch = ++_preferenceGeneration;
    final write = _preferencesTail.then((_) => _persistAutoListen(value));
    _preferencesTail = write.then<void>((_) {}, onError: (Object _) {});
    try {
      await write;
    } catch (_) {
      throw StateError('Không lưu được tùy chọn tự nghe.');
    }
    if (_disposed || epoch != _preferenceGeneration || _autoListen == value) {
      return;
    }
    _autoListen = value;
    notifyListeners();
  }

  Future<void> tapFace() async {
    if (_disposed || !_foreground) return;
    if (!_trayVisible) {
      tapBackground();
      return;
    }
    switch (_phase) {
      case VoiceHomePhase.connecting:
      case VoiceHomePhase.wakeStarting:
      case VoiceHomePhase.wakeStandby:
      case VoiceHomePhase.wakeReturning:
      case VoiceHomePhase.wakeRecognizing:
      case VoiceHomePhase.wakeProcessing:
      case VoiceHomePhase.awaitingFollowup:
      case VoiceHomePhase.listening:
      case VoiceHomePhase.replying:
      case VoiceHomePhase.interrupted:
        try {
          await _pause(hideTray: false);
        } on StateError {
          // The observable error phase preserves the truthful mic status.
        }
      case VoiceHomePhase.standby:
        await _start();
      case VoiceHomePhase.error:
        if (_profile == null && _unsafePort != null) {
          try {
            await _pause(hideTray: false);
          } on StateError {
            // Still unsafe; retain the failed port for another explicit retry.
          }
        } else {
          await _start();
        }
      case VoiceHomePhase.loading:
      case VoiceHomePhase.noProfile:
      case VoiceHomePhase.permissionRequired:
      case VoiceHomePhase.stopping:
        return;
    }
  }

  Future<void> armWake() async {
    if (!supportsWake ||
        (_phase != VoiceHomePhase.standby && _phase != VoiceHomePhase.error)) {
      return;
    }
    await _start(wake: true);
  }

  void tapBackground() {
    if (_disposed || !_foreground) return;
    _trayVisible = !_trayVisible;
    notifyListeners();
  }

  void hideTray() {
    if (_disposed || !_trayVisible) return;
    _trayVisible = false;
    notifyListeners();
  }

  /// When this completes successfully it is safe to move to another screen.
  Future<void> pauseAndHide({
    VoiceWakeDiagReason reason = VoiceWakeDiagReason.userStopped,
  }) => _pause(hideTray: true, reason: reason);

  Future<void> setForeground(bool value) async {
    if (_disposed || _foreground == value) return;
    _foreground = value;
    _wakeDiag.mark(
      VoiceWakeDiagEvent.lifecycle,
      reason:
          value
              ? VoiceWakeDiagReason.foreground
              : VoiceWakeDiagReason.background,
    );
    if (!value) {
      try {
        await pauseAndHide(reason: VoiceWakeDiagReason.lifecycle);
      } on StateError {
        // This is a lifecycle callback, not an authorization to ignore failure
        // and start another recorder.
      }
    } else {
      // Foreground bounces do not start a new recording session.
      await _refreshPermission();
    }
  }

  /// Only wire this to an explicit permission button. Authorization does not
  /// start voice; it readies the screen for a deliberate user action.
  Future<void> authorizeMicrophone() async {
    if (_disposed ||
        !_foreground ||
        _profile == null ||
        _requestInFlight ||
        _phase != VoiceHomePhase.permissionRequired ||
        _permission?.isPermanentlyDenied == true ||
        _permission?.isRestricted == true) {
      return;
    }
    final epoch = _generation;
    final requestedProfile = _profile;
    _requestInFlight = true;
    try {
      final status = await _requestMicPermission();
      if (!_isCurrent(epoch)) {
        // The OS prompt can briefly pause the app. Refresh only permission
        // display for the same profile if it has already returned; no start.
        if (_foreground &&
            _phase == VoiceHomePhase.permissionRequired &&
            identical(_profile, requestedProfile)) {
          _permission = status;
          _setPhase(_idlePhase);
        }
        return;
      }
      _permission = status;
      _setPhase(_idlePhase);
    } catch (_) {
      if (_isCurrent(epoch)) _setPhase(VoiceHomePhase.error);
    } finally {
      _requestInFlight = false;
    }
  }

  VoiceHomePhase get _idlePhase =>
      _profile == null
          ? VoiceHomePhase.noProfile
          : _permission != null && !_permission!.isGranted
          ? VoiceHomePhase.permissionRequired
          : VoiceHomePhase.standby;

  bool _isCurrent(int epoch) =>
      !_disposed && _foreground && epoch == _generation;

  void _setPhase(VoiceHomePhase phase) {
    _phase = phase;
    if (!_disposed) notifyListeners();
  }

  Future<void> _refreshPermission() async {
    if (_disposed || !_foreground || !_initialized || _profile == null) return;
    final epoch = _generation;
    try {
      final status = await _micPermissionStatus();
      if (!_isCurrent(epoch)) return;
      _permission = status;
      if (_live == null &&
          _unsafePort == null &&
          _closing == null &&
          _phase != VoiceHomePhase.connecting &&
          _phase != VoiceHomePhase.wakeStarting &&
          _phase != VoiceHomePhase.stopping) {
        _setPhase(_idlePhase);
      }
    } catch (_) {
      if (_isCurrent(epoch)) _setPhase(VoiceHomePhase.error);
    }
  }

  Future<void> _start({bool wake = false}) async {
    if (_disposed ||
        !_foreground ||
        _profile == null ||
        _live != null ||
        _phase == VoiceHomePhase.connecting ||
        _phase == VoiceHomePhase.wakeStarting ||
        _phase == VoiceHomePhase.stopping) {
      return;
    }
    final profile = _profile!;
    final epoch = ++_generation;
    _wakeError = false;
    if (wake) {
      _wakeDiag.begin();
      _wakeDiag.mark(VoiceWakeDiagEvent.armRequested);
    }
    _setPhase(wake ? VoiceHomePhase.wakeStarting : VoiceHomePhase.connecting);
    try {
      await _shutdown();
      if (!_isCurrent(epoch)) return;
      final status = await _micPermissionStatus();
      if (!_isCurrent(epoch)) return;
      _permission = status;
      if (!status.isGranted) {
        if (wake) {
          _wakeDiag.mark(
            VoiceWakeDiagEvent.armBlocked,
            reason: VoiceWakeDiagReason.permissionDenied,
          );
          _wakeDiag.end(VoiceWakeDiagReason.permissionDenied);
        }
        _setPhase(VoiceHomePhase.permissionRequired);
        return;
      }
      final port = wake ? _createWakePort!(profile) : _createPort(profile);
      final live = _LiveVoice(port);
      live.listener = (event) => _receive(epoch, live, profile, event);
      _live = live;
      live.port.addListener(live.listener);
      if (!_isCurrent(epoch)) return;
      if (port is HomeWakePort) {
        live.acceptsVoice = true;
        await port.arm((phase) {
          if (!_isCurrent(epoch) || !identical(_live, live)) return;
          if (phase == VoiceHomePhase.wakeStandby ||
              phase == VoiceHomePhase.interrupted ||
              phase == VoiceHomePhase.wakeReturning) {
            _caption = null;
          }
          if (phase == VoiceHomePhase.standby) {
            unawaited(pauseAndHide().catchError((Object _) {}));
          } else {
            _setPhase(phase);
          }
        });
        if (_isCurrent(epoch) && identical(_live, live)) {
          _wakeDiag.mark(VoiceWakeDiagEvent.armAccepted);
        }
        return;
      }
      await live.port.connect();
      if (!_isCurrent(epoch)) return;
      live.acceptsVoice = true;
      await live.port.start();
      if (!_isCurrent(epoch)) return;
      if (_phase == VoiceHomePhase.connecting) {
        _setPhase(VoiceHomePhase.listening);
      }
    } catch (_) {
      if (!_isCurrent(epoch)) return;
      await _failCurrent(reason: VoiceWakeDiagReason.startFailed);
    }
  }

  void _receive(
    int epoch,
    _LiveVoice live,
    XiaozhiConfig profile,
    XiaozhiServiceEvent event,
  ) {
    if (!_isCurrent(epoch) || !identical(_live, live)) return;
    switch (event.type) {
      case XiaozhiServiceEventType.error:
      case XiaozhiServiceEventType.disconnected:
        unawaited(_failCurrent());
      case XiaozhiServiceEventType.autoVoicePhase:
        final value = event.data;
        if (!live.acceptsVoice || value is! XiaozhiAutoVoicePhase) return;
        if (value == XiaozhiAutoVoicePhase.interrupted) _caption = null;
        _setPhase(switch (value) {
          XiaozhiAutoVoicePhase.listening => VoiceHomePhase.listening,
          XiaozhiAutoVoicePhase.playing => VoiceHomePhase.replying,
          XiaozhiAutoVoicePhase.interrupted => VoiceHomePhase.interrupted,
        });
        if (_isCurrent(epoch) && live.port is! HomeWakePort) {
          _onAcceptedEvent?.call(profile, event);
        }
      case XiaozhiServiceEventType.voiceCaption:
        final value = event.data;
        if (!live.acceptsVoice ||
            value is! XiaozhiVoiceCaption ||
            value.text.trim().isEmpty ||
            _phase == VoiceHomePhase.interrupted) {
          return;
        }
        _caption = value;
        notifyListeners();
        if (_isCurrent(epoch) && live.port is! HomeWakePort) {
          _onAcceptedEvent?.call(profile, event);
        }
      case XiaozhiServiceEventType.connected:
      case XiaozhiServiceEventType.userMessage:
      case XiaozhiServiceEventType.textMessage:
        return;
    }
  }

  Future<void> _failCurrent({
    VoiceWakeDiagReason reason = VoiceWakeDiagReason.wireFailure,
  }) async {
    try {
      _wakeError = wakeActive || _phase == VoiceHomePhase.wakeStarting;
      await _pause(
        hideTray: false,
        result: VoiceHomePhase.error,
        reason: reason,
      );
    } on StateError {
      // Already in error; the failed port remains blocked until safe cleanup.
    }
  }

  Future<void> _pause({
    required bool hideTray,
    VoiceHomePhase? result,
    VoiceWakeDiagReason reason = VoiceWakeDiagReason.userStopped,
  }) async {
    if (_disposed) return;
    final epoch = ++_generation;
    _wakeDiag.mark(VoiceWakeDiagEvent.stopRequested, reason: reason);
    _caption = null;
    if (result != VoiceHomePhase.error) _wakeError = false;
    if (hideTray) _trayVisible = false;
    if (_live != null || _closing != null || _unsafePort != null) {
      // Invalidate events/starts and initiate teardown before notifying UI.
      final shutdown = _shutdown();
      _setPhase(VoiceHomePhase.stopping);
      try {
        await shutdown;
      } catch (_) {
        if (!_disposed && epoch == _generation) {
          _wakeDiag.mark(
            VoiceWakeDiagEvent.failed,
            reason: VoiceWakeDiagReason.cleanupFailed,
          );
          _setPhase(VoiceHomePhase.error);
        }
        throw StateError('Chưa xác nhận đã dừng thu âm.');
      }
    }
    if (!_disposed && epoch == _generation) {
      _wakeDiag.mark(VoiceWakeDiagEvent.stopConfirmed, reason: reason);
      _wakeDiag.end(reason);
      _setPhase(result ?? (_initialized ? _idlePhase : VoiceHomePhase.loading));
    }
  }

  Future<void> _shutdown() {
    final closing = _closing;
    if (closing != null) return closing;
    final live = _live;
    final port = live?.port ?? _unsafePort;
    if (port == null) return Future.value();
    _live = null;
    _unsafePort = null;
    if (live != null) live.port.removeListener(live.listener);
    final future = Future<void>.sync(port.stop).then<void>(
      (_) {
        _closing = null;
      },
      onError: (Object _) {
        _closing = null;
        _unsafePort = port;
        throw StateError('Chưa xác nhận đã dừng thu âm.');
      },
    );
    return _closing = future;
  }

  static bool _sameProfile(XiaozhiConfig? a, XiaozhiConfig? b) =>
      identical(a, b) ||
      a != null &&
          b != null &&
          a.id == b.id &&
          a.name == b.name &&
          a.websocketUrl == b.websocketUrl &&
          a.macAddress == b.macAddress &&
          a.clientId == b.clientId &&
          a.token == b.token &&
          a.otaEndpoint == b.otaEndpoint;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _wakeDiag.end(VoiceWakeDiagReason.disposed);
    _generation++;
    _caption = null;
    unawaited(_shutdown().catchError((Object _) {}));
    super.dispose();
  }
}
