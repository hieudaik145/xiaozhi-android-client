import '../models/wake_phrase.dart';
import 'dart:async';
import 'dart:io' show Platform;

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/xiaozhi_config.dart';
import '../models/voice_preferences.dart';
import '../providers/config_provider.dart';
import '../providers/conversation_provider.dart';
import '../services/android_lock_wake_controller.dart';
import '../services/android_voice_wake_port.dart';
import '../services/voice_home_controller.dart';
import '../services/voice_home_history.dart';
import '../services/voice_wake_diagnostics.dart';
import '../services/xiaozhi_ota_service.dart';
import '../services/xiaozhi_service.dart';
import '../services/xiaozhi_websocket_manager.dart';
import '../widgets/voice_home_view.dart';
import 'home_screen.dart';
import 'settings_screen.dart';

/// Keeps the launcher independent from navigation into existing conversations.
/// No port is constructed until the controller accepts an eligible foreground
/// start. Selecting a profile and opening Home do not create a conversation.
class VoiceHomeScreen extends StatefulWidget {
  const VoiceHomeScreen({
    super.key,
    this.controller,
    this.preferences,
    this.lockWake,
  });

  final VoiceHomeController? controller;
  final SharedPreferences? preferences;
  final AndroidLockWakeController? lockWake;

  static const profileKey = ConfigProvider.voiceHomeProfileKey;
  static const autoListenKey = ConfigProvider.voiceHomeAutoListenKey;

  @override
  State<VoiceHomeScreen> createState() => _VoiceHomeScreenState();
}

