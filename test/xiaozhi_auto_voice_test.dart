import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _Audio implements XiaozhiAudio, XiaozhiPlaybackDrain {
  final input = StreamController<Uint8List>.broadcast(sync: true);
  final drainRequests = <Completer<bool>>[];
  final played = <int>[];
  bool muted = false;
  int starts = 0;
  int cuts = 0;
  Completer<void>? holdStop;

  @override
  Stream<Uint8List> get frames => input.stream;
  @override
  Future<void> start() async => starts++;
  @override
  Future<void> stop({required bool flush}) async {}
  @override
  Future<void> play(Uint8List bytes) async => played.add(bytes.first);
  @override
  Future<void> stopPlaying() async {
    cuts++;
    await holdStop?.future;
  }

  @override
  void setMuted(bool value) => muted = value;
  @override
  Future<bool> waitForPlaybackDrain() {
    final drain = Completer<bool>();
    drainRequests.add(drain);
    return drain.future;
  }

  // Deliberately let a fake frame escape native input: the socket's gate also
  // needs to reject it at the exact transition.
  void mic(int frame) => input.add(Uint8List.fromList([frame]));
}

class _Fixture {
  _Fixture(this.http, {void Function()? onDrained}) {
    http.listen((request) async {
      socket = await WebSocketTransformer.upgrade(request);
      socket.listen((wire) {
        if (wire is List<int>) {
          uplink.add(wire.first);
          return;
        }
        final json = jsonDecode(wire as String) as Map<String, dynamic>;
        if (json['type'] == 'hello') {
          send({'type': 'hello', 'transport': 'websocket'});
        } else {
          sent.add(json);
        }
      });
    });
    client = XiaozhiService(
      websocketUrl: 'ws://127.0.0.1:${http.port}/fixture',
      macAddress: 'fixture-device',
      token: '',
      audio: audio,
      onAutoReplyDrained: onDrained,
      retryDelays: const [],
      voiceDiagnosticsEnabled: false,
      autoVoiceTerminalTimeout: const Duration(milliseconds: 250),
    );
    client.addListener((event) {
      if (event.type == XiaozhiServiceEventType.autoVoicePhase) {
        phases.add(event.data as XiaozhiAutoVoicePhase);
      }
      if (event.type == XiaozhiServiceEventType.textMessage) {
        text.add(event.data! as String);
      }
    });
  }

  static const session = 'fixture-session';
  final HttpServer http;
  late final WebSocket socket;
  late final XiaozhiService client;
  final audio = _Audio();
  final uplink = <int>[];
  final sent = <Map<String, dynamic>>[];
  final phases = <XiaozhiAutoVoicePhase>[];
  final text = <String>[];

  List<String> get starts => [
    for (final p in sent)
      if (p['type'] == 'listen' && p['state'] == 'start')
        '${p['mode']}:${p['session_id']}',
  ];

  Future<void> connect({bool auto = true}) async {
    await client.connect();
    if (auto) {
      await client.startListeningCall();
    } else {
      await client.startListening();
    }
    await until(() => starts.length == 1);
  }

  void send(Map<String, Object> event) =>
      socket.add(jsonEncode({'session_id': session, ...event}));
  void start() => send({'type': 'tts', 'state': 'start'});
  void sentence() =>
      send({'type': 'tts', 'state': 'sentence_start', 'text': 'fixture'});
  void done() => send({'type': 'tts', 'state': 'stop'});
  void binary(int frame) => socket.add([frame]);

  Future<void> close() async {
    for (final drain in audio.drainRequests) {
      if (!drain.isCompleted) drain.complete(false);
    }
    if (audio.holdStop case final stop? when !stop.isCompleted) stop.complete();
    await client.dispose();
    await socket.close();
    await http.close(force: true);
    await audio.input.close();
  }
}

Future<_Fixture> _fixture({void Function()? onDrained}) async {
  final f = _Fixture(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    onDrained: onDrained,
  );
  addTearDown(f.close);
  return f;
}

Future<void> until(bool Function() condition) async {
  final deadline = Stopwatch()..start();
  while (!condition() && deadline.elapsed < const Duration(seconds: 3)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue);
}

Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 45));

