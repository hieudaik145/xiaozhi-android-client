import 'dart:io';
import 'dart:ui' as ui;

import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/widgets/conversation_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _out = String.fromEnvironment('ROBOTAI_DATE_EVIDENCE_DIR');
const _fontPath = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_FONT');
const _iconsPath = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_ICONS');
const _font = 'RobotAIDateEvidence';

void main() {
  final now = DateTime(2026, 12, 22, 0, 30);

  test('today uses local time and yesterday follows the calendar boundary', () {
    expect(
      formatConversationTime(DateTime(2026, 12, 22, 0, 5), now: now),
      '00:05',
    );
    expect(
      formatConversationTime(DateTime(2026, 12, 21, 23, 59), now: now),
      'Hôm qua',
    );
    final sameTimeInUtc = DateTime(2026, 12, 22, 0, 5).toUtc();
    expect(formatConversationTime(sameTimeInUtc, now: now.toUtc()), '00:05');
  });

  test('recent days show weekday through day seven, older days show date', () {
    expect(
      formatConversationTime(DateTime(2026, 12, 20), now: now),
      'Chủ nhật',
    );
    expect(formatConversationTime(DateTime(2026, 12, 15), now: now), 'Thứ Ba');
    expect(
      formatConversationTime(DateTime(2026, 12, 14, 23, 59), now: now),
      '14/12',
    );
    expect(
      formatConversationTime(DateTime(2025, 12, 14), now: now),
      '14/12/2025',
    );
    expect(formatConversationTime(DateTime(2026, 12, 23), now: now), '23/12');
  });

  testWidgets('archived date stays readable at 320dp with 200% text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final year = DateTime.now().year - 2;
    final boundary = GlobalKey();
    if (_out.isNotEmpty) {
      await tester.runAsync(() async {
        for (final (name, path) in [
          (_font, _fontPath),
          ('MaterialIcons', _iconsPath),
        ]) {
          final loader = FontLoader(name);
          loader.addFont(File(path).readAsBytes().then(ByteData.sublistView));
          await loader.load();
        }
      });
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark().copyWith(
            textTheme: ThemeData.dark().textTheme.apply(
              fontFamily: _out.isNotEmpty ? _font : null,
            ),
          ),
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(2)),
                child: child!,
              ),
          home: Scaffold(
            backgroundColor: const Color(0xff0a0e1a),
            body: ListView(
              children: [
                ConversationTile(
                  voiceHomeEntry: true,
                  conversation: Conversation(
                    id: 'date-audit-fixture',
                    title: 'Lịch sử thử nghiệm',
                    type: ConversationType.dify,
                    lastMessageTime: DateTime(year, 3, 2, 14, 30),
                    lastMessage: 'Tin nhắn tổng hợp.',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('02/03/$year'), findsOneWidget);
    expect(find.text('14:30'), findsNothing);
    expect(tester.takeException(), isNull);
    if (_out.isNotEmpty) {
      await tester.pumpAndSettle();
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final png = await render.toImage(pixelRatio: 1.5);
        try {
          final bytes = (await png.toByteData(format: ui.ImageByteFormat.png))!;
          await File('$_out/old-chat-date-320-200.png').writeAsBytes(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          );
        } finally {
          png.dispose();
        }
      });
    }
  });
}