class _VoiceHomeScreenState extends State<VoiceHomeScreen>
    with WidgetsBindingObserver {
  final _voicePreferences = VoicePreferences();
  VoiceHomeController? _controller;
  AndroidLockWakeController? _lockWake;
  bool _askingLockWake = false;
  bool _manualStarting = false;
  int _keywordIntent = 0;
  final _faceFocus = FocusNode(debugLabel: 'Robot voice action');
  final _stopFocus = FocusNode(debugLabel: 'Stop microphone');
  final _lockEntryDiag = VoiceWakeDiagnostics(VoiceWakeDiagScope.lockEntry);
  SharedPreferences? _prefs;
  ConfigProvider? _profiles;
  VoiceHomeHistory? _history;
  String? _chosenId;
  bool _opening = false;
  bool _ready = false;
  bool _loadFailed = false;
  bool _changedWhileOpening = false;
  static const _surface = Color(0xff0a0e1a);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initialize());
    });
  }

  Future<void> _initialize() async {
    final profiles = context.read<ConfigProvider>();
    final storage = widget.preferences;
    SharedPreferences preferences;
    try {
      preferences = storage ?? await SharedPreferences.getInstance();
      await profiles.initialized;
      await _voicePreferences.load();
      _voicePreferences.addListener(_changed);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
      return;
    }
    if (!mounted) return;
    _prefs = preferences;
    _profiles = profiles;
    final selected = preferences.get(VoiceHomeScreen.profileKey);
    _chosenId = selected is String ? selected : null;
    final controller =
        widget.controller ??
        VoiceHomeController(
          createPort:
              (profile) => _NativeVoiceHomePort(
                profile,
                onInterrupted: () => _run(_pause()),
              ),
          createWakePort:
              !kIsWeb && defaultTargetPlatform == TargetPlatform.android
                  ? (profile) => AndroidVoiceWakePort(
                    profile,
                    continuous: _voicePreferences.continuous,
                    voiceBargeIn:
                        kDebugMode &&
                        const bool.fromEnvironment(
                          'ROBOTAI_EXPERIMENTAL_BARGE_IN',
                        ),
                    followupWindow: Duration(
                      seconds: _voicePreferences.followupSeconds,
                    ),
                    stopOnIdle: true,
                    firstSpeechLimit: const Duration(seconds: 8),
                  )
                  : null,
          micPermissionStatus: () => Permission.microphone.status,
          requestMicPermission: () => Permission.microphone.request(),
          persistAutoListen:
              (enabled) => profiles.setVoiceHomeAutoListen(
                enabled,
                _controller?.profile,
              ),
          onAcceptedEvent: _onAcceptedEvent,
        );
    final lockWake =
        _lockWake =
            widget.lockWake ??
            (!kIsWeb &&
                    Platform.isAndroid &&
                    defaultTargetPlatform == TargetPlatform.android &&
                    widget.controller == null
                ? AndroidLockWakeController()
                : null);
    lockWake?.addListener(_changed);
    // A new Activity cannot inherit consent or race a retiring native mic.
    await lockWake?.clearOrphanedService();
    if (!mounted) {
      if (widget.controller == null) controller.dispose();
      return;
    }
    controller.addListener(_changed);
    profiles.addListener(_profileChanged);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    setState(() => _controller = controller);
    await controller.initialize(
      profile: _selectedProfile(),
      autoListen: false,
      foreground: lifecycle == AppLifecycleState.resumed,
    );
    if (!mounted) return;
    _ready = true;
    if (_changedWhileOpening) {
      _changedWhileOpening = false;
      _profileChanged();
    }
    setState(() {});
  }

  XiaozhiConfig? _selectedProfile() {
    final profiles = _profiles;
    if (profiles == null || profiles.loadFailed || _chosenId == null) {
      return null;
    }
    return profiles.xiaozhiConfigs
        .where((p) => p.id == _chosenId && _canUse(p))
        .firstOrNull;
  }

  static bool _canUse(XiaozhiConfig profile) {
    if (profile.id.trim().isEmpty || profile.macAddress.trim().isEmpty)
      return false;
    try {
      // The normal transport and OTA trust checks remain authoritative.
      XiaozhiWebSocketManager.endpointFor(profile.websocketUrl, profile.token);
      if (profile.otaEndpoint case final ota?) {
        if (profile.clientId?.trim().isNotEmpty != true) return false;
        XiaozhiOtaSession.trustedWebsocket(
          XiaozhiOtaSession.parseEndpoint(ota),
          profile.websocketUrl,
          profile.token,
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _profileChanged() {
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    _chosenId = _profiles?.selectedVoiceHomeId;
    final next = _selectedProfile();
    if (identical(next, controller.profile)) return;
    // Also invalidate an initialization already awaiting permission/connect.
    if (!_ready) _changedWhileOpening = true;
    _history?.resetSession();
    _run(_updateProfile(next));
  }

  Future<void> _updateProfile(XiaozhiConfig? next) async {
    final controller = _controller;
    if (controller == null) return;
    // replaceProfile invalidates a pending start synchronously and never dials.
    final trustChanged =
        !ConfigProvider.hasSameVoiceTrust(controller.profile, next);
    final replacing = controller.replaceProfile(next);
    try {
      await _lockWake?.stop(reason: VoiceWakeDiagReason.profileChanged);
      if (trustChanged && controller.autoListen) {
        await controller.setAutoListen(false);
      }
    } finally {
      await replacing;
    }
  }

  void _onAcceptedEvent(XiaozhiConfig profile, XiaozhiServiceEvent event) {
    if (!mounted || _opening) return;
    if (_history == null) {
      final data = event.data;
      if (event.type != XiaozhiServiceEventType.voiceCaption ||
          data is! XiaozhiVoiceCaption ||
          data.speaker != XiaozhiCaptionSpeaker.user ||
          data.text.trim().isEmpty) {
        return;
      }
      _history = VoiceHomeHistory(
        context.read<ConversationProvider>(),
        _prefs!,
      );
    }
    _history!.accept(profile, event);
  }

  Future<void> _pause({
    VoiceWakeDiagReason reason = VoiceWakeDiagReason.userStopped,
  }) async {
    ++_keywordIntent; // navigation/stop permanently cancels a pending arm request.
    _history?.resetSession();
    await Future.wait<void>([
      if (_controller != null) _controller!.pauseAndHide(reason: reason),
      if (_lockWake != null) _lockWake!.stop(reason: reason),
    ]);
  }

  Future<void> _stopFromControls() async {
    final restoreFocus = _stopFocus.hasFocus;
    await _pause();
    if (mounted && restoreFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true)
          _faceFocus.requestFocus();
      });
    }
  }

  void _run(Future<void> operation) {
    unawaited(
      operation.catchError((Object _) {
        // UI/controller expose only fixed Vietnamese copy, not transport detail.
      }),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _history?.resetSession();
    _lockWake?.noteLifecycle(switch (state) {
      AppLifecycleState.resumed => VoiceWakeDiagReason.foreground,
      AppLifecycleState.inactive => VoiceWakeDiagReason.inactive,
      AppLifecycleState.hidden => VoiceWakeDiagReason.hidden,
      AppLifecycleState.paused => VoiceWakeDiagReason.paused,
      AppLifecycleState.detached => VoiceWakeDiagReason.detached,
    });
    if (_controller case final controller?) {
      _run(controller.setForeground(state == AppLifecycleState.resumed));
    }
  }

  @override
  void dispose() {
    _faceFocus.dispose();
    _stopFocus.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _voicePreferences.removeListener(_changed);
    _voicePreferences.dispose();
    _profiles?.removeListener(_profileChanged);
    _history?.dispose();
    final lockWake = _lockWake;
    lockWake?.removeListener(_changed);
    if (widget.lockWake == null) {
      lockWake?.dispose();
    } else if (lockWake != null) {
      _run(lockWake.stop());
    }
    final controller = _controller;
    controller?.removeListener(_changed);
    if (widget.controller == null) {
      controller?.dispose();
    } else if (controller != null) {
      _run(controller.pauseAndHide());
    }
    super.dispose();
  }

  Future<void> _navigate(WidgetBuilder builder) async {
    if (_opening || !mounted) return;
    _opening = true;
    try {
      // Do not navigate on ambiguous cleanup. Closing the Home WebSocket and
      // confirming the recorder is stopped precede any Settings/chat action.
      await _pause(reason: VoiceWakeDiagReason.navigation);
      if (!mounted) return;
      if (_controller?.foreground == false) return;
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: builder));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Chưa dừng được phiên giọng nói. Hãy thử lại.'),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  static const _directProbe =
      kDebugMode && bool.fromEnvironment('ROBOTAI_COMM_AEC_PROBE');

  Future<void> _armLockWake({bool manualProbe = false}) async {
    final lockWake = _lockWake;
    final controller = _controller;
    final profile = controller?.profile;
    if (_askingLockWake ||
        _manualStarting ||
        _opening ||
        lockWake == null ||
        (!manualProbe && !_voicePreferences.keywordEnabled) ||
        lockWake.active ||
        controller == null ||
        controller.wakeActive ||
        controller.cleanupUncertain ||
        {
          VoiceHomePhase.connecting,
          VoiceHomePhase.listening,
          VoiceHomePhase.replying,
          VoiceHomePhase.stopping,
        }.contains(controller.phase) ||
        profile == null ||
        ModalRoute.isCurrentOf(context) != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _askingLockWake = true;
    final intent = ++_keywordIntent;
    _lockEntryDiag.begin();
    _lockEntryDiag.mark(VoiceWakeDiagEvent.armRequested);
    var outcome = VoiceWakeDiagReason.startFailed;
    bool visible() =>
        mounted &&
        intent == _keywordIntent &&
        (manualProbe || _voicePreferences.keywordEnabled) &&
        !_opening &&
        controller.foreground &&
        identical(controller.profile, profile) &&
        ModalRoute.isCurrentOf(context) == true &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    try {
      if (Uri.tryParse(profile.websocketUrl)?.scheme != 'wss') {
        outcome = VoiceWakeDiagReason.invalidProfile;
        _lockWakeNotice(
          '$robotWakePhrase khi khóa màn cần hồ sơ WebSocket bảo mật (WSS).',
        );
        return;
      }
      // Never hand a live/closing ordinary recorder to the native service.
      await controller.pauseAndHide(reason: VoiceWakeDiagReason.handoff);
      if (!visible()) {
        outcome = VoiceWakeDiagReason.lifecycle;
        return;
      }
      if (!(await Permission.microphone.status).isGranted) {
        outcome = VoiceWakeDiagReason.permissionDenied;
        _lockWakeNotice('Cấp quyền mic trước khi bật $robotWakePhrase.');
        return;
      }
      var notification = await Permission.notification.status;
      if (!notification.isGranted &&
          !notification.isPermanentlyDenied &&
          !notification.isRestricted &&
          visible()) {
        notification = await Permission.notification.request();
      }
      if (!notification.isGranted) {
        outcome = VoiceWakeDiagReason.notificationDenied;
        if (mounted)
          _lockWakeNotice('Bật thông báo Android để có nút Tắt mic.');
        return;
      }
      if (!visible()) {
        outcome = VoiceWakeDiagReason.lifecycle;
        if (mounted && !_opening && identical(controller.profile, profile)) {
          _lockWakeNotice('Quay lại màn robot rồi bật $robotWakePhrase.');
        }
        return;
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      lockWake.continuous = _voicePreferences.continuous;
      lockWake.followupWindow = Duration(
        seconds: _voicePreferences.followupSeconds,
      );
      lockWake.allowLocked =
          !manualProbe && _voicePreferences.effectiveLockScreen;
      lockWake.cueEnabled = !manualProbe && _voicePreferences.cue;
      await lockWake.start(profile, manualOnArmed: manualProbe);
      outcome = VoiceWakeDiagReason.completed;
    } catch (_) {
      if (mounted) {
        _lockWakeNotice(
          'Chưa bật được $robotWakePhrase. Kiểm tra quyền mic và thông báo.',
        );
      }
    } finally {
      _lockEntryDiag.mark(
        outcome == VoiceWakeDiagReason.completed
            ? VoiceWakeDiagEvent.armAccepted
            : VoiceWakeDiagEvent.armBlocked,
        reason: outcome,
      );
      _lockEntryDiag.end(outcome);
      if (mounted) {
        setState(() => _askingLockWake = false);
      } else {
        _askingLockWake = false;
      }
    }
  }

  void _lockWakeNotice(String message) {
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    // Keep the retry/stop control tappable while explaining a permission error.
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 118),
        content: Text(message),
      ),
    );
  }

  Future<void> _startManual() async {
    final controller = _controller;
    if (_opening ||
        _askingLockWake ||
        _manualStarting ||
        !_ready ||
        controller == null ||
        !controller.foreground ||
        ModalRoute.isCurrentOf(context) != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    if (_directProbe &&
        _lockWake != null &&
        !_lockWake!.active &&
        controller.supportsWake &&
        !controller.wakeActive &&
        !controller.cleanupUncertain) {
      await _armLockWake(manualProbe: true);
      return;
    }
    setState(() => _manualStarting = true);
    try {
      final lock = _lockWake;
      if (lock?.active == true) {
        // Reuse the service's mic; never open the ordinary recorder in parallel.
        if (lock!.canStartManual) await lock.startManual();
        return;
      }
      if (!controller.supportsWake ||
          controller.wakeActive ||
          controller.cleanupUncertain)
        return;
      await controller.armWake();
    } finally {
      if (mounted) setState(() => _manualStarting = false);
    }
  }

  bool _openingMicSettings = false;

  Future<void> _openMicrophoneSettings() async {
    if (_openingMicSettings || ModalRoute.isCurrentOf(context) != true) return;
    _openingMicSettings = true;
    var opened = false;
    try {
      opened = await openAppSettings();
    } catch (_) {
      // Keep the manual recovery path available if Android refuses the intent.
    } finally {
      _openingMicSettings = false;
    }
    if (mounted && !opened && ModalRoute.isCurrentOf(context) == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Mở Cài đặt Android → Ứng dụng → RobotAI → Quyền.'),
        ),
      );
    }
  }

  Widget _profileScreen() => const HomeProfileSelectionScreen();

  Future<void> _selectProfile() => _navigate((_) => _profileScreen());

  void _showSettings({bool manual = false}) {
    _run(
      _navigate(
        (_) => SettingsScreen(
          openXiaozhi: manual,
          voiceHomeEntry: true,
          voicePreferences: _voicePreferences,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final safeToExit =
        controller != null &&
        !_opening &&
        !controller.trayVisible &&
        !controller.cleanupUncertain &&
        _lockWake?.active != true &&
        {
          VoiceHomePhase.noProfile,
          VoiceHomePhase.permissionRequired,
          VoiceHomePhase.standby,
          VoiceHomePhase.error,
        }.contains(controller.phase);
    // A hidden launcher route must not intercept Back in secondary screens.
    return PopScope<void>(
      canPop: safeToExit,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_opening && !safeToExit) _run(_pause());
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: ColoredBox(
          color: _surface,
          child: VoiceHomeView(
            faceFocusNode: _faceFocus,
            stopFocusNode: _stopFocus,
            phase:
                _loadFailed
                    ? VoiceHomePhase.error
                    : controller?.phase ?? VoiceHomePhase.loading,
            trayVisible: controller?.trayVisible ?? false,
            caption:
                _lockWake?.active == true
                    ? _lockWake?.caption
                    : controller?.caption,
            lockWakeStatus: _lockWake?.status,
            captionsEnabled: _voicePreferences.captions,
            reduceMotion: _voicePreferences.reduceMotion,
            keywordEnabled: _voicePreferences.keywordEnabled,
            keywordName: robotWakePhrase,
            onPrimary:
                (!_opening &&
                        !_askingLockWake &&
                        !_manualStarting &&
                        _ready &&
                        (_lockWake?.active == true
                            ? _lockWake!.canStartManual
                            : controller?.supportsWake == true &&
                                controller?.wakeActive != true &&
                                controller?.cleanupUncertain != true))
                    ? () => _run(_startManual())
                    : null,
            onStop: () => _run(_stopFromControls()),
            onArmLockWake:
                _lockWake == null ||
                        !_voicePreferences.keywordEnabled ||
                        _askingLockWake ||
                        _manualStarting ||
                        _opening ||
                        controller?.wakeActive == true ||
                        _lockWake!.active
                    ? null
                    : () => _run(_armLockWake()),
            onStopLockWake:
                _lockWake == null ? null : () => _run(_lockWake!.stop()),
            microphonePermission: controller?.microphonePermission,
            onStopWake:
                controller?.supportsWake == true ? () => _run(_pause()) : null,
            wakeActive: controller?.wakeActive ?? false,
            wakeError: controller?.wakeError ?? false,
            canInterrupt:
                !_opening &&
                (_lockWake?.active == true
                    ? _lockWake!.canInterrupt
                    : controller?.canInterrupt == true),
            onFaceTap: () {
              if (_opening) return;
              final lock = _lockWake;
              if (lock?.active == true && lock!.canInterrupt) {
                _run(lock.interruptReply());
              } else if (controller?.canInterrupt == true) {
                _run(controller!.interruptReply());
              } else {
                controller?.tapBackground();
              }
            },
            onBackgroundTap: () {
              if (!_opening) controller?.tapBackground();
            },
            onMessages:
                () => _run(
                  _navigate((_) => const HomeScreen(voiceHomeEntry: true)),
                ),
            onSettings: _showSettings,
            onSetup: () => _run(_selectProfile()),
            onManualSetup: () => _showSettings(manual: true),
            onAuthorizeMicrophone: () {
              if (controller == null || _opening || !controller.foreground) {
                return;
              }
              if (controller.microphonePermission?.isPermanentlyDenied ==
                  true) {
                _run(_openMicrophoneSettings());
              } else {
                _run(controller.authorizeMicrophone());
              }
            },
          ),
        ),
      ),
    );
  }
}

