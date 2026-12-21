import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/utils/voice_diagnostics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/io.dart';

const _timeout = Duration(seconds: 4);

class _FakeAudio implements XiaozhiAudio {
  final outgoing = StreamController<Uint8List>.broadcast(sync: true);
  final playbackStarted = Completer<void>();
  final playbackDone = Completer<void>();
  int startCount = 0;
  int stopCount = 0;

  @override
  Stream<Uint8List> get frames => outgoing.stream;

  @override
  Future<void> start() async {
    startCount++;
  }

  @override
  Future<void> stop({required bool flush}) async {
    stopCount++;
  }

  @override
  Future<void> play(Uint8List data) {
    if (!playbackStarted.isCompleted) playbackStarted.complete();
    return playbackDone.future;
  }

  @override
  Future<void> stopPlaying() async {}

  @override
  void setMuted(bool muted) {}
}

void main() {
  late DebugPrintCallback original;
  late List<String> logs;

  setUp(() {
    original = debugPrint;
    logs = [];
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message?.startsWith(VoiceDiagnostics.marker) == true)
        logs.add(message!);
    };
  });
  tearDown(() {
    debugPrint = original;
  });

  testWidgets('debug opt-out is silent; active counters aggregate and reset', (
    tester,
  ) async {
    expect(
      VoiceDiagnostics.begin(VoiceDiagnosticMode.manual, enabled: false),
      isNull,
    );
    await tester.pump(const Duration(seconds: 8));
    expect(logs, isEmpty);

    final first = VoiceDiagnostics.begin(VoiceDiagnosticMode.auto)!;
    first.count(VoiceMetric.pcmChunks, 8);
    first.count(VoiceMetric.pcmBytes, 2560);
    for (var i = 0; i < 100; i++) {
      first.count(VoiceMetric.uplinkQueuedFrames);
    }
    expect(logs, hasLength(1)); // no per-frame logging
    await tester.pump(const Duration(seconds: 4));
    expect(logs.last, contains('event=snapshot'));
    expect(logs.last, contains('uplinkQueuedFrames=100'));
    expect(logs.last, contains('pcmBytes=2560'));

    first.observeTtsStop();
    expect(first.active, isTrue); // TTS stop is not end-of-call in auto mode.
    first.finish(VoiceDiagnosticEnd.aborted);
    first.finish(VoiceDiagnosticEnd.disconnected);
    await tester.pump(const Duration(seconds: 8));
    expect(logs, hasLength(3));
    expect(logs.last, contains('event=final end=aborted'));
    final firstId = RegExp(r'attempt=\d+').firstMatch(logs.first)!.group(0);
    final second = VoiceDiagnostics.begin(VoiceDiagnosticMode.manual)!;
    second.count(VoiceMetric.recorderRequested);
    second.finish(VoiceDiagnosticEnd.captureError);
    expect(logs.last, isNot(contains(firstId!)));
    expect(logs.last, isNot(contains('uplinkQueuedFrames')));
    expect(logs.last, contains('recorderRequested=1'));
    debugPrint = original;
  });

  testWidgets(
    'manual reply window expires diagnostically without other action',
    (tester) async {
      final d =
          VoiceDiagnostics.begin(
            VoiceDiagnosticMode.manual,
            replyTimeout: const Duration(seconds: 5),
          )!;
      d.count(VoiceMetric.listenStopQueued);
      d.waitForManualReply();
      await tester.pump(const Duration(seconds: 4));
      expect(d.active, isTrue);
      expect(logs.last, contains('event=snapshot'));
      await tester.pump(const Duration(seconds: 1));
      expect(d.active, isFalse);
      expect(logs.last, contains('event=final end=replyTimeout'));
      expect(logs.last, contains('listenStopQueued=1'));
      debugPrint = original;
    },
  );

  test(
    'manual stop keeps reply and playback correlated, arbitrary content stays private',
    () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final ctrlStart = Completer<void>();
      final ctrlStop = Completer<void>();
      final rxVoiceFrame = Completer<void>();
      final terminal = Completer<void>();
      final audio = _FakeAudio();
      WebSocket? localSocket;
      const secretSession = 'fixture-private-session';
      const secretEndpoint = 'wss://fixture-private-host.invalid/xiaozhi/v1/';
      const secretToken = 'fixture-private-token';
      const secretDevice = 'fixture-private-device';
      const secretClient = 'fixture-private-client';
      const secretUser = 'fixture-private-speech-text';
      const secretAssistant = 'fixture-private-assistant-text';

      void reply(WebSocket socket, Map<String, Object> payload) =>
          socket.add(jsonEncode({'session_id': secretSession, ...payload}));
      final listener = http.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        localSocket = socket;
        socket.listen((packet) {
          if (packet is List<int>) {
            if (!rxVoiceFrame.isCompleted) rxVoiceFrame.complete();
            return;
          }
          final msg = jsonDecode(packet as String) as Map<String, dynamic>;
          if (msg['type'] == 'hello') {
            reply(socket, {'type': 'hello'});
          } else if (msg['type'] == 'listen' && msg['state'] == 'start') {
            expect(msg['mode'], 'manual');
            expect(msg['session_id'], secretSession);
            if (!ctrlStart.isCompleted) ctrlStart.complete();
          } else if (msg['type'] == 'listen' && msg['state'] == 'stop') {
            expect(msg['mode'], 'manual');
            if (!ctrlStop.isCompleted) ctrlStop.complete();
          }
        });
      });
      final endpoint = 'ws://127.0.0.1:${http.port}/';
      final voice = XiaozhiService(
        websocketUrl: secretEndpoint,
        token: secretToken,
        macAddress: secretDevice,
        clientId: secretClient,
        audio: audio,
        retryDelays: const [],
        openSocket:
            (_, headers) async => IOWebSocketChannel(
              await WebSocket.connect(endpoint, headers: headers),
            ),
      );
      // Use a text reply as an event fence, not logged content.
      voice.addListener((ev) {
        if (ev.type == XiaozhiServiceEventType.textMessage &&
            !terminal.isCompleted) {
          terminal.complete();
        }
      });
      try {
        await voice.connect();
        await voice.startListening();
        await ctrlStart.future.timeout(_timeout);
        audio.outgoing.add(Uint8List.fromList([129, 201, 231]));
        await rxVoiceFrame.future.timeout(_timeout);
        await voice.stopListening();
        await ctrlStop.future.timeout(_timeout);
        expect(voice.isRecording, isFalse);
        expect(logs, hasLength(1)); // no final marker at mic release
        final socket = localSocket!;
        reply(socket, {'type': 'stt', 'text': secretUser});
        reply(socket, {'type': 'tts', 'state': 'start'});
        reply(socket, {
          'type': 'tts',
          'state': 'sentence_start',
          'text': secretAssistant,
        });
        socket.add([189, 171, 212, 201]);
        reply(socket, {'type': 'tts', 'state': 'stop'});
        await terminal.future.timeout(_timeout);
        await audio.playbackStarted.future.timeout(_timeout);
        expect(
          logs,
          hasLength(1),
        ); // pending fake player must be allowed to drain
        audio.playbackDone.complete();
        for (var i = 0; i < 20 && logs.length == 1; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(logs, hasLength(2));
        expect(logs.last, contains('event=final end=replyDone'));
        for (final marker in [
          'recorderReady=1',
          'recorderStopped=1',
          'listenStartQueued=1',
          'listenStopQueued=1',
          'uplinkQueuedFrames=1',
          'uplinkQueuedBytes=3',
          'sttEvents=1',
          'sttNonempty=1',
          'ttsStart=1',
          'ttsSentence=1',
          'ttsStop=1',
          'downlinkFrames=1',
          'downlinkBytes=4',
        ]) {
          expect(logs.last, contains(marker));
        }
        final captured = logs.join('\n');
        for (final privateValue in [
          secretSession,
          secretEndpoint,
          secretToken,
          secretDevice,
          secretClient,
          secretUser,
          secretAssistant,
          endpoint,
          '129, 201, 231',
          '189, 171, 212',
        ]) {
          expect(captured, isNot(contains(privateValue)));
        }
        expect(audio.startCount, 1);
        expect(audio.stopCount, 1);
      } finally {
        if (!audio.playbackDone.isCompleted) audio.playbackDone.complete();
        await voice.dispose();
        await localSocket?.close();
        await listener.cancel();
        await http.close(force: true);
        await audio.outgoing.close();
      }
    },
  );
}
