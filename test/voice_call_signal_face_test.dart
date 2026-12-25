import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';

import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/screens/voice_call_screen.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/widgets/signal_face.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _LocalService extends XiaozhiService {
  _LocalService()
    : super(
        websocketUrl: 'wss://synthetic.invalid/',
        macAddress: 'synthetic',
        token: 'fixture',
      );

  final listeners = <XiaozhiServiceListener>{};
  bool muted = false;
  bool failStart = false;
  int starts = 0, stops = 0, interrupts = 0;
  Completer<void>? stopBarrier;
  Completer<void>? interruptBarrier;

  void emit(XiaozhiServiceEventType type, [Object? data]) {
    for (final listener in listeners.toList()) {
      listener(XiaozhiServiceEvent(type, data));
    }
  }

  void phase(XiaozhiAutoVoicePhase phase) =>
      emit(XiaozhiServiceEventType.autoVoicePhase, phase);

  void caption(XiaozhiCaptionSpeaker speaker, String text) => emit(
    XiaozhiServiceEventType.voiceCaption,
    XiaozhiVoiceCaption(speaker, text),
  );

  @override
  bool get isMuted => muted;
  @override
  void toggleMute() => muted = !muted;
  @override
  void addListener(XiaozhiServiceListener listener) => listeners.add(listener);
  @override
  void removeListener(XiaozhiServiceListener listener) =>
      listeners.remove(listener);
  @override
  Future<void> switchToVoiceCallMode() async {}
  @override
  Future<void> startListeningCall() async {
    starts++;
    if (failStart) throw StateError('synthetic');
    phase(XiaozhiAutoVoicePhase.listening);
  }

  @override
  Future<void> switchToChatMode() async {
    stops++;
    await stopBarrier?.future;
    muted = false;
  }

  @override
  Future<void> sendAbortMessage() async {
    interrupts++;
    await interruptBarrier?.future;
    phase(XiaozhiAutoVoicePhase.listening);
  }
}

const _end = Key('voice-call-end');
const _mute = Key('voice-call-mute');
const _action = Key('voice-call-action');
const _cc = Key('voice-call-cc');

