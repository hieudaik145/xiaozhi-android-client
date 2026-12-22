import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _SilentAudio implements XiaozhiAudio {
  final _frames = StreamController<Uint8List>.broadcast();
  Completer<void>? pauseStop;

  @override
  Stream<Uint8List> get frames => _frames.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop({required bool flush}) async {}
  @override
  Future<void> play(Uint8List bytes) async {}
  @override
  Future<void> stopPlaying() async => await pauseStop?.future;
  @override
  void setMuted(bool muted) {}
}

class _Fixture {
  _Fixture(this.http) {
    http.listen((request) async {
      socket = await WebSocketTransformer.upgrade(request);
      socket.listen((wire) {
        if (wire is! String) return;
        final message = jsonDecode(wire) as Map<String, dynamic>;
        switch ((message['type'], message['state'])) {
          case ('hello', _):
            send({'type': 'hello', 'transport': 'websocket'});
          case ('listen', 'start'):
            starts++;
          case ('abort', _):
            aborts++;
        }
      });
    });

    service = XiaozhiService(
      websocketUrl: 'ws://127.0.0.1:${http.port}/fixture',
      macAddress: 'fixture-device',
      token: '',
      audio: audio,
      retryDelays: const [],
      voiceDiagnosticsEnabled: false,
    );
    service.addListener((event) {
      switch (event.type) {
        case XiaozhiServiceEventType.voiceCaption:
          final caption = event.data! as XiaozhiVoiceCaption;
          captions.add((caption.speaker, caption.text));
        case XiaozhiServiceEventType.textMessage:
          replies.add(event.data! as String);
        case XiaozhiServiceEventType.userMessage:
          recognized.add(event.data! as String);
        default:
          break;
      }
    });
  }

  final HttpServer http;
  late final WebSocket socket;
  late final XiaozhiService service;
  final audio = _SilentAudio();
  final captions = <(XiaozhiCaptionSpeaker, String)>[];
  final replies = <String>[];
  final recognized = <String>[];
  int starts = 0;
  int aborts = 0;
  bool connected = false;

  void send(Map<String, Object> packet) =>
      socket.add(jsonEncode({'session_id': 'fixture-session', ...packet}));

  void stt(String text) => send({'type': 'stt', 'text': text});
  void tts(String state, [String? text]) =>
      send({'type': 'tts', 'state': state, if (text != null) 'text': text});

  Future<void> start({bool auto = true}) async {
    if (!connected) {
      await service.connect();
      connected = true;
    }
    final expectedStarts = starts + 1;
    if (auto) {
      await service.startListeningCall();
    } else {
      await service.startListening();
    }
    await _until(() => starts == expectedStarts);
  }

  Future<void> close() async {
    if (audio.pauseStop case final pending? when !pending.isCompleted) {
      pending.complete();
    }
    await service.dispose();
    if (connected) await socket.close();
    await http.close(force: true);
    await audio._frames.close();
  }
}

Future<_Fixture> _fixture() async {
  final fixture = _Fixture(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
  );
  addTearDown(fixture.close);
  return fixture;
}

Future<void> _until(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition() && watch.elapsed < const Duration(seconds: 4)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue);
}

void main() {
  test(
    'hands-free captions use only accepted, nonempty STT and TTS sentences',
    () async {
      final f = await _fixture();
      await f.start();
      f.send({'type': 'stt', 'session_id': 'other', 'text': 'wrong call'});
      f.stt('   ');
      f.stt(' Xin chào ');
      f.send({'type': 'llm', 'text': 'fallback is not a caption'});
      f.tts('start', 'control only');
      f.tts('sentence_start', '   ');
      f.tts('sentence_start', ' Một câu ');
      f.tts('sentence_start', ' Câu thứ hai ');
      f.tts('stop');
      await _until(() => f.starts == 2);
      expect(f.captions, [
        (XiaozhiCaptionSpeaker.user, 'Xin chào'),
        (XiaozhiCaptionSpeaker.assistant, 'Một câu'),
        (XiaozhiCaptionSpeaker.assistant, 'Câu thứ hai'),
      ]);
      expect(f.recognized, ['   ', ' Xin chào ']);
      expect(f.replies, [
        'fallback is not a caption',
        '   ',
        ' Một câu ',
        ' Câu thứ hai ',
      ]);
    },
  );

  test(
    'manual capture never captions, and an auto reply needs no STT before abort',
    () async {
      final f = await _fixture();
      await f.start(auto: false);
      f.stt('manual STT');
      f.tts('sentence_start', 'manual reply');
      await _until(() => f.replies.isNotEmpty);
      expect(f.recognized, ['manual STT']);
      expect(f.captions, isEmpty);

      await f.service.switchToChatMode();
      await f.start();
      f.tts('start');
      f.tts('stop');
      await _until(() => f.starts == 3);
      expect(f.captions, isEmpty);
      f.tts('sentence_start', 'TTS only');
      await _until(() => f.captions.length == 1);
      expect(f.captions.single, (XiaozhiCaptionSpeaker.assistant, 'TTS only'));
    },
  );

  test(
    'abort drops in-flight captions and requires fresh STT before captioning again',
    () async {
      final f = await _fixture();
      await f.start();
      f.tts('sentence_start', 'old reply');
      await _until(() => f.captions.length == 1);
      f.audio.pauseStop = Completer<void>();
      final interrupt = f.service.sendAbortMessage();
      await _until(() => f.aborts == 1);
      f.stt('stale during abort');
      f.tts('sentence_start', 'stale during abort');
      f.audio.pauseStop!.complete();
      await interrupt;
      await _until(() => f.starts == 2);
      f.tts('sentence_start', 'late after abort');
      f.stt('late while gated');
      f.tts('stop');
      await _until(() => f.starts == 3);
      expect(f.captions, [(XiaozhiCaptionSpeaker.assistant, 'old reply')]);
      expect(
        f.replies,
        contains('late after abort'),
      ); // No change to event consumers.
      f.stt('new speech');
      f.tts('sentence_start', 'new reply');
      await _until(() => f.captions.length == 3);
      expect(f.captions.skip(1), [
        (XiaozhiCaptionSpeaker.user, 'new speech'),
        (XiaozhiCaptionSpeaker.assistant, 'new reply'),
      ]);
    },
  );
}