class _NativeVoiceHomePort implements HomeVoicePort {
  _NativeVoiceHomePort(XiaozhiConfig profile, {required this.onInterrupted})
    : _engine = XiaozhiService(
        websocketUrl: profile.websocketUrl,
        macAddress: profile.macAddress,
        clientId: profile.clientId,
        token: profile.token,
        requestMicInAudio: false,
        voiceDiagnosticsEnabled: false,
        retryDelays: const [],
      );

  final VoidCallback onInterrupted;
  final XiaozhiService _engine;
  StreamSubscription<AudioInterruptionEvent>? _interruptions;
  StreamSubscription<void>? _noisy;
  bool _closed = false;

  @override
  void addListener(XiaozhiServiceListener listener) =>
      _engine.addListener(listener);
  @override
  void removeListener(XiaozhiServiceListener listener) =>
      _engine.removeListener(listener);
  @override
  Future<void> connect() => _engine.connect();

  @override
  Future<void> start() async {
    if (_closed) return;
    final session = await AudioSession.instance;
    if (_closed) return;
    _interruptions = session.interruptionEventStream.listen((event) {
      if (!_closed && event.begin) onInterrupted();
    });
    _noisy = session.becomingNoisyEventStream.listen((_) {
      if (!_closed) onInterrupted();
    });
    if (!_closed) await _engine.startListeningCall();
  }

  @override
  Future<void> stop() async {
    _closed = true;
    final closing = _engine.closeHomeVoice();
    try {
      await closing;
    } finally {
      await _interruptions?.cancel();
      await _noisy?.cancel();
      _interruptions = null;
      _noisy = null;
    }
  }
}
