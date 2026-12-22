import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/voice_home_controller.dart';
import '../services/xiaozhi_service.dart';
import 'robot_companion_face.dart';
import 'robotai_boot_view.dart';
import 'signal_face.dart';

/// The immersive Home surface. Transport, permission and navigation state
/// remain outside this widget; a pointer event does not directly touch audio.
class VoiceHomeView extends StatefulWidget {
  const VoiceHomeView({
    super.key,
    required this.phase,
    required this.trayVisible,
    required this.caption,
    required this.onFaceTap,
    required this.onBackgroundTap,
    required this.onMessages,
    required this.onSettings,
    required this.onSetup,
    required this.onManualSetup,
    required this.onAuthorizeMicrophone,
    this.microphonePermission,
    this.onArmWake,
    this.onStopWake,
    this.wakeActive = false,
    this.wakeError = false,
    this.onArmLockWake,
    this.onStopLockWake,
    this.lockWakeStatus,
  });

  final VoiceHomePhase phase;
  final bool trayVisible;
  final XiaozhiVoiceCaption? caption;
  final VoidCallback onFaceTap;
  final VoidCallback onBackgroundTap;
  final VoidCallback onMessages;
  final VoidCallback onSettings;
  final VoidCallback onSetup;
  final VoidCallback onManualSetup;
  final VoidCallback onAuthorizeMicrophone;
  final PermissionStatus? microphonePermission;
  final VoidCallback? onArmWake;
  final VoidCallback? onStopWake;
  final bool wakeActive;
  final bool wakeError;
  final VoidCallback? onArmLockWake;
  final VoidCallback? onStopLockWake;

  /// Localized status from the host. Null means lock-screen wake is off.
  final String? lockWakeStatus;

  @override
  State<VoiceHomeView> createState() => _VoiceHomeViewState();
}

class _VoiceHomeViewState extends State<VoiceHomeView> {
  static const _navy = Color(0xff0a0e1a);
  static const _ink = Color(0xfff4f7ff);
  static const _secondary = Color(0xffaebedb);
  static const _accent = Color(0xffa2e9ff);
  static const _violet = Color(0xffd9c6ff);
  static const _amber = Color(0xffffd89e);
  static const _red = Color(0xffffb0a1);

  bool _showWakeConsent = false;
  final _wakeConsentPanel = GlobalKey();
  bool _showLockWakeConsent = false;
  final _lockConsentPanel = GlobalKey();
  final _lockOfferFocus = FocusNode(debugLabel: 'RobotAI lock wake offer');
  final _lockConfirmFocus = FocusNode(debugLabel: 'RobotAI lock wake consent');
  final _lockStopFocus = FocusNode(debugLabel: 'RobotAI lock wake stop');

  final _faceFocus = FocusNode(debugLabel: 'RobotAI face');
  final _wakeStopFocus = FocusNode(debugLabel: 'RobotAI stop microphone');
  final _wakeOfferFocus = FocusNode(debugLabel: 'RobotAI offer wake');
  bool _restoreWakeFocus = false;
  final _trayFocus = FocusScopeNode(debugLabel: 'RobotAI shortcuts');

