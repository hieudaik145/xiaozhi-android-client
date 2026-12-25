import 'dart:io';
import 'dart:ui' as ui;

import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/screens/voice_call_screen.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _outputDir = String.fromEnvironment('ROBOTAI_CALL_EVIDENCE_DIR');
const _fontPath = String.fromEnvironment('ROBOTAI_CALL_EVIDENCE_FONT');
const _iconsPath = String.fromEnvironment('ROBOTAI_CALL_EVIDENCE_ICONS');
const _font = 'RobotAIEvidence';

class _RenderService extends XiaozhiService {
  _RenderService()
    : super(
        websocketUrl: 'wss://fixture.invalid',
        macAddress: 'fixture',
        token: '',
        voiceDiagnosticsEnabled: false,
      );

  XiaozhiServiceListener? _listener;
  bool _muted = false;

  void phase(XiaozhiAutoVoicePhase phase) => _listener?.call(
    XiaozhiServiceEvent(XiaozhiServiceEventType.autoVoicePhase, phase),
  );

  void caption(XiaozhiCaptionSpeaker speaker, String text) => _listener?.call(
    XiaozhiServiceEvent(
      XiaozhiServiceEventType.voiceCaption,
      XiaozhiVoiceCaption(speaker, text),
    ),
  );

  @override
  void addListener(XiaozhiServiceListener listener) => _listener = listener;

  @override
  void removeListener(XiaozhiServiceListener listener) => _listener = null;

  @override
  bool get isMuted => _muted;

  @override
  void toggleMute() => _muted = !_muted;

  @override
  Future<void> switchToVoiceCallMode() async {}

  @override
  Future<void> startListeningCall() async =>
      phase(XiaozhiAutoVoicePhase.listening);

  @override
  Future<void> switchToChatMode() async {}

  @override
  Future<void> sendAbortMessage() async =>
      phase(XiaozhiAutoVoicePhase.interrupted);
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await File('$_outputDir${Platform.pathSeparator}$name.png').writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    } finally {
      image.dispose();
    }
  });
}

void main() {
  testWidgets(
    'capture actual call UI with synthetic phases and captions',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final loader = FontLoader(_font);
      final icons = FontLoader('MaterialIcons');
      await tester.runAsync(() async {
        final output = Directory(_outputDir);
        expect(await output.exists(), isTrue);
        final font = File(_fontPath);
        expect(await font.exists(), isTrue);
        loader.addFont(font.readAsBytes().then(ByteData.sublistView));
        final iconFont = File(_iconsPath);
        expect(await iconFont.exists(), isTrue);
        icons.addFont(iconFont.readAsBytes().then(ByteData.sublistView));
        await loader.load();
        await icons.load();
      });

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      final service = _RenderService();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark().copyWith(
              appBarTheme: const AppBarTheme(
                titleTextStyle: TextStyle(
                  fontFamily: _font,
                  color: Colors.white,
                  fontSize: 20,
                ),
              ),
              textTheme: ThemeData.dark().textTheme.apply(fontFamily: _font),
              primaryTextTheme: ThemeData.dark().primaryTextTheme.apply(
                fontFamily: _font,
              ),
            ),
            builder:
                (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(disableAnimations: true),
                  child: child!,
                ),
            home: VoiceCallScreen(
              conversation: Conversation(
                id: 'fixture-conversation',
                title: 'Trợ lý Xiaozhi',
                type: ConversationType.xiaozhi,
                lastMessageTime: DateTime.utc(2026),
                lastMessage: '',
              ),
              service: service,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mời bạn nói'), findsOneWidget);
      service.caption(
        XiaozhiCaptionSpeaker.user,
        'Lên kế hoạch cho buổi sáng nhé.',
      );
      await tester.pump();
      expect(find.text('BẠN'), findsOneWidget);
      expect(find.text('Đang xử lý câu hỏi'), findsOneWidget);
      await _capture(tester, key, '01-dang-xu-ly');

      service.phase(XiaozhiAutoVoicePhase.playing);
      service.caption(
        XiaozhiCaptionSpeaker.assistant,
        'Được. Mình sẽ bắt đầu với ba việc quan trọng nhất.',
      );
      await tester.pump();
      expect(find.text('ROBOTAI'), findsOneWidget);
      await _capture(tester, key, '02-ai-tra-loi');

      await tester.tap(find.text('Ngắt phản hồi'));
      await tester.pumpAndSettle();
      expect(find.text('Tiếp tục'), findsOneWidget);
      expect(find.text('ROBOTAI'), findsNothing);
      await _capture(tester, key, '03-tiep-tuc');

      service.phase(XiaozhiAutoVoicePhase.listening);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tắt tiếng'));
      await tester.pumpAndSettle();
      expect(find.text('Không gửi tiếng'), findsOneWidget);
      await _capture(tester, key, '04-khong-gui-tieng');
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: _outputDir.isEmpty || _fontPath.isEmpty || _iconsPath.isEmpty,
  );
}