Future<void> _open(
  WidgetTester tester,
  _LocalService service, {
  bool reduced = true,
  bool narrow = false,
}) async {
  tester.view.physicalSize =
      narrow ? const Size(320, 430) : const Size(390, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder:
          (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduced,
              textScaler: TextScaler.linear(narrow ? 2 : 1),
            ),
            child: child!,
          ),
      home: Builder(
        builder: (context) {
          return Scaffold(
            body: TextButton(
              onPressed: () {
                Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder:
                        (_) => VoiceCallScreen(
                          conversation: Conversation(
                            id: 'fixture',
                            title: 'Trợ lý Xiaozhi',
                            type: ConversationType.xiaozhi,
                            lastMessageTime: DateTime(2026),
                            lastMessage: '',
                          ),
                          service: service,
                        ),
                  ),
                );
              },
              child: const Text('Mở gọi'),
            ),
          );
        },
      ),
    ),
  );
  await tester.tap(find.text('Mở gọi'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Key key) async {
  final control = find.byKey(key);
  await tester.ensureVisible(control);
  await tester.tap(control);
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'call error closes capture and rejects late caption without auto-retry',
    (tester) async {
      final service = _LocalService();
      await _open(tester, service);
      service.emit(XiaozhiServiceEventType.error, 'synthetic');
      await tester.pump();
      expect(service.stops, 1);
      expect(service.starts, 1);
      service.caption(XiaozhiCaptionSpeaker.assistant, 'stale');
      service.phase(XiaozhiAutoVoicePhase.listening);
      await tester.pump();
      expect(find.text('stale'), findsNothing);
      expect(find.text('Không thể tiếp tục cuộc gọi'), findsOneWidget);
      expect(service.starts, 1);
      await _tap(tester, _action);
      expect(service.starts, 2);
      expect(find.text('Mời bạn nói'), findsOneWidget);
    },
  );

  testWidgets('phase, mute and recovery stay distinct across rearm', (
    tester,
  ) async {
    final service = _LocalService();
    await _open(tester, service);
    expect(find.text('Mời bạn nói'), findsOneWidget);
    await _tap(tester, _mute);
    expect(find.text('Không gửi tiếng'), findsOneWidget);
    service.phase(XiaozhiAutoVoicePhase.playing);
    await tester.pump();
    expect(find.text('Đang trả lời'), findsOneWidget);
    expect(find.text('Bật tiếng'), findsOneWidget);
    service.phase(XiaozhiAutoVoicePhase.interrupted);
    await tester.pump();
    expect(find.text('Tạm dừng'), findsOneWidget);
    expect(find.text('Tiếp tục'), findsOneWidget);
    await _tap(tester, _action);
    expect(service.interrupts, 1);
    expect(find.text('Không gửi tiếng'), findsOneWidget);
    expect(service.muted, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'captions use typed metadata, CC drops hidden events and clears rows',
    (tester) async {
      final service = _LocalService();
      await _open(tester, service);
      expect(find.text('BẠN'), findsNothing);
      expect(find.text('ROBOTAI'), findsNothing);
      service.phase(XiaozhiAutoVoicePhase.playing);
      service.emit(XiaozhiServiceEventType.textMessage, 'Không phải phụ đề');
      await tester.pump();
      expect(find.text('Không phải phụ đề'), findsNothing);
      service.phase(XiaozhiAutoVoicePhase.listening);
      service.caption(XiaozhiCaptionSpeaker.user, 'Bạn vừa nói');
      await tester.pump();
      expect(find.text('BẠN'), findsOneWidget);
      expect(find.text('Bạn vừa nói'), findsOneWidget);
      expect(find.text('Đang xử lý câu hỏi'), findsOneWidget);
      service.phase(XiaozhiAutoVoicePhase.playing);
      service.caption(XiaozhiCaptionSpeaker.assistant, 'AI vừa nói');
      await tester.pump();
      expect(find.text('BẠN'), findsNothing);
      expect(find.text('ROBOTAI'), findsOneWidget);
      expect(find.text('Bạn vừa nói'), findsNothing);
      expect(find.text('AI vừa nói'), findsOneWidget);
      service.phase(XiaozhiAutoVoicePhase.listening);
      await tester.pump();
      expect(find.text('AI vừa nói'), findsNothing);
      expect(find.text('Mời bạn nói'), findsOneWidget);
      await _tap(tester, _cc);
      expect(find.text('Bạn vừa nói'), findsNothing);
      service.caption(XiaozhiCaptionSpeaker.assistant, 'Không hiện lại');
      await _tap(tester, _cc);
      expect(find.text('Không hiện lại'), findsNothing);
      expect(find.text('AI vừa nói'), findsNothing);
    },
  );

  testWidgets(
    'explicit interruption clears captions and ignores callbacks while in progress',
    (tester) async {
      final service = _LocalService()..interruptBarrier = Completer<void>();
      await _open(tester, service);
      service.phase(XiaozhiAutoVoicePhase.playing);
      service.caption(XiaozhiCaptionSpeaker.assistant, 'Đoạn trước khi ngắt');
      await tester.pump();
      await _tap(tester, _action);
      expect(find.text('Đoạn trước khi ngắt'), findsNothing);
      expect(find.text('Đang ngắt phản hồi'), findsOneWidget);
      service.caption(XiaozhiCaptionSpeaker.assistant, 'Đoạn tới muộn');
      await tester.pump();
      expect(find.text('Đoạn tới muộn'), findsNothing);
      expect(tester.widget<TextButton>(find.byKey(_action)).onPressed, isNull);
      service.interruptBarrier!.complete();
      await tester.pump();
      expect(find.text('Mời bạn nói'), findsOneWidget);
    },
  );

  testWidgets(
    'background never restarts mic automatically and retry retains mute',
    (tester) async {
      final service = _LocalService();
      await _open(tester, service);
      await _tap(tester, _mute);
      service.caption(XiaozhiCaptionSpeaker.user, 'Phụ đề cũ');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(find.text('Phụ đề cũ'), findsNothing);
      expect(service.stops, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(service.starts, 1);
      await _tap(tester, _action);
      expect(service.starts, 2);
      expect(find.text('Không gửi tiếng'), findsOneWidget);
    },
  );

  testWidgets(
    'duplicate hang-up is guarded and stops the shared service once',
    (tester) async {
      final service = _LocalService()..stopBarrier = Completer<void>();
      await _open(tester, service);
      final action = tester.widget<TextButton>(find.byKey(_end)).onPressed!;
      action();
      action();
      await tester.pump();
      expect(service.stops, 1);
      expect(find.text('Đang kết thúc'), findsOneWidget);
      service.stopBarrier!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(VoiceCallScreen), findsNothing);
      expect(service.stops, 1);
    },
  );

  testWidgets('error recovery, large text and static face remain usable', (
    tester,
  ) async {
    final service = _LocalService()..failStart = true;
    await _open(tester, service, narrow: true);
    expect(find.text('Không thể tiếp tục cuộc gọi'), findsOneWidget);
    expect(find.byType(SignalFace), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(_end));
    expect(find.byKey(_end).hitTestable(), findsOneWidget);
    service.failStart = false;
    await _tap(tester, _action);
    expect(find.text('Mời bạn nói'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
