import 'dart:convert';
import 'dart:io';
import 'package:ai_assistant/services/robot_skill_text_audio.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => HttpOverrides.global = null);
  test(
    'skills text fallback uses real loopback text protocol and no audio uplink',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final packets = <Map<String, dynamic>>[];
      final peers = <WebSocket>[];
      const audio = RobotSkillTextOnlyAudio();
      expect(await audio.frames.toList(), isEmpty);
      await expectLater(audio.start(), throwsStateError);
      server.listen((request) async {
        final ws = await WebSocketTransformer.upgrade(request);
        peers.add(ws);
        ws.listen((wire) {
          expect(wire, isA<String>(), reason: 'No PCM/Opus upload allowed');
          final p = jsonDecode(wire as String) as Map<String, dynamic>;
          packets.add(p);
          if (p['type'] == 'hello')
            ws.add(
              jsonEncode({
                'type': 'hello',
                'transport': 'websocket',
                'session_id': 'skill-loopback',
              }),
            );
          if (p['type'] == 'listen') {
            expect(p['state'], 'detect');
            expect(p['source'], 'text');
            expect(p['text'], 'Hỏi thử, không thao tác thiết bị');
            for (final message in [
              {'type': 'tts', 'state': 'start'},
              {
                'type': 'tts',
                'state': 'sentence_start',
                'text': 'Tăng âm lượng',
              },
              {'type': 'tts', 'state': 'stop'},
            ])
              ws.add(jsonEncode({'session_id': 'skill-loopback', ...message}));
          }
        });
      });
      final client = XiaozhiService(
        websocketUrl: 'ws://127.0.0.1:' + server.port.toString() + '/skills',
        macAddress: 'synthetic-only',
        token: '',
        audio: audio,
        retryDelays: const [],
        voiceDiagnosticsEnabled: false,
        firstTextTimeout: const Duration(seconds: 1),
      );
      try {
        await client.connect();
        final response = await client.sendTextMessage(
          'Hỏi thử, không thao tác thiết bị',
        );
        expect(response, 'Tăng âm lượng');
        expect(packets.where((p) => p['type'] == 'listen'), hasLength(1));
        expect(packets.any((p) => p['state'] == 'start'), isFalse);
      } finally {
        await client.dispose();
        for (final p in peers) await p.close();
        await server.close(force: true);
      }
    },
  );
}