  @override
  void didUpdateWidget(VoiceHomeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_canOfferLockWake) _showLockWakeConsent = false;
    if (oldWidget.lockWakeStatus != null &&
        widget.lockWakeStatus == null &&
        _lockStopFocus.hasFocus) {
      _restoreLockOfferFocus();
    }
    if (_wakeStopFocus.hasFocus &&
        (!widget.wakeActive || widget.phase == VoiceHomePhase.stopping)) {
      _restoreWakeFocus = true;
    }
    if (_restoreWakeFocus && !widget.wakeActive && _canOfferWake) {
      _restoreWakeFocus = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _canOfferWake &&
            ModalRoute.isCurrentOf(context) == true) {
          _wakeOfferFocus.requestFocus();
        }
      });
    }
    if (widget.wakeActive ||
        (widget.phase != VoiceHomePhase.standby && !widget.wakeError) ||
        widget.onArmWake == null) {
      _showWakeConsent = false;
    }
    if (oldWidget.trayVisible && !widget.trayVisible && _trayFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.trayVisible || !_faceFocus.canRequestFocus) {
          return;
        }
        if (ModalRoute.isCurrentOf(context) == true) _faceFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _faceFocus.dispose();
    _wakeStopFocus.dispose();
    _wakeOfferFocus.dispose();
    _lockOfferFocus.dispose();
    _lockConfirmFocus.dispose();
    _lockStopFocus.dispose();
    _trayFocus.dispose();
    super.dispose();
  }

  String? get _faceAction {
    if (!widget.trayVisible) return 'Hiện Tin nhắn và Cài đặt';
    if (widget.lockWakeStatus != null) return null;
    return switch (widget.phase) {
      VoiceHomePhase.wakeStarting => 'Hủy mở mic',
      VoiceHomePhase.wakeStandby ||
      VoiceHomePhase.wakeProcessing ||
      VoiceHomePhase.wakeReturning => 'Tắt mic',
      VoiceHomePhase.listening => 'Tạm dừng nghe',
      VoiceHomePhase.replying =>
        'Ngắt phản hồi và đưa trợ lý về trạng thái nghỉ',
      VoiceHomePhase.interrupted => 'Dừng phiên giọng nói',
      VoiceHomePhase.connecting => 'Hủy kết nối',
      VoiceHomePhase.standby || VoiceHomePhase.error => 'Bắt đầu nghe',
      VoiceHomePhase.loading ||
      VoiceHomePhase.noProfile ||
      VoiceHomePhase.permissionRequired ||
      VoiceHomePhase.stopping => null,
    };
  }

  ({SignalFaceMood mood, String mic, String title, String? hint, Color color})
  get _appearance => switch (widget.phase) {
    VoiceHomePhase.loading => (
      mood: SignalFaceMood.connecting,
      mic: 'Chưa thu âm',
      title: 'Đang mở RobotAI…',
      hint: null,
      color: _secondary,
    ),
    VoiceHomePhase.noProfile => (
      mood: SignalFaceMood.listening,
      mic: 'Không thu âm',
      title: 'Chào bạn!',
      hint: 'Thêm hồ sơ Xiaozhi để bắt đầu.',
      color: _accent,
    ),
    VoiceHomePhase.permissionRequired => (
      mood: SignalFaceMood.resting,
      mic: 'Không thu âm',
      title: 'Chưa có quyền mic.',
      hint: switch (widget.microphonePermission) {
        PermissionStatus.permanentlyDenied =>
          'Bật mic trong cài đặt ứng dụng hoặc dùng Tin nhắn.',
        PermissionStatus.restricted =>
          'Thiết bị giới hạn quyền mic. Bạn vẫn có thể dùng Tin nhắn.',
        _ => 'Bạn vẫn có thể dùng Tin nhắn.',
      },
      color: _amber,
    ),
    VoiceHomePhase.standby => (
      mood: SignalFaceMood.resting,
      mic: 'Không thu âm',
      title: 'Mình đang nghỉ.',
      hint: 'Chạm robot để nói tiếp.',
      color: _amber,
    ),
    VoiceHomePhase.wakeStarting => (
      mood: SignalFaceMood.connecting,
      mic: 'Đang mở mic',
      title: 'Đang bật chờ nghe…',
      hint: null,
      color: _secondary,
    ),
    VoiceHomePhase.wakeStandby => (
      mood: SignalFaceMood.resting,
      mic: 'Mic bật • Chưa kết nối',
      title: 'Mình đang chờ nghe.',
      hint: 'Nói thẳng câu hỏi, không cần gọi tên.',
      color: _accent,
    ),
    VoiceHomePhase.wakeProcessing => (
      mood: SignalFaceMood.connecting,
      mic: 'Không gửi tiếng',
      title: 'Đang đợi phản hồi…',
      hint: null,
      color: _secondary,
    ),
    VoiceHomePhase.wakeReturning => (
      mood: SignalFaceMood.resting,
      mic: 'Mic bật • Đang kết thúc phiên',
      title: 'Đang trở về chờ nghe…',
      hint: null,
      color: _secondary,
    ),
    VoiceHomePhase.connecting => (
      mood: SignalFaceMood.connecting,
      mic:
          widget.wakeActive
              ? 'Mic bật • Đang kết nối'
              : 'Đang mở phiên giọng nói',
      title: 'Đang kết nối…',
      hint: 'Chạm robot để hủy.',
      color: _secondary,
    ),
    VoiceHomePhase.listening => (
      mood: SignalFaceMood.listening,
      mic: 'Đang thu âm',
      title: 'Mình đang nghe.',
      hint: 'Cứ nói tự nhiên. Chạm robot để nghỉ.',
      color: _accent,
    ),
    VoiceHomePhase.replying => (
      mood: SignalFaceMood.speaking,
      mic: 'Không gửi tiếng',
      title: 'Mình đang trả lời.',
      hint: 'Chạm robot để ngắt và nghỉ.',
      color: _violet,
    ),
    VoiceHomePhase.interrupted => (
      mood: SignalFaceMood.resting,
      mic: 'Không gửi tiếng',
      title: 'Mình đang tạm ngừng.',
      hint: 'Chạm robot để kết thúc lượt này.',
      color: _amber,
    ),
    VoiceHomePhase.stopping => (
      mood: SignalFaceMood.resting,
      mic: 'Đang dừng thu âm',
      title: 'Mình đang tạm nghỉ…',
      hint: null,
      color: _amber,
    ),
    VoiceHomePhase.error => (
      mood: SignalFaceMood.error,
      mic: 'Có lỗi trong phiên giọng nói',
      title: 'Chưa thể tiếp tục.',
      hint:
          widget.wakeError
              ? 'Không thể hoàn tất lượt. Hãy bật lại Chờ nghe và nói lại.'
              : 'Chạm robot để thử lại.',
      color: _red,
    ),
  };

  bool get _canOfferWake =>
      widget.onArmWake != null &&
      widget.lockWakeStatus == null &&
      !_showLockWakeConsent &&
      !widget.wakeActive &&
      (widget.phase == VoiceHomePhase.standby ||
          (widget.phase == VoiceHomePhase.error && widget.wakeError));

  bool get _canOfferLockWake =>
      widget.onArmLockWake != null &&
      widget.lockWakeStatus == null &&
      !widget.wakeActive &&
      (widget.phase == VoiceHomePhase.standby ||
          (widget.phase == VoiceHomePhase.error && widget.wakeError));

  @override
  Widget build(BuildContext context) {
    if (widget.phase == VoiceHomePhase.loading) {
      return const RobotAiBootView();
    }
    final lockStatus = widget.lockWakeStatus;
    final appearance =
        lockStatus == null
            ? _appearance
            : (
              mood: SignalFaceMood.resting,
              mic: 'Hey Robot · Thử nghiệm',
              title: lockStatus,
              hint: 'Có thể dừng ở đây hoặc từ thông báo Android.',
              color: _accent,
            );
    final allowCaption =
        lockStatus == null &&
        (widget.phase == VoiceHomePhase.listening ||
            widget.phase == VoiceHomePhase.wakeProcessing ||
            widget.phase == VoiceHomePhase.replying);
    final caption = allowCaption ? widget.caption : null;
    final hasSetup =
        widget.phase == VoiceHomePhase.noProfile ||
        widget.phase == VoiceHomePhase.permissionRequired;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: _navy,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: _navy,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: widget.onBackgroundTap,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -.16),
                radius: .75,
                stops: const [0, .57, 1],
                colors: switch (appearance.mood) {
                  SignalFaceMood.speaking => const [
                    Color(0xff2b2352),
                    Color(0xff171730),
                    _navy,
                  ],
                  SignalFaceMood.resting => const [
                    Color(0xff172037),
                    Color(0xff0e1527),
                    _navy,
                  ],
                  _ => const [Color(0xff1a2b49), Color(0xff10192e), _navy],
                },
              ),
            ),
            child: SafeArea(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 17, 22, 9),
                        child: Row(
                          children: [
                            const ExcludeSemantics(child: _BrandWave()),
                            const SizedBox(width: 8),
                            const Flexible(
                              fit: FlexFit.tight,
                              child: Text(
                                'RobotAI',
                                style: TextStyle(
                                  color: _ink,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -.55,
                                ),
                              ),
                            ),
                            if (lockStatus != null)
                              Flexible(
                                child: TextButton(
                                  key: const ValueKey(
                                    'voice-home-lock-wake-stop',
                                  ),
                                  focusNode: _lockStopFocus,
                                  onPressed: widget.onStopLockWake,
                                  style: _wakeButtonStyle(_amber),
                                  child: const Text(
                                    'Tắt Hey Robot',
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              )
                            else if (widget.wakeActive &&
                                widget.onStopWake != null)
                              TextButton(
                                key: const ValueKey('voice-home-wake-stop'),
                                focusNode: _wakeStopFocus,
                                onPressed:
                                    widget.phase == VoiceHomePhase.stopping
                                        ? null
                                        : widget.onStopWake,
                                style: _wakeButtonStyle(_amber),
                                child: const Text('Tắt mic'),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            // Leave the same gesture clearance with the tray
                            // open or closed: revealing it does not jump the face.
                            final minHeight = math.max(
                              0.0,
                              constraints.maxHeight - 90,
                            );
                            return SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(17, 0, 17, 90),
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: minHeight,
                                ),
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 400,
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        _face(appearance.mood),
                                        _stateText(
                                          mic: appearance.mic,
                                          title: appearance.title,
                                          hint: appearance.hint,
                                          color: appearance.color,
                                          showHint:
                                              widget.trayVisible ||
                                              lockStatus != null ||
                                              hasSetup ||
                                              widget.phase ==
                                                  VoiceHomePhase.wakeStandby ||
                                              widget.wakeError,
                                        ),
                                        if (caption != null &&
                                            caption.text.trim().isNotEmpty)
                                          _caption(caption),
                                        if (hasSetup && lockStatus == null)
                                          _setupActions(),
                                        if (_canOfferWake) _wakeOptIn(),
                                        if (_canOfferLockWake &&
                                            !_showWakeConsent)
                                          _lockWakeOptIn(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  if (widget.trayVisible)
                    Positioned(
                      left: 15,
                      right: 15,
                      bottom: 11,
                      child: Center(
                        child: FocusScope(
                          node: _trayFocus,
                          child: _VoiceHomeTray(
                            onMessages: widget.onMessages,
                            onSettings: widget.onSettings,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  ButtonStyle _wakeButtonStyle(Color color) => TextButton.styleFrom(
    foregroundColor: color,
    minimumSize: const Size(48, 48),
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
  );

  Widget _wakeOptIn() {
    if (!_showWakeConsent) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: OutlinedButton(
          key: const ValueKey('voice-home-wake-offer'),
          focusNode: _wakeOfferFocus,
          onPressed: () {
            setState(() => _showWakeConsent = true);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final panel = _wakeConsentPanel.currentContext;
              if (mounted && _showWakeConsent && panel != null) {
                Scrollable.ensureVisible(panel);
              }
            });
          },
          style: _wakeButtonStyle(_accent),
          child: const Text('Chờ nghe'),
        ),
      );
    }
    return Container(
      key: _wakeConsentPanel,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xff141d31),
        border: Border.all(color: const Color(0xff465778)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: const Text(
              'Mic chỉ chờ khi màn robot đang mở. Lúc chờ, âm thanh được xử lý trên máy và chưa gửi lên máy chủ. Khi phát hiện tiếng nói, câu vừa nghe có thể được gửi đi, kể cả tiếng TV hoặc người bên cạnh.',
              style: TextStyle(color: _ink, height: 1.4),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              FilledButton(
                key: const ValueKey('voice-home-wake-confirm'),
                onPressed: () {
                  setState(() => _showWakeConsent = false);
                  widget.onArmWake?.call();
                },
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  backgroundColor: _accent,
                  foregroundColor: _navy,
                ),
                child: const Text('Bật chờ nghe'),
              ),
              TextButton(
                key: const ValueKey('voice-home-wake-cancel'),
                onPressed: () => setState(() => _showWakeConsent = false),
                style: _wakeButtonStyle(_secondary),
                child: const Text('Không bật'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _restoreLockOfferFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _canOfferLockWake &&
          !_showWakeConsent &&
          !_showLockWakeConsent &&
          ModalRoute.isCurrentOf(context) == true) {
        _lockOfferFocus.requestFocus();
      }
    });
  }

  Widget _lockWakeOptIn() {
    if (!_showLockWakeConsent) {
      return TextButton(
        key: const ValueKey('voice-home-lock-wake-offer'),
        focusNode: _lockOfferFocus,
        onPressed: () {
          final fromFocusedOffer = _lockOfferFocus.hasFocus;
          setState(() => _showLockWakeConsent = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final panel = _lockConsentPanel.currentContext;
            if (mounted && _showLockWakeConsent && panel != null) {
              Scrollable.ensureVisible(panel, alignment: 1);
              if (fromFocusedOffer) _lockConfirmFocus.requestFocus();
            }
          });
        },
        style: _wakeButtonStyle(_accent),
        child: const Text(
          'Hey Robot khi khóa màn',
          textAlign: TextAlign.center,
        ),
      );
    }
    return Container(
      key: _lockConsentPanel,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xff141d31),
        border: Border.all(color: const Color(0xff465778)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: const Text(
              'Thử nghiệm Android: mic vẫn hoạt động khi khóa màn. Android '
              'cần quyền thông báo để luôn hiện nút Dừng, tối đa 10 phút mỗi lần bật. Nói “Hey Robot”, chờ tiếng bíp rồi '
              'mới nói yêu cầu. App chỉ nhận diện câu gọi trên máy. Chỉ âm '
              'thanh của yêu cầu sau tiếng bíp mới có thể được gửi tới máy chủ. '
              'TV hoặc người khác nói câu gọi cũng có thể kích hoạt. Tính '
              'năng tắt nếu bạn đóng hẳn app hoặc Android dừng dịch vụ; không tự bật lại.',
              style: TextStyle(color: _ink, height: 1.4),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              FilledButton(
                key: const ValueKey('voice-home-lock-wake-confirm'),
                focusNode: _lockConfirmFocus,
                onPressed: () {
                  setState(() => _showLockWakeConsent = false);
                  widget.onArmLockWake?.call();
                },
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  backgroundColor: _accent,
                  foregroundColor: _navy,
                ),
                child: const Text('Bật Hey Robot'),
              ),
              TextButton(
                key: const ValueKey('voice-home-lock-wake-cancel'),
                onPressed: () {
                  setState(() => _showLockWakeConsent = false);
                  _restoreLockOfferFocus();
                },
                style: _wakeButtonStyle(_secondary),
                child: const Text('Không bật'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _face(SignalFaceMood mood) {
    final action = _faceAction;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(32),
    );
    return Semantics(
      key: const ValueKey('voice-home-face'),
      button: action != null,
      label: action,
      excludeSemantics: true,
      onTap: action == null ? null : widget.onFaceTap,
      child: Material(
        color: Colors.transparent,
        shape: shape,
        child: InkWell(
          focusNode: _faceFocus,
          customBorder: shape,
          onTap: action == null ? null : widget.onFaceTap,
          focusColor: const Color(0x2597e9ff),
          hoverColor: const Color(0x0d97e9ff),
          highlightColor: const Color(0x1297e9ff),
          splashColor: const Color(0x1797e9ff),
          child: RobotCompanionFace(mood: mood),
        ),
      ),
    );
  }

  Widget _stateText({
    required String mic,
    required String title,
    required String? hint,
    required Color color,
    required bool showHint,
  }) {
    return Column(
      children: [
        Semantics(
          key: const ValueKey('voice-home-state'),
          liveRegion: true,
          label: '$mic. $title',
          excludeSemantics: true,
          child: Column(
            children: [
              Text(
                mic.toUpperCase(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.45,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _ink,
                  fontSize: 28,
                  height: 1.16,
                  letterSpacing: -1.55,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Visibility(
              visible: showHint,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: Text(
                hint,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _secondary,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _caption(XiaozhiVoiceCaption caption) {
    final fromUser = caption.speaker == XiaozhiCaptionSpeaker.user;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 310),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
      margin: const EdgeInsets.only(top: 14),
      decoration: BoxDecoration(
        color: const Color(0xff141d31),
        border: Border.all(color: const Color(0xff465778)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            fromUser ? 'Bạn' : 'Xiaozhi',
            style: TextStyle(
              color: fromUser ? _accent : _violet,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            caption.text,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _ink, fontSize: 14, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _setupActions() {
    final needsProfile = widget.phase == VoiceHomePhase.noProfile;
    final micRestricted = widget.microphonePermission?.isRestricted ?? false;
    final micBlocked =
        widget.microphonePermission?.isPermanentlyDenied ?? false;
    return Container(
      margin: const EdgeInsets.only(top: 13),
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 300),
      child: Column(
        children: [
          if (needsProfile || !micRestricted)
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey('voice-home-primary-setup'),
                style: FilledButton.styleFrom(
                  backgroundColor: _accent,
                  foregroundColor: const Color(0xff101f31),
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(
                    vertical: 9,
                    horizontal: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                onPressed:
                    needsProfile
                        ? widget.onSetup
                        : widget.onAuthorizeMicrophone,
                child: Text(
                  needsProfile
                      ? 'Thiết lập Xiaozhi'
                      : micBlocked
                      ? 'Mở cài đặt ứng dụng'
                      : 'Cấp quyền mic',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          if (needsProfile)
            TextButton(
              key: const ValueKey('voice-home-manual-setup'),
              onPressed: widget.onManualSetup,
              style: TextButton.styleFrom(
                foregroundColor: _secondary,
                minimumSize: const Size(48, 48),
              ),
              child: const Text(
                'Cấu hình WebSocket thủ công',
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
    );
  }
}

class _BrandWave extends StatelessWidget {
  const _BrandWave();

  @override
  Widget build(BuildContext context) => const SizedBox(
    width: 25,
    height: 24,
    child: CustomPaint(painter: _BrandWavePainter()),
  );
}

class _BrandWavePainter extends CustomPainter {
  const _BrandWavePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final stroke =
        Paint()
          ..color = const Color(0xffa2e9ff)
          ..strokeWidth = 1.55
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
    final signal =
        Path()
          ..moveTo(2, 12)
          ..cubicTo(5.5, 12, 6.5, 6, 10, 6)
          ..cubicTo(13.5, 6, 14.5, 16, 18, 16)
          ..cubicTo(20, 16, 22, 12, 24, 12);
    canvas.drawPath(signal, stroke);
    canvas.drawPath(
      Path()
        ..moveTo(3, 16)
        ..quadraticBezierTo(5.5, 16, 7, 13.5),
      stroke,
    );
  }

  @override
  bool shouldRepaint(_BrandWavePainter oldDelegate) => false;
}

class _VoiceHomeTray extends StatelessWidget {
  const _VoiceHomeTray({required this.onMessages, required this.onSettings});

  final VoidCallback onMessages;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      key: const ValueKey('voice-home-tray'),
      constraints: const BoxConstraints(maxWidth: 286),
      child: Material(
        color: const Color(0xff142339),
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: Color(0xff526b94)),
          borderRadius: BorderRadius.circular(19),
        ),
        elevation: 4,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: _shortcut(
                  key: const ValueKey('voice-home-messages'),
                  icon: Icons.chat_bubble_outline,
                  label: 'Tin nhắn',
                  onPressed: onMessages,
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: _shortcut(
                  key: const ValueKey('voice-home-settings'),
                  icon: Icons.settings_outlined,
                  label: 'Cài đặt',
                  onPressed: onSettings,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _shortcut({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    return TextButton(
      key: key,
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xffc3d4ee),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                height: 1.24,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
