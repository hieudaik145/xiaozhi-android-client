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
import 'xiaozhi_ota_screen.dart';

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
  VoiceHomeController? _controller;
  AndroidLockWakeController? _lockWake;
  bool _askingLockWake = false;
  final _lockEntryDiag = VoiceWakeDiagnostics(VoiceWakeDiagScope.lockEntry);
  SharedPreferences? _prefs;
  ConfigProvider? _profiles;
  VoiceHomeHistory? _history;
  String? _chosenId;
  bool _opening = false;
  bool _ready = false;
  bool _loadFailed = false;
  bool _changedWhileOpening = false;
  XiaozhiConfig? _pendingOptIn;
  bool _writingVoicePreference = false;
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
                  ? AndroidVoiceWakePort.new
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
      autoListen:
          (lockWake?.active != true) &&
          preferences.get(VoiceHomeScreen.autoListenKey) == true,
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
    _history?.resetSession();
    await Future.wait<void>([
      if (_controller != null) _controller!.pauseAndHide(reason: reason),
      if (_lockWake != null) _lockWake!.stop(reason: reason),
    ]);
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
    WidgetsBinding.instance.removeObserver(this);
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

  Future<void> _armLockWake() async {
    final lockWake = _lockWake;
    final controller = _controller;
    final profile = controller?.profile;
    if (_askingLockWake ||
        _opening ||
        lockWake == null ||
        lockWake.active ||
        controller == null ||
        profile == null ||
        ModalRoute.isCurrentOf(context) != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _askingLockWake = true;
    _lockEntryDiag.begin();
    _lockEntryDiag.mark(VoiceWakeDiagEvent.armRequested);
    var outcome = VoiceWakeDiagReason.startFailed;
    bool visible() =>
        mounted &&
        !_opening &&
        controller.foreground &&
        identical(controller.profile, profile) &&
        ModalRoute.isCurrentOf(context) == true &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    try {
      if (Uri.tryParse(profile.websocketUrl)?.scheme != 'wss') {
        outcome = VoiceWakeDiagReason.invalidProfile;
        _lockWakeNotice(
          'Hey Robot khi khóa màn cần hồ sơ WebSocket bảo mật (WSS).',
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
        _lockWakeNotice('Cấp quyền mic trước khi bật Hey Robot.');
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
          _lockWakeNotice('Quay lại màn robot rồi bật Hey Robot.');
        }
        return;
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      await lockWake.start(profile);
      outcome = VoiceWakeDiagReason.completed;
    } catch (_) {
      if (mounted) {
        _lockWakeNotice(
          'Chưa bật được Hey Robot. Kiểm tra quyền mic và thông báo.',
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
      _askingLockWake = false;
    }
  }

  void _lockWakeNotice(String message) {
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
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

  Widget _profileScreen() =>
      _VoiceHomeProfileScreen(selectedId: _chosenId, onSelect: _saveProfile);

  Future<void> _selectProfile() => _navigate((_) => _profileScreen());

  Future<void> _saveProfile(XiaozhiConfig profile) async {
    final prefs = _prefs;
    final profiles = _profiles;
    if (prefs == null ||
        profiles == null ||
        !identical(
          profiles.xiaozhiConfigs.where((p) => p.id == profile.id).firstOrNull,
          profile,
        )) {
      throw StateError('Hồ sơ đã thay đổi.');
    }
    // Opt-in is reset when switching profiles. An unrelated profile is never
    // eligible for automatic capture before a fresh explicit decision.
    if (profile.id != _chosenId) {
      await _controller?.setAutoListen(false);
      if (!await prefs.setString(VoiceHomeScreen.profileKey, profile.id)) {
        throw StateError('Không lưu được hồ sơ.');
      }
      _chosenId = profile.id;
    }
    _history?.resetSession();
    final current = _selectedProfile();
    if (!identical(current, profile)) {
      await _controller?.replaceProfile(null);
      throw StateError('Hồ sơ đã thay đổi; hãy chọn lại.');
    }
    await _controller?.replaceProfile(profile);
  }

  void _showSettings({bool manual = false}) {
    _run(
      _navigate(
        (_) => SettingsScreen(
          openXiaozhi: manual,
          voiceHomeEntry: true,
          voiceHomeControls: _voiceSettings(),
        ),
      ),
    );
  }

  Widget? _voiceSettings() {
    final controller = _controller;
    if (controller == null) return null;
    return ListenableBuilder(
      listenable: controller,
      builder:
          (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                key: const Key('voice-home-auto-listen'),
                title: const Text('Tự nghe khi mở app'),
                subtitle: Text(
                  controller.profile == null
                      ? 'Chọn hồ sơ cho màn robot trước.'
                      : 'Chỉ khi mở app ở tiền cảnh và đã cấp quyền mic.',
                ),
                value: controller.autoListen && controller.profile != null,
                onChanged:
                    controller.profile == null
                        ? null
                        : (enabled) async {
                          if (_writingVoicePreference) return;
                          _writingVoicePreference = true;
                          _pendingOptIn = enabled ? controller.profile : null;
                          try {
                            await controller.setAutoListen(enabled);
                          } catch (_) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Không lưu được tùy chọn giọng nói.',
                                ),
                              ),
                            );
                          } finally {
                            _pendingOptIn = null;
                            _writingVoicePreference = false;
                          }
                        },
              ),
              ListTile(
                title: const Text('Hồ sơ cho màn robot'),
                subtitle: Text(controller.profile?.name ?? 'Chưa chọn hồ sơ'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  // Settings is already foreground with the Home port closed.
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => _profileScreen()),
                  );
                },
              ),
            ],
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
            onArmLockWake:
                _lockWake == null ? null : () => _run(_armLockWake()),
            onStopLockWake:
                _lockWake == null ? null : () => _run(_lockWake!.stop()),
            microphonePermission: controller?.microphonePermission,
            onArmWake:
                controller?.supportsWake == true
                    ? () {
                      if (!_opening &&
                          _lockWake?.active != true &&
                          ModalRoute.isCurrentOf(context) == true) {
                        _run(controller!.armWake());
                      }
                    }
                    : null,
            onStopWake:
                controller?.supportsWake == true ? () => _run(_pause()) : null,
            wakeActive: controller?.wakeActive ?? false,
            wakeError: controller?.wakeError ?? false,
            onFaceTap: () {
              if (_opening || controller == null) return;
              if (_lockWake?.active == true) {
                controller.tapBackground();
                return;
              }
              if (controller.trayVisible) _history?.resetSession();
              _run(controller.tapFace());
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

class _VoiceHomeProfileScreen extends StatefulWidget {
  const _VoiceHomeProfileScreen({
    required this.selectedId,
    required this.onSelect,
  });

  final String? selectedId;
  final Future<void> Function(XiaozhiConfig) onSelect;

  @override
  State<_VoiceHomeProfileScreen> createState() =>
      _VoiceHomeProfileScreenState();
}

class _VoiceHomeProfileScreenState extends State<_VoiceHomeProfileScreen> {
  bool _selecting = false;
  bool _error = false;

  Future<void> _select(XiaozhiConfig profile) async {
    if (_selecting) return;
    setState(() {
      _selecting = true;
      _error = false;
    });
    try {
      await widget.onSelect(profile);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) setState(() => _selecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ConfigProvider>();
    final profiles = provider.xiaozhiConfigs.where(
      _VoiceHomeScreenState._canUse,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Hồ sơ cho màn robot')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Chọn hồ sơ cho màn robot. App chưa bắt đầu nghe.'),
            if (provider.loadFailed || _error)
              const ListTile(
                title: Text('Không mở hoặc lưu được hồ sơ. Hãy thử lại.'),
              ),
            for (final profile in profiles)
              ListTile(
                title: Text(profile.name),
                leading: Icon(
                  profile.id == widget.selectedId
                      ? Icons.check_circle_outline
                      : Icons.chat_bubble_outline,
                ),
                enabled: !_selecting && !provider.loadFailed,
                onTap: () => _select(profile),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed:
                  _selecting || provider.loadFailed
                      ? null
                      : () {
                        Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => const XiaozhiOtaScreen(),
                          ),
                        );
                      },
              child: const Text('Kích hoạt qua OTA'),
            ),
            TextButton(
              onPressed:
                  _selecting || provider.loadFailed
                      ? null
                      : () {
                        Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder:
                                (_) => const SettingsScreen(
                                  openXiaozhi: true,
                                  voiceHomeEntry: true,
                                ),
                          ),
                        );
                      },
              child: const Text('Cấu hình WebSocket thủ công'),
            ),
          ],
        ),
      ),
    );
  }
}