void main() {
  test(
    'external follow-up resume requires verified current playback drain',
    () async {
      var drained = 0;
      final f = await _fixture(onDrained: () => drained++);
      await f.connect();
      f.start();
      f.binary(9);
      f.done();
      await until(() => f.audio.drainRequests.length == 1);
      expect(f.client.resumeAutoVoiceAfterDrain(), false);
      expect(f.starts, hasLength(1));
      f.audio.drainRequests.single.complete(true);
      await until(() => drained == 1);
      expect(f.client.resumeAutoVoiceAfterDrain(), true);
      await until(() => f.starts.length == 2);
      expect(f.client.resumeAutoVoiceAfterDrain(), false);
    },
  );

  test(
    'auto gates even binary-first, preserves TTS and rearms once after drain',
    () async {
      final f = await _fixture();
      final a = f.audio;
      await f.connect();
      a.mic(1);
      await until(() => f.uplink.length == 1);

      f.binary(21); // Some servers send the first Opus packet before JSON.
      await until(() => a.played.length == 1);
      expect(a.muted, isTrue);
      a.mic(2);
      f.start();
      f.sentence();
      f.done();
      f.done(); // duplicate terminal cannot rearm twice
      await until(() => a.drainRequests.length == 1);
      expect(f.text, ['fixture']);
      expect(f.starts, ['auto:${_Fixture.session}']);
      a.mic(3);
      f.binary(22); // Tail queued after terminal must invalidate the old fence.
      await until(() => a.played.length == 2);
      a.drainRequests[0].complete(true);
      await until(() => a.drainRequests.length == 2);
      expect(f.uplink, [1]);
      expect(a.muted, isTrue);
      expect(f.starts, hasLength(1));
      a.drainRequests[1].complete(true);
      await until(() => f.starts.length == 2);
      expect(a.muted, isFalse);
      expect(a.cuts, 0); // a normal tts.stop must not discard queued playback
      a.mic(4);
      await until(() => f.uplink.length == 2);

      f.start();
      f.binary(23);
      await until(() => a.played.length == 3);
      a.mic(5);
      f.done();
      await until(() => a.drainRequests.length == 3);
      a.drainRequests[2].complete(true);
      await until(() => f.starts.length == 3);
      a.mic(6);
      await until(() => f.uplink.length == 3);
      expect(f.uplink, [1, 4, 6]);
      expect(a.played, [21, 22, 23]);
      expect(a.starts, 1); // only the control turn restarts, not the microphone
      expect(f.starts, List.filled(3, 'auto:${_Fixture.session}'));
    },
  );

  test(
    'new TTS starting while previous fence drains keeps the auto mic closed',
    () async {
      final f = await _fixture();
      final a = f.audio;
      await f.connect();
      f.start();
      f.done();
      await until(() => a.drainRequests.length == 1);
      f.start();
      f.binary(21);
      await until(() => a.played.length == 1);
      a.drainRequests[0].complete(true);
      a.mic(6);
      await tick();
      expect(f.starts, hasLength(1));
      expect(f.uplink, isEmpty);
      expect(a.muted, isTrue);
      f.done();
      await until(() => a.drainRequests.length == 2);
      a.drainRequests[1].complete(true);
      await until(() => f.starts.length == 2);
    },
  );

  test(
    'explicit interrupt cuts audio before rearm and preserves user mute',
    () async {
      final f = await _fixture();
      final a = f.audio;
      await f.connect();
      f.start();
      f.binary(21);
      await until(() => a.played.length == 1);
      f.client.toggleMute();
      f.client.toggleMute(); // cannot unmute native input during playback
      expect(a.muted, isTrue);
      f.client.toggleMute();
      expect(f.client.isMuted, isTrue);
      f.done();
      await until(() => a.drainRequests.length == 1);
      a.holdStop = Completer<void>();
      final interrupt = f.client.sendAbortMessage();
      await until(() => a.cuts == 1);
      f.binary(22); // stale old-response audio can't recreate the player
      f.done();
      a.drainRequests[0].complete(true);
      a.mic(1);
      await until(() => f.sent.any((event) => event['type'] == 'abort'));
      await tick();
      expect(f.starts, hasLength(1));
      expect(a.played, [21]);
      expect(f.uplink, isEmpty);
      a.holdStop!.complete();
      await interrupt;
      await until(() => f.starts.length == 2);
      expect(a.muted, isTrue);
      expect(f.client.isMuted, isTrue);
      a.mic(2);
      f.client.toggleMute();
      a.mic(3);
      await until(() => f.uplink.isNotEmpty);
      expect(f.uplink, [3]);
    },
  );

  test(
    'missing terminal and native drain failure fail closed and permit hand recovery',
    () async {
      final f = await _fixture();
      final a = f.audio;
      await f.connect();
      f.sentence(); // also protect nonstandard servers with no tts.start
      await until(() => f.phases.contains(XiaozhiAutoVoicePhase.interrupted));
      expect(f.starts, hasLength(1));
      expect(a.drainRequests, isEmpty);
      expect(a.muted, isTrue);
      a.mic(1);
      f.done(); // late, but valid terminal triggers a fresh bounded drain
      await until(() => a.drainRequests.length == 1);
      a.drainRequests[0].complete(false);
      await tick();
      expect(f.starts, hasLength(1));
      expect(f.uplink, isEmpty);
      expect(
        f.phases.where((p) => p == XiaozhiAutoVoicePhase.interrupted),
        hasLength(1),
      );
      await f.client.sendAbortMessage();
      await until(() => f.starts.length == 2);
      expect(a.muted, isFalse);
    },
  );

  for (final hangUp in [true, false]) {
    test(
      '${hangUp ? 'hang-up' : 'transport loss'} invalidates pending rearm',
      () async {
        final f = await _fixture();
        final a = f.audio;
        await f.connect();
        f.start();
        f.binary(21);
        f.done();
        await until(() => a.drainRequests.length == 1);
        if (hangUp) {
          await f.client.switchToChatMode();
          f.start();
          f.binary(22);
          f.done();
        } else {
          await f.socket.close();
          await until(() => !f.client.isConnected);
        }
        a.drainRequests[0].complete(true);
        await until(() => !f.client.isRecording);
        await tick();
        expect(f.starts, hasLength(1));
        expect(a.played, [21]);
        expect(f.phases, isNot(contains(XiaozhiAutoVoicePhase.listening)));
      },
    );
  }

  test('manual capture and control are untouched', () async {
    final f = await _fixture();
    final a = f.audio;
    await f.connect(auto: false);
    f.start();
    f.binary(21);
    f.done();
    await until(() => a.played.length == 1);
    a.mic(1);
    await until(() => f.uplink.length == 1);
    expect(a.muted, isFalse);
    expect(a.drainRequests, isEmpty);
    expect(f.phases, isEmpty);
    await f.client.stopListening();
    await until(() => f.sent.any((event) => event['state'] == 'stop'));
    expect(f.starts, ['manual:${_Fixture.session}']);
  });
}
