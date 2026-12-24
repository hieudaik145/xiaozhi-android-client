import '../models/wake_phrase.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/voice_home_controller.dart';
import '../services/xiaozhi_service.dart';
import '../design/robot_ui.dart';
import '../utils/app_theme.dart';
import 'robotai_boot_view.dart';
import 'signal_face.dart';

/// A pure projection of capture state. Face taps reveal controls, never record.
class VoiceHomeView extends StatelessWidget {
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
    this.onSkills,
    this.onArmWake,
    this.onStopWake,
    this.wakeActive = false,
    this.wakeError = false,
    this.onArmLockWake,
    this.onStopLockWake,
    this.lockWakeStatus,
    this.onPrimary,
    this.keywordEnabled = true,
    this.onStop,
    this.stopFocusNode,
    this.captionsEnabled = true,
    this.reduceMotion = false,
    this.keywordName = robotWakePhrase,
    this.faceFocusNode,
    this.primaryFocusNode,
  });
  final FocusNode? faceFocusNode, primaryFocusNode, stopFocusNode;
  final VoiceHomePhase phase;
  final bool trayVisible;
  final XiaozhiVoiceCaption? caption;
  final VoidCallback onFaceTap,
      onBackgroundTap,
      onMessages,
      onSettings,
      onSetup,
      onManualSetup,
      onAuthorizeMicrophone;
  final PermissionStatus? microphonePermission;
  final VoidCallback? onSkills,
      onArmWake,
      onStopWake,
      onArmLockWake,
      onStopLockWake,
      onPrimary,
      onStop;
  final bool wakeActive,
      wakeError,
      keywordEnabled,
      captionsEnabled,
      reduceMotion;
  final String? lockWakeStatus;
  final String keywordName;
  bool get active =>
      lockWakeStatus != null ||
      wakeActive ||
      {
        VoiceHomePhase.connecting,
        VoiceHomePhase.listening,
        VoiceHomePhase.replying,
        VoiceHomePhase.wakeRecognizing,
        VoiceHomePhase.wakeProcessing,
        VoiceHomePhase.awaitingFollowup,
        VoiceHomePhase.stopping,
      }.contains(phase);
  ({String title, String mic, SignalFaceMood mood}) get appearance {
    final lock = lockWakeStatus;
    if (lock != null) {
      if (lock.startsWith('Chưa') || lock.startsWith('Không'))
        return (
          title: lock,
          mic: 'Chưa xác nhận microphone đã dừng',
          mood: SignalFaceMood.error,
        );
      if (lock.contains('nói tiếp'))
        return (
          title: 'Mời bạn nói tiếp',
          mic: 'Chờ câu tiếp tại máy',
          mood: SignalFaceMood.listening,
        );
      if (lock.contains('trả lời'))
        return (
          title: 'Đang trả lời',
          mic: 'Mic tạm ngừng',
          mood: SignalFaceMood.speaking,
        );
      if (lock.contains('nhận diện'))
        return (
          title: 'Đang nhận diện',
          mic: 'Chờ chuyển giọng nói thành chữ',
          mood: SignalFaceMood.connecting,
        );
      if (lock.contains('kết nối'))
        return (
          title: 'Đang kết nối',
          mic: 'Chuẩn bị gửi câu hỏi',
          mood: SignalFaceMood.connecting,
        );
      if (lock.contains('gửi'))
        return (
          title: 'Mình đang nghe',
          mic: 'Đang gửi giọng nói',
          mood: SignalFaceMood.listening,
        );
      if (lock.contains('phản hồi'))
        return (
          title: 'Đang nghĩ',
          mic: 'Đã nhận diện câu hỏi',
          mood: SignalFaceMood.connecting,
        );
      if (lock.contains('câu hỏi'))
        return (
          title: 'Mời bạn nói',
          mic: 'Chờ câu hỏi tại máy',
          mood: SignalFaceMood.listening,
        );
      if (lock.contains('Đang chờ'))
        return (
          title: 'Chờ “$keywordName”',
          mic: 'Nghe từ khóa tại máy',
          mood: SignalFaceMood.keyword,
        );
      return (
        title: lock,
        mic: 'Đang chuyển trạng thái mic',
        mood: SignalFaceMood.connecting,
      );
    }
    return switch (phase) {
      VoiceHomePhase.noProfile => (
        title: 'Chọn trợ lý',
        mic: 'Mic đã tắt.',
        mood: SignalFaceMood.resting,
      ),
      VoiceHomePhase.permissionRequired => (
        title: 'Cần quyền microphone',
        mic: 'Mic đã tắt.',
        mood: SignalFaceMood.resting,
      ),
      VoiceHomePhase.standby => (
        title: 'Đang nghỉ',
        mic: 'Mic đã tắt.',
        mood: SignalFaceMood.resting,
      ),
      VoiceHomePhase.wakeStandby => (
        title: 'Mời bạn nói',
        mic: 'Chờ câu hỏi tại máy',
        mood: SignalFaceMood.listening,
      ),
      VoiceHomePhase.awaitingFollowup => (
        title: 'Mời bạn nói tiếp',
        mic: 'Chờ câu tiếp tại máy',
        mood: SignalFaceMood.listening,
      ),
      VoiceHomePhase.listening => (
        title: 'Mời bạn nói',
        mic: 'Đang gửi giọng nói',
        mood: SignalFaceMood.listening,
      ),
      VoiceHomePhase.replying => (
        title: 'Đang trả lời',
        mic: 'Mic tạm ngừng',
        mood: SignalFaceMood.speaking,
      ),
      VoiceHomePhase.wakeRecognizing => (
        title: 'Đang nhận diện',
        mic: 'Chờ chuyển giọng nói thành chữ',
        mood: SignalFaceMood.connecting,
      ),
      VoiceHomePhase.connecting => (
        title: 'Đang kết nối',
        mic: 'Chuẩn bị gửi câu hỏi',
        mood: SignalFaceMood.connecting,
      ),
      VoiceHomePhase.wakeProcessing => (
        title: 'Đang nghĩ',
        mic: 'Đã nhận diện câu hỏi',
        mood: SignalFaceMood.connecting,
      ),
      VoiceHomePhase.error => (
        title: 'Chưa thể tiếp tục',
        mic: 'Phiên nghe cần được dừng hoặc thử lại',
        mood: SignalFaceMood.error,
      ),
      VoiceHomePhase.wakeStarting => (
        title: 'Đang mở microphone…',
        mic: 'Đang mở mic',
        mood: SignalFaceMood.connecting,
      ),
      VoiceHomePhase.stopping || VoiceHomePhase.wakeReturning => (
        title: 'Đang dừng…',
        mic: 'Đang đóng phiên nghe',
        mood: SignalFaceMood.resting,
      ),
      VoiceHomePhase.interrupted => (
        title: 'Đã tắt mic',
        mic: 'Không gửi giọng nói',
        mood: SignalFaceMood.resting,
      ),
      VoiceHomePhase.loading => (
        title: 'Đang mở RobotAI',
        mic: 'Mic đã tắt.',
        mood: SignalFaceMood.resting,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (phase == VoiceHomePhase.loading) return const RobotAiBootView();
    final a = appearance;
    const c = RobotColors(true);
    final speaking = a.mood == SignalFaceMood.speaking;
    final visibleCaption = captionsEnabled ? caption : null;
    final primary = onPrimary ?? (!active ? onArmWake : null);
    final stop = onStop ?? onStopLockWake ?? onStopWake;
    return Theme(
      data: AppTheme.darkTheme.copyWith(
        textTheme: AppTheme.darkTheme.textTheme.apply(
          fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
        ),
      ),
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations:
              MediaQuery.disableAnimationsOf(context) || reduceMotion,
        ),
        child: Scaffold(
          backgroundColor: c.background,
          body: GestureDetector(
            key: const Key('voice-home-background'),
            behavior: HitTestBehavior.opaque,
            onTap: onBackgroundTap,
            excludeFromSemantics: true,
            child: SafeArea(
              child: LayoutBuilder(
                builder:
                    (context, bounds) => SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: bounds.maxHeight,
                        ),
                        child: IntrinsicHeight(
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(0, -.15),
                                radius: .9,
                                colors: [
                                  speaking
                                      ? const Color(0xff201b39)
                                      : const Color(0xff152337),
                                  c.background,
                                ],
                              ),
                            ),
                            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                            child: Column(
                              children: [
                                const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    RobotMark(size: 28),
                                    SizedBox(width: 8),
                                    Text(
                                      'RobotAI',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Semantics(
                                  key: const Key('voice-home-mic-state'),
                                  liveRegion: true,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        active
                                            ? Icons.mic_none
                                            : Icons.mic_off_outlined,
                                        size: 16,
                                        color: c.accent,
                                      ),
                                      const SizedBox(width: 7),
                                      Flexible(
                                        child: Text(
                                          a.mic,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: c.muted,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      minHeight: 220,
                                      maxHeight: math.max(
                                        220,
                                        bounds.maxHeight - 265,
                                      ),
                                    ),
                                    child: Semantics(
                                      button: true,
                                      label:
                                          trayVisible
                                              ? 'Ẩn điều khiển'
                                              : 'Hiện Tin nhắn và Cài đặt',
                                      child: InkWell(
                                        key: const Key('voice-home-face'),
                                        focusNode: faceFocusNode,
                                        onTap: onBackgroundTap,
                                        borderRadius: BorderRadius.circular(24),
                                        child: Center(
                                          child: SizedBox(
                                            width: 320,
                                            child: SignalFace(mood: a.mood),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 118,
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.start,
                                    children: [
                                      if (visibleCaption != null)
                                        Container(
                                          key: const Key('voice-home-caption'),
                                          width: double.infinity,
                                          padding: const EdgeInsets.all(12),
                                          decoration: BoxDecoration(
                                            color: c.surface,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            border: Border.all(color: c.line),
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                visibleCaption.speaker ==
                                                        XiaozhiCaptionSpeaker
                                                            .user
                                                    ? 'BẠN'
                                                    : 'ROBOTAI',
                                                style: TextStyle(
                                                  color: c.violet,
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                visibleCaption.text,
                                                style: const TextStyle(
                                                  fontSize: 16,
                                                  height: 1.45,
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      else
                                        Semantics(
                                          liveRegion: true,
                                          child: Text(
                                            a.title,
                                            key: const Key('voice-home-status'),
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.w700,
                                              color:
                                                  a.mood ==
                                                          SignalFaceMood
                                                              .listening
                                                      ? c.accent
                                                      : c.ink,
                                            ),
                                          ),
                                        ),
                                      if (phase == VoiceHomePhase.noProfile)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 12,
                                          ),
                                          child: FilledButton(
                                            key: const Key('voice-home-setup'),
                                            onPressed: onSetup,
                                            child: const Text(
                                              'Chọn hồ sơ Xiaozhi',
                                            ),
                                          ),
                                        ),
                                      if (phase ==
                                          VoiceHomePhase.permissionRequired)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 12,
                                          ),
                                          child: FilledButton(
                                            key: const Key(
                                              'voice-home-mic-permission',
                                            ),
                                            onPressed: onAuthorizeMicrophone,
                                            child: Text(
                                              microphonePermission
                                                          ?.isPermanentlyDenied ==
                                                      true
                                                  ? 'Mở Cài đặt Android'
                                                  : 'Cấp quyền mic',
                                            ),
                                          ),
                                        ),
                                      if (phase == VoiceHomePhase.standby &&
                                          lockWakeStatus == null)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 8,
                                          ),
                                          child: Text(
                                            'Chạm vào robot để mở điều khiển.',
                                            style: TextStyle(
                                              fontSize: 14,
                                              color: c.muted,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 88,
                                  ),
                                  child:
                                      trayVisible
                                          ? Column(
                                            key: const Key('voice-home-tray'),
                                            children: [
                                              Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  _action(
                                                    'Tin nhắn',
                                                    Icons.chat_bubble_outline,
                                                    onMessages,
                                                    const Key(
                                                      'voice-home-messages',
                                                    ),
                                                  ),
                                                  _action(
                                                    'Cài đặt',
                                                    Icons.settings_outlined,
                                                    onSettings,
                                                    const Key(
                                                      'voice-home-settings',
                                                    ),
                                                  ),
                                                  _action(
                                                    'Chạm để nói',
                                                    Icons.touch_app_outlined,
                                                    primary,
                                                    const Key(
                                                      'voice-home-primary',
                                                    ),
                                                    accent: true,
                                                    focusNode: primaryFocusNode,
                                                  ),
                                                ],
                                              ),
                                              if (onSkills != null)
                                                SizedBox(
                                                  width: double.infinity,
                                                  child: OutlinedButton.icon(
                                                    key: const Key(
                                                      "voice-home-skills",
                                                    ),
                                                    onPressed: onSkills,
                                                    icon: const Icon(
                                                      Icons
                                                          .auto_awesome_outlined,
                                                    ),
                                                    label: const Text(
                                                      "Kỹ năng Robot",
                                                    ),
                                                  ),
                                                ),
                                              if (active)
                                                SizedBox(
                                                  width: double.infinity,
                                                  child: OutlinedButton.icon(
                                                    key: const Key(
                                                      'voice-home-stop',
                                                    ),
                                                    focusNode: stopFocusNode,
                                                    onPressed: stop,
                                                    icon: const Icon(
                                                      Icons.mic_off_outlined,
                                                    ),
                                                    label: const Text(
                                                      'Dừng mic',
                                                    ),
                                                  ),
                                                )
                                              else if (keywordEnabled)
                                                SizedBox(
                                                  width: double.infinity,
                                                  child: OutlinedButton.icon(
                                                    key: const Key(
                                                      'voice-home-keyword',
                                                    ),
                                                    onPressed: onArmLockWake,
                                                    icon: const Icon(
                                                      Icons.hearing_outlined,
                                                    ),
                                                    label: const Text(
                                                      'Bật chờ gọi',
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          )
                                          : Align(
                                            alignment: Alignment.bottomCenter,
                                            child: Container(
                                              width: 28,
                                              height: 3,
                                              margin: const EdgeInsets.only(
                                                bottom: 5,
                                              ),
                                              decoration: BoxDecoration(
                                                color: c.line,
                                                borderRadius:
                                                    BorderRadius.circular(4),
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
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _action(
    String label,
    IconData icon,
    VoidCallback? action,
    Key key, {
    bool accent = false,
    FocusNode? focusNode,
  }) => Expanded(
    child: TextButton(
      key: key,
      focusNode: focusNode,
      onPressed: action,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      ),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: const Color(0xff121a2a),
              border: Border.all(
                color:
                    accent ? const Color(0xff487b79) : const Color(0xff334259),
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              icon,
              color: accent ? const Color(0xff90f6e7) : const Color(0xfff5f7ff),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Color(0xfff5f7ff)),
          ),
        ],
      ),
    ),
  );
}
