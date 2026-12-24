import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/services/android_voice_wake_port.dart';
import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:ai_assistant/services/voice_wake_diagnostics.dart';
import 'package:ai_assistant/services/xiaozhi_connection_check.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/services/xiaozhi_websocket_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const timeout = Duration(seconds: 5);

Future<void> until(bool Function() condition) async {
  final timer = Stopwatch()..start();
  while (!condition()) {
    if (timer.elapsed >= timeout) throw StateError('Fixture did not settle');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _Capture implements VoiceWakeCapture {
  bool active = false;
  int opens = 0;
  int closes = 0;
  void Function(Uint8List)? pcm;
  void Function()? inputLost;
  Completer<void>? lateOpen;

  @override
  Future<void> open(
    bool Function() isCurrent,
    void Function(Uint8List) onPcm,
    void Function() onInputLost,
  ) async {
    opens++;
    await lateOpen?.future;
    active = true;
    pcm = onPcm;
    inputLost = onInputLost;
  }

  void feed(
    int mark, {
    int amplitude = 512,
    int dc = 0,
    bool fragmented = false,
  }) {
    final frame = Uint8List(640);
    final sample = ByteData.sublistView(frame);
    for (var i = 1; i < 320; i++) {
      final swing = mark > 0 ? (i.isOdd ? amplitude : -amplitude) : 0;
      sample.setInt16(i * 2, dc + swing, Endian.little);
    }
    sample.setInt16(0, dc + mark, Endian.little);
    if (fragmented) {
      pcm?.call(Uint8List.sublistView(frame, 0, 127));
      pcm?.call(Uint8List.sublistView(frame, 127));
    } else {
      pcm?.call(frame);
    }
  }

  void settle() {
    for (var i = 0; i < 20; i++) {
      feed(0, fragmented: true);
    }
  }

  void wake() {
    feed(1); // Audible onset intentionally missed by fixture detector.
    feed(10);
    feed(11);
    feed(2); // Brief pause or unvoiced phoneme.
    for (var mark = 12; mark <= 15; mark++) {
      feed(mark);
    }
  }

  @override
  Future<void> close() async {
    closes++;
    active = false;
  }
}

class _Detector implements VoiceWakeDetector {
  int resets = 0;
  int closes = 0;
  int evaluated = 0;
  @override
  VoiceWakeDecision classify(Uint8List data) {
    evaluated++;
    if (data.first == 79) return VoiceWakeDecision.hangover;
    return data.first >= 10
        ? VoiceWakeDecision.speech
        : VoiceWakeDecision.quiet;
  }

  @override
  void reset() => resets++;
  @override
  void close() => closes++;
}

class _Playback implements VoiceWakePlayback {
  int acquisitions = 0;
  int releases = 0;
  int played = 0;
  int stopped = 0;
  Completer<void>? stopGate;
  void Function(int)? onFakePcmAccepted;
  var drain = Completer<bool>();
  Completer<bool>? focus;
  @override
  Future<bool> acquire() async {
    acquisitions++;
    return focus?.future ?? true;
  }

  @override
  Future<void> release() async => releases++;
  @override
  Future<void> play(Uint8List packet) async {
    played++;
    // Synthetic PCM acceptance only; no speaker/decoder involved.
    onFakePcmAccepted?.call(640);
  }

  @override
  Future<void> stop() async {
    stopped++;
    await stopGate?.future;
  }

  @override
  Future<bool> waitForPlaybackDrain() => drain.future;
}

class _Peer {
  _Peer(this.server);
  final HttpServer server;
  final sockets = <WebSocket>[];
  final messages = <Object>[];
  int closed = 0;
  String get url => 'ws://127.0.0.1:${server.port}/wake';
  List<Map<String, dynamic>> get json =>
      messages
          .whereType<String>()
          .map((s) => jsonDecode(s) as Map<String, dynamic>)
          .toList();
  List<List<int>> get audio => messages.whereType<List<int>>().toList();
  void hello() =>
      sockets.last.add('{"type":"hello","session_id":"wake-fixture"}');
  void tts(String state) =>
      sockets.last.add(jsonEncode({'type': 'tts', 'state': state}));
  static Future<_Peer> start({bool automaticHello = false}) async {
    final peer = _Peer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    peer.server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      peer.sockets.add(socket);
      socket.listen((data) {
        peer.messages.add(data as Object);
        if (automaticHello &&
            data is String &&
            jsonDecode(data)['type'] == 'hello') {
          socket.add('{"type":"hello","session_id":"wake-fixture"}');
        }
      }, onDone: () => peer.closed++);
    });
    addTearDown(() => peer.server.close(force: true));
    return peer;
  }
}

class _Fixture {
  _Fixture(
    this.peer, {
    this.coldLimit = const Duration(seconds: 4),
    this.turnLimit = const Duration(seconds: 60),
    this.opener,
    this.continuous = false,
    this.followupWindow = const Duration(seconds: 15),
    this.stopOnIdle = false,
    this.firstSpeechLimit,
    this.beforeFollowup,
    this.followupHandshakeLimit = const Duration(seconds: 2),
    this.recognitionLimit = const Duration(seconds: 10),
  }) {
    final timings = VoiceWakeDiagnostics(
      VoiceWakeDiagScope.foreground,
      markers.add,
    );
    playback.onFakePcmAccepted =
        VoiceWakePlayerQueueDiagnostics(timings).accepted;
    controller = VoiceHomeController(
      createPort: (_) => throw StateError('Legacy port is not expected.'),
      wakeDiagnostics: VoiceWakeDiagnostics(
        VoiceWakeDiagScope.foregroundEntry,
        markers.add,
      ),
      createWakePort:
          (profile) => AndroidVoiceWakePort(
            profile,
            capture: capture,
            playback: playback,
            diagnostics: timings,
            detector: () => detector,
            activity: XiaozhiNetworkActivity(),
            openSocket: opener,
            isForeground: () => true,
            coldLimit: coldLimit,
            turnLimit: turnLimit,
            recognitionLimit: recognitionLimit,
            beforeFollowup: beforeFollowup,
            followupHandshakeLimit: followupHandshakeLimit,
            continuous: continuous,
            followupWindow: followupWindow,
            stopOnIdle: stopOnIdle,
            firstSpeechLimit: firstSpeechLimit,
            encodeForTest: (p) {
              encoded++;
              return Uint8List.fromList([p[0], p[640], p[1280]]);
            },
          ),
      micPermissionStatus: () async => PermissionStatus.granted,
      requestMicPermission: () async => PermissionStatus.granted,
      persistAutoListen: (_) async {},
      onAcceptedEvent: (_, event) => saved.add(event),
    );
    addTearDown(() async {
      await controller.pauseAndHide();
      controller.dispose();
    });
  }

  final _Peer peer;
  final Future<void> Function()? beforeFollowup;
  final Duration followupHandshakeLimit;
  final bool continuous, stopOnIdle;
  final Duration followupWindow;
  final Duration? firstSpeechLimit;
  final Duration coldLimit;
  final Duration turnLimit;
  final Duration recognitionLimit;
  final XiaozhiSocketOpener? opener;
  final capture = _Capture();
  final playback = _Playback();
  final detector = _Detector();
  final saved = <XiaozhiServiceEvent>[];
  final markers = <VoiceWakeDiagRecord>[];
  int encoded = 0;
  late final VoiceHomeController controller;

  Future<void> initialize() => controller.initialize(
    profile: XiaozhiConfig(
      id: 'fixture',
      name: 'Fixture',
      websocketUrl: peer.url,
      macAddress: 'local-fixture',
      token: '',
    ),
    autoListen: false,
  );
}

void main() {
  for (final speaking in [false, true]) {
    test(
      'interrupt while speaking=$speaking keeps the wire and rejects stale output',
      () async {
        final peer = await _Peer.start(automaticHello: true);
        final f = _Fixture(peer, continuous: true);
        await f.initialize();
        await f.controller.armWake();
        f.capture.settle();
        f.capture.wake();
        await until(() => peer.audio.isNotEmpty);
        for (var i = 0; i < 80; i++) {
          f.capture.feed(0);
        }
        await until(
          () => peer.json.where((m) => m['state'] == 'stop').length == 1,
        );
        peer.sockets.single.add('{"type":"stt","text":"Wrong question"}');
        await until(() => f.controller.phase == VoiceHomePhase.wakeProcessing);
        if (speaking) {
          peer.tts('start');
          peer.sockets.single.add(<int>[123]);
          await until(() => f.playback.played == 1);
        }
        expect(f.controller.canInterrupt, isTrue);
        final beforeAudio = peer.audio.length;
        final cutting = f.controller.interruptReply();
        await f.controller.interruptReply();
        await until(
          () => peer.json.where((m) => m['type'] == 'abort').length == 1,
        );
        await cutting;
        expect(f.playback.stopped, 1);
        expect(f.controller.phase, VoiceHomePhase.awaitingFollowup);
        expect(f.controller.canInterrupt, isFalse);
        // Old output and recognition from the cancelled turn must be ignored.
        peer.sockets.single.add('{"type":"stt","text":"Stale old STT"}');
        peer.tts('start');
        peer.sockets.single.add(<int>[122]);
        peer.tts('stop');
        for (var i = 0; i < 35; i++) {
          f.capture.feed(0);
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(f.playback.played, speaking ? 1 : 0);
        expect(peer.audio.length, beforeAudio);
        expect(f.controller.phase, VoiceHomePhase.awaitingFollowup);
        // New speech -> one start/stop on exactly the same authenticated channel.
        f.capture.wake();
        await until(() => peer.audio.length > beforeAudio);
        peer.sockets.single.add(<int>[124]);
        for (var i = 0; i < 80; i++) {
          f.capture.feed(0);
        }
        await until(
          () => peer.json.where((m) => m['state'] == 'stop').length == 2,
        );
        expect(f.playback.played, speaking ? 1 : 0);
        expect(peer.sockets, hasLength(1));
        expect(f.capture.opens, 1);
        peer.sockets.single.add('{"type":"stt","text":"Corrected question"}');
        await until(() => f.controller.phase == VoiceHomePhase.wakeProcessing);
        peer.tts('start');
        peer.sockets.single.add(<int>[125]);
        await until(() => f.playback.played == (speaking ? 2 : 1));
        peer.tts('stop');
        f.playback.drain.complete(true);
        await until(
          () => f.controller.phase == VoiceHomePhase.awaitingFollowup,
        );
        expect(peer.json.where((m) => m['type'] == 'abort'), hasLength(1));
      },
    );
  }

  test(
    'sealed input without STT returns to waiting without holding a socket',
    () async {
      final peer = await _Peer.start(automaticHello: true);
      final f = _Fixture(
        peer,
        recognitionLimit: const Duration(milliseconds: 400),
      );
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      f.capture.wake();
      await until(() => peer.audio.isNotEmpty);
      for (var i = 0; i < 80; i++) {
        f.capture.feed(0);
      }
      await until(() => f.controller.phase == VoiceHomePhase.wakeRecognizing);
      await until(
        () => peer.json.where((m) => m['state'] == 'stop').length == 1,
      );
      await until(
        () =>
            peer.closed == 1 &&
            f.controller.phase == VoiceHomePhase.wakeStandby,
      );
      expect(
        f.markers.where(
          (m) => m.event == VoiceWakeDiagEvent.recognitionTimeout,
        ),
        hasLength(1),
      );
      expect(f.capture.opens, 1);
      expect(f.capture.active, true);
      // A new real command can still use the same local recorder.
      f.capture.wake();
      await until(() => peer.sockets.length == 2);
    },
  );
  test(
    'local endpoint sends one manual listen.stop after audio and reuses wire for followup',
    () async {
      final peer = await _Peer.start(automaticHello: true);
      final f = _Fixture(peer, continuous: true);
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      f.capture.wake();
      await until(() => peer.audio.isNotEmpty);
      for (var turn = 1; turn <= 2; turn++) {
        // Model a PTT-like server that cannot reply before an explicit stop.
        for (var i = 0; i < 80; i++) {
          f.capture.feed(0);
        }
        await until(
          () =>
              peer.json
                  .where((m) => m['type'] == 'listen' && m['state'] == 'stop')
                  .length ==
              turn,
        );
        final controls = peer.json.where((m) => m['type'] == 'listen').toList();
        expect(controls.map((m) => m['state']), [
          for (var i = 0; i < turn; i++) ...['start', 'stop'],
        ]);
        expect(
          controls.every(
            (m) => m['mode'] == 'manual' && m['session_id'] == 'wake-fixture',
          ),
          true,
        );
        expect(jsonDecode(peer.messages.last as String)['state'], 'stop');
        expect(peer.sockets, hasLength(1));
        final sent = peer.audio.length;
        f.capture.feed(39);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(peer.audio.length, sent);
        expect(f.controller.phase, VoiceHomePhase.wakeRecognizing);
        peer.sockets.single.add('{"type":"stt","text":"Fixture"}');
        await until(() => f.controller.phase == VoiceHomePhase.wakeProcessing);
        peer.tts('start');
        peer.sockets.single.add(<int>[123]);
        await until(() => f.playback.played == turn);
        peer.tts('stop');
        f.playback.drain.complete(true);
        await until(
          () => f.controller.phase == VoiceHomePhase.awaitingFollowup,
        );
        for (var i = 0; i < 40; i++) {
          f.capture.feed(0);
        }
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(peer.audio.length, sent);
        if (turn == 1) {
          f.playback.drain = Completer<bool>();
          f.capture.wake();
          await until(() => peer.audio.length > sent);
        }
      }
      expect(
        f.markers
            .where((m) => m.event == VoiceWakeDiagEvent.listenStopQueued)
            .map((m) => m.turn),
        [1, 2],
      );
      await f.controller.pauseAndHide();
      await until(() => peer.closed == 1);
      expect(peer.json.where((m) => m['state'] == 'stop'), hasLength(2));
    },
  );

  test('cancel before endpoint cannot submit a partial sentence', () async {
    final peer = await _Peer.start(automaticHello: true);
    final f = _Fixture(peer);
    await f.initialize();
    await f.controller.armWake();
    f.capture.settle();
    f.capture.wake();
    await until(() => peer.audio.isNotEmpty);
    await f.controller.pauseAndHide();
    await until(() => peer.closed == 1);
    expect(peer.json.where((m) => m['state'] == 'stop'), isEmpty);
  });
  for (final lateAck in [false, true]) {
    test(
      'follow-up handshake times out closed; late ack=$lateAck cannot revive capture',
      () async {
        final peer = await _Peer.start(automaticHello: true);
        final ack = Completer<void>();
        final f = _Fixture(
          peer,
          continuous: true,
          beforeFollowup: () => ack.future,
          followupHandshakeLimit: const Duration(milliseconds: 50),
        );
        await f.initialize();
        await f.controller.armWake();
        f.capture.settle();
        f.capture.wake();
        await until(() => peer.audio.isNotEmpty);
        peer.tts('start');
        await until(() => f.controller.phase == VoiceHomePhase.replying);
        peer.tts('stop');
        f.playback.drain.complete(true);
        await until(() => !f.capture.active);
        await until(() => peer.closed == 1);
        final uploaded = peer.audio.length;
        if (lateAck) ack.complete();
        f.capture.wake();
        await Future<void>.delayed(const Duration(milliseconds: 75));
        expect(peer.audio.length, uploaded);
        expect(peer.sockets, hasLength(1));
        expect(f.controller.phase, isNot(VoiceHomePhase.awaitingFollowup));
        expect(f.capture.active, false);
      },
    );
  }

  test(
    'three follow-up turns reuse one session and upload nothing while waiting',
    () async {
      final peer = await _Peer.start(automaticHello: true);
      final f = _Fixture(
        peer,
        continuous: true,
        followupWindow: const Duration(milliseconds: 350),
      );
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      f.capture.wake();
      await until(() => peer.audio.isNotEmpty);
      for (var turn = 0; turn < 3; turn++) {
        f.capture.feed(20);
        peer.sockets.single.add('{"type":"stt","text":"Fixture"}');
        if (turn != 1) peer.tts('start');
        peer.sockets.single.add(<int>[123]);
        await until(() => f.controller.phase == VoiceHomePhase.replying);
        if (turn == 1)
          peer.tts('start'); // Binary reply can precede TTS control.
        peer.sockets.single.add(<int>[124]);
        await until(() => f.playback.played == (turn + 1) * 2);
        peer.tts('stop');
        await Future<void>.delayed(const Duration(milliseconds: 400));
        // Follow-up clock cannot expire before the actual player drain.
        expect(f.controller.phase, VoiceHomePhase.replying);
        expect(peer.closed, 0);
        f.playback.drain.complete(true);
        await until(
          () => f.controller.phase == VoiceHomePhase.awaitingFollowup,
        );
        final uploaded = peer.audio.length;
        for (var i = 0; i < 40; i++) {
          f.capture.feed(0);
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(peer.audio.length, uploaded);
        expect(peer.sockets, hasLength(1));
        if (turn < 2) {
          f.playback.drain = Completer<bool>();
          f.capture.wake();
          await until(() => peer.audio.length > uploaded);
          expect(peer.json.where((m) => m['type'] == 'hello'), hasLength(1));
          final starts =
              peer.json
                  .where((m) => m['type'] == 'listen' && m['state'] == 'start')
                  .toList();
          expect(starts, hasLength(turn + 2));
          expect(starts.every((m) => m['session_id'] == 'wake-fixture'), true);
        }
      }
      await until(() => peer.closed == 1);
      expect(f.controller.phase, VoiceHomePhase.wakeStandby);
      expect(f.capture.opens, 1);
      final packets =
          f.markers
              .where((r) => r.event == VoiceWakeDiagEvent.firstReplyPacket)
              .toList();
      final pcm =
          f.markers
              .where((r) => r.event == VoiceWakeDiagEvent.firstPcmAccepted)
              .toList();
      expect(packets.map((r) => r.turn), [1, 2, 3]);
      expect(pcm.map((r) => r.turn), [1, 2, 3]);
      for (var i = 0; i < 3; i++) {
        expect(pcm[i].scope, packets[i].scope);
        expect(pcm[i].elapsedMs, greaterThanOrEqualTo(packets[i].elapsedMs));
      }
    },
  );
  test(
    'follow-up speech candidate at deadline gets bounded decision grace',
    () async {
      final peer = await _Peer.start(automaticHello: true);
      final f = _Fixture(
        peer,
        continuous: true,
        followupWindow: const Duration(milliseconds: 160),
      );
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      f.capture.wake();
      await until(() => peer.audio.isNotEmpty);
      peer.tts('start');
      await until(() => f.controller.phase == VoiceHomePhase.replying);
      peer.tts('stop');
      f.playback.drain.complete(true);
      await until(() => f.controller.phase == VoiceHomePhase.awaitingFollowup);
      final uploaded = peer.audio.length;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      f.capture.feed(10);
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(peer.closed, 0);
      f.capture.wake();
      await until(() => peer.audio.length > uploaded);
      expect(peer.sockets, hasLength(1));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(peer.closed, 0);
    },
  );
  test(
    'stop during follow-up invalidates the local candidate and socket',
    () async {
      final peer = await _Peer.start(automaticHello: true);
      final f = _Fixture(peer, continuous: true);
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      f.capture.wake();
      await until(() => peer.audio.isNotEmpty);
      peer.tts('start');
      await until(() => f.controller.phase == VoiceHomePhase.replying);
      peer.tts('stop');
      f.playback.drain.complete(true);
      await until(() => f.controller.phase == VoiceHomePhase.awaitingFollowup);
      final uploaded = peer.audio.length;
      await f.controller.pauseAndHide();
      f.capture.wake();
      await until(() => peer.closed == 1);
      expect(peer.audio.length, uploaded);
      expect(f.capture.active, false);
      expect(f.controller.phase, VoiceHomePhase.standby);
    },
  );
  test(
    'late playback tail cancels follow-up acceptance until a new drain',
    () async {
      final peer = await _Peer.start(automaticHello: true);
      final f = _Fixture(peer, continuous: true);
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      f.capture.wake();
      await until(() => peer.audio.isNotEmpty);
      peer.tts('start');
      await until(() => f.controller.phase == VoiceHomePhase.replying);
      peer.tts('stop');
      f.playback.drain.complete(true);
      await until(() => f.controller.phase == VoiceHomePhase.awaitingFollowup);
      f.playback.drain = Completer<bool>();
      peer.sockets.single.add(<int>[127]);
      await until(() => f.controller.phase == VoiceHomePhase.replying);
      final uploaded = peer.audio.length;
      f.capture.wake();
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(peer.audio.length, uploaded);
      f.playback.drain.complete(true);
      await until(() => f.controller.phase == VoiceHomePhase.awaitingFollowup);
    },
  );
  test(
    'touch mode first-command silence retires capture without a socket',
    () async {
      final peer = await _Peer.start();
      final f = _Fixture(
        peer,
        stopOnIdle: true,
        firstSpeechLimit: const Duration(milliseconds: 60),
      );
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      await until(() => f.controller.phase == VoiceHomePhase.standby);
      expect(peer.sockets, isEmpty);
      expect(f.capture.active, false);
    },
  );
  test('recorder startup noise cannot dial or enter the next turn', () async {
    final peer = await _Peer.start(automaticHello: true);
    final f = _Fixture(peer);
    await f.initialize();
    await f.controller.armWake();
    expect(f.controller.phase, VoiceHomePhase.wakeStarting);
    for (var i = 0; i < 19; i++) {
      f.capture.feed(61, fragmented: true);
    }
    expect(f.controller.phase, VoiceHomePhase.wakeStarting);
    f.capture.feed(61, fragmented: true);
    expect(f.controller.phase, VoiceHomePhase.wakeStandby);
    expect(f.detector.evaluated, 0);
    expect(
      f.markers.map((r) => r.event),
      isNot(contains(VoiceWakeDiagEvent.dialStart)),
    );

    f.capture.wake();
    await until(() => peer.audio.length >= 2);
    final sent = peer.audio.expand((packet) => packet);
    expect(sent.first, 1);
    expect(sent, isNot(contains(61)));
  });

  test('short VAD bursts and quiet or DC hangover cannot dial', () async {
    final peer = await _Peer.start();
    final f = _Fixture(peer);
    await f.initialize();
    await f.controller.armWake();
    f.capture.settle();

    for (var cycle = 0; cycle < 20; cycle++) {
      // Five energetic frames are insufficient; the detector says "speech"
      // even on the following zero/constant-level input, emulating hangover.
      for (var i = 0; i < 5; i++) {
        f.capture.feed(10, amplitude: i == 0 ? 30000 : 512);
      }
      for (var i = 0; i < 5; i++) {
        f.capture.feed(10, dc: cycle.isOdd ? 4096 : 0, amplitude: 8);
      }
    }
    expect(f.controller.phase, VoiceHomePhase.wakeStandby);
    expect(
      f.markers.map((r) => r.event),
      isNot(contains(VoiceWakeDiagEvent.dialStart)),
    );
    expect(f.encoded, 0);
    expect(f.playback.acquisitions, 0);
    expect(peer.sockets, isEmpty);

    await f.controller.pauseAndHide();
    f.capture.wake();
    expect(f.capture.active, false);
    expect(f.controller.phase, VoiceHomePhase.standby);
    expect(
      f.markers.map((r) => r.event),
      isNot(contains(VoiceWakeDiagEvent.dialStart)),
    );
  });

  test(
    'background before the recorder settles does not later dial or rearm',
    () async {
      final peer = await _Peer.start();
      final f = _Fixture(peer);
      await f.initialize();
      await f.controller.armWake();
      for (var i = 0; i < 8; i++) {
        f.capture.feed(10);
      }
      expect(f.controller.phase, VoiceHomePhase.wakeStarting);
      await f.controller.setForeground(false);
      f.capture.settle();
      f.capture.wake();
      await f.controller.setForeground(true);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.capture.active, false);
      expect(
        f.markers.map((r) => r.event),
        isNot(contains(VoiceWakeDiagEvent.dialStart)),
      );
    },
  );

  test(
    'hangover on room noise cannot supply a missing direct speech vote',
    () async {
      final peer = await _Peer.start(automaticHello: true);
      final f = _Fixture(peer);
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      for (var attempt = 0; attempt < 2; attempt++) {
        // A short onset plus a WebRTC tail all pass the PCM energy floor.
        for (var i = 0; i < 3; i++) {
          f.capture.feed(10);
        }
        for (var i = 0; i < 4; i++) {
          f.capture.feed(79, amplitude: 48);
        }
        for (var i = 0; i < 12; i++) {
          f.capture.feed(0);
        }
        expect(f.controller.phase, VoiceHomePhase.wakeStandby);
        expect(f.encoded, 0);
        expect(
          f.markers.any((r) => r.event == VoiceWakeDiagEvent.dialStart),
          false,
        );
      }

      // Four direct speech frames can use a short tail, with the earlier
      // unvoiced frame preserved ahead of the server hello.
      for (final mark in [1, 10, 11, 12, 13, 79, 79]) {
        f.capture.feed(mark);
      }
      await until(() => peer.audio.any((frame) => frame.contains(1)));
      expect(peer.sockets, hasLength(1));
    },
  );

  test('recorder that never delivers startup PCM fails closed', () async {
    final peer = await _Peer.start();
    final f = _Fixture(peer);
    await f.initialize();
    await f.controller.armWake();
    expect(f.controller.phase, VoiceHomePhase.wakeStarting);
    await until(() => f.controller.phase == VoiceHomePhase.error);
    expect(f.capture.active, false);
    expect(f.encoded, 0);
    expect(peer.sockets, isEmpty);
    expect(
      f.markers
          .where((r) => r.event == VoiceWakeDiagEvent.failed)
          .single
          .reason,
      VoiceWakeDiagReason.inputLost,
    );
  });

  test(
    'Home wake preserves the onset, fences playback, and rearms the same mic',
    () async {
      final peer = await _Peer.start();
      final f = _Fixture(peer);
      await f.initialize();
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.capture.opens, 0);
      expect(peer.sockets, isEmpty);

      await f.controller.armWake();
      f.capture.settle();
      expect(f.controller.phase, VoiceHomePhase.wakeStandby);
      for (var i = 0; i < 40; i++) {
        f.capture.feed(0);
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(peer.sockets, isEmpty);
      expect(f.encoded, 0);
      expect(f.playback.acquisitions, 0);

      f.capture.wake();
      await until(() => peer.json.isNotEmpty);
      expect(f.controller.phase, VoiceHomePhase.connecting);
      expect(peer.json.map((x) => x['type']), ['hello']);
      expect(f.encoded, 0);
      f.capture.feed(16);
      f.capture.feed(17);
      peer.hello();
      await until(() => peer.audio.length >= 5);
      expect(peer.messages[1], isA<String>());
      expect(jsonDecode(peer.messages[1] as String)['state'], 'start');
      expect(peer.audio.expand((frame) => frame), [
        ...List.filled(5, 0),
        1,
        10,
        11,
        2,
        12,
        13,
        14,
        15,
        16,
        17,
      ]);
      // Boundary between queued packets and newly arriving microphone is ordered.
      f.capture.feed(18);
      f.capture.feed(19);
      f.capture.feed(20);
      await until(() => peer.audio.length >= 6);
      expect(peer.audio.last, [18, 19, 20]);
      peer.sockets.single.add('{"type":"stt","text":"Câu thử"}');
      await until(() => f.controller.caption?.text == 'Câu thử');
      expect(f.saved, isEmpty);

      peer.tts('start');
      await until(() => f.controller.phase == VoiceHomePhase.replying);
      peer.sockets.single.add(<int>[123]);
      await until(() => f.playback.played == 1);
      final count = peer.audio.length;
      for (var i = 0; i < 30; i++) {
        f.capture.feed(25);
      }
      peer.tts('stop');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(f.controller.phase, VoiceHomePhase.replying);
      expect(peer.audio.length, count);
      expect(peer.closed, 0);
      f.playback.drain.complete(true);
      await until(() => f.controller.phase == VoiceHomePhase.wakeStandby);
      await until(() => peer.closed == 1);
      expect(f.controller.caption, isNull);
      expect(f.capture.opens, 1);
      expect(f.capture.active, true);
      expect(f.playback.releases, 1);
      expect(f.detector.resets, 1);
      expect(
        f.markers.map((r) => r.event),
        containsAllInOrder([
          VoiceWakeDiagEvent.armRequested,
          VoiceWakeDiagEvent.recorderReady,
          VoiceWakeDiagEvent.vadAccepted,
          VoiceWakeDiagEvent.dialStart,
          VoiceWakeDiagEvent.socketOpened,
          VoiceWakeDiagEvent.helloAccepted,
          VoiceWakeDiagEvent.listenStartQueued,
          VoiceWakeDiagEvent.sttAccepted,
          VoiceWakeDiagEvent.ttsStart,
          VoiceWakeDiagEvent.ttsStop,
          VoiceWakeDiagEvent.replyDrained,
          VoiceWakeDiagEvent.rearmed,
        ]),
      );
      final logs = f.markers.map((r) => r.toLogLine()).join('\n');
      for (final secretFixture in [
        peer.url,
        'local-fixture',
        'wake-fixture',
        'Câu thử',
      ]) {
        expect(logs, isNot(contains(secretFixture)));
      }
      expect(peer.json.where((m) => m['state'] == 'start').length, 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(peer.sockets.length, 1); // No speech after drain, no redial.

      // Brief sound after TTS is a new candidate, never an old partial vote.
      for (var i = 0; i < 5; i++) {
        f.capture.feed(25);
      }
      for (var i = 0; i < 9; i++) {
        f.capture.feed(0);
      }
      expect(f.controller.phase, VoiceHomePhase.wakeStandby);
      expect(peer.sockets.length, 1);
      f.capture.wake();
      await until(() => peer.sockets.length == 2);
      await f.controller.pauseAndHide();
      await until(() => peer.closed == 2);
      expect(f.capture.active, false);
      expect(f.controller.phase, VoiceHomePhase.standby);
    },
  );

  test(
    'background while opening cancels late mic and does not rearm',
    () async {
      final peer = await _Peer.start();
      final f = _Fixture(peer);
      await f.initialize();
      final gate = f.capture.lateOpen = Completer<void>();
      final opening = f.controller.armWake();
      await until(() => f.capture.opens == 1);
      final pause = f.controller.setForeground(false);
      gate.complete();
      await Future.wait([opening, pause]).timeout(timeout);
      f.capture.wake();
      await f.controller.setForeground(true);
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(f.capture.active, false);
      expect(f.capture.opens, 1);
      expect(peer.sockets, isEmpty);
      expect(
        f.markers
            .where((r) => r.event == VoiceWakeDiagEvent.lifecycle)
            .single
            .reason,
        VoiceWakeDiagReason.background,
      );
      expect(
        f.markers
            .where((r) => r.event == VoiceWakeDiagEvent.stopConfirmed)
            .single
            .reason,
        VoiceWakeDiagReason.lifecycle,
      );
      expect(
        f.markers.where((r) => r.event == VoiceWakeDiagEvent.dialStart),
        isEmpty,
      );
      expect(f.encoded, 0);
      expect(f.controller.phase, VoiceHomePhase.standby);
    },
  );

  test(
    'cancel delayed dial closes late socket without hello, audio or restart',
    () async {
      final peer = await _Peer.start();
      final late = Completer<WebSocketChannel>();
      var dialed = false;
      final f = _Fixture(
        peer,
        opener: (_, _) {
          dialed = true;
          return late.future;
        },
      );
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      f.capture.wake();
      await until(() => dialed);
      final stopping = f.controller.setForeground(false);
      await until(() => !f.capture.active);
      late.complete(IOWebSocketChannel(await WebSocket.connect(peer.url)));
      await stopping.timeout(timeout);
      await until(() => peer.closed == 1);
      f.capture.wake();
      await f.controller.setForeground(true);
      expect(peer.messages, isEmpty);
      expect(f.encoded, 0);
      expect(f.controller.phase, VoiceHomePhase.standby);
    },
  );

  test(
    'late focus must settle and release without sending a stopped candidate',
    () async {
      final peer = await _Peer.start(automaticHello: true);
      final f = _Fixture(peer);
      final late = f.playback.focus = Completer<bool>();
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      f.capture.wake();
      await until(() => f.playback.acquisitions == 1);
      peer.sockets.single.add(<int>[123]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(f.playback.played, 0);
      expect(f.encoded, 0);
      final halt = f.controller.pauseAndHide();
      await until(() => !f.capture.active);
      late.complete(true);
      await halt.timeout(timeout);
      expect(peer.json.map((x) => x['type']), ['hello']);
      expect(f.encoded, 0);
      expect(f.playback.releases, 1);
    },
  );

  test('cold hello deadline drops the candidate and stops the mic', () async {
    final peer = await _Peer.start();
    final f = _Fixture(peer, coldLimit: const Duration(milliseconds: 350));
    await f.initialize();
    await f.controller.armWake();
    f.capture.settle();
    f.capture.wake();
    await until(() => f.controller.phase == VoiceHomePhase.error);
    expect(f.controller.wakeError, true);
    expect(f.capture.active, false);
    expect(f.encoded, 0);
    expect(peer.audio, isEmpty);
  });

  test('bounded handoff overflow before hello sends no audio', () async {
    final peer = await _Peer.start();
    final f = _Fixture(peer);
    await f.initialize();
    await f.controller.armWake();
    f.capture.settle();
    f.capture.wake();
    await until(() => peer.json.isNotEmpty);
    for (var i = 0; i < 300; i++) {
      f.capture.feed(10);
    }
    await until(() => f.controller.phase == VoiceHomePhase.error);
    expect(f.capture.active, false);
    expect(peer.audio, isEmpty);
    expect(f.encoded, 0);
  });

  test('missing TTS completion cannot leave the mic or socket hot', () async {
    final peer = await _Peer.start(automaticHello: true);
    final f = _Fixture(peer, turnLimit: const Duration(milliseconds: 180));
    await f.initialize();
    await f.controller.armWake();
    f.capture.settle();
    f.capture.wake();
    await until(() => f.controller.phase == VoiceHomePhase.listening);
    await until(() => f.controller.phase == VoiceHomePhase.error);
    expect(f.capture.active, false);
    await until(() => peer.closed == 1);
    expect(peer.audio, isNotEmpty);
  });

  test(
    'local end of speech shows processing and does not stream forever',
    () async {
      final peer = await _Peer.start(automaticHello: true);
      final f = _Fixture(peer);
      await f.initialize();
      await f.controller.armWake();
      f.capture.settle();
      f.capture.wake();
      await until(() => f.controller.phase == VoiceHomePhase.listening);
      for (var i = 0; i < 80; i++) {
        f.capture.feed(0);
      }
      await until(() => f.controller.phase == VoiceHomePhase.wakeRecognizing);
      for (var i = 0; i < 20; i++) {
        f.capture.feed(39);
      }
      await until(() => peer.audio.length == 27);
      // Replay was paced; only the original 8 candidate frames plus 75 silent
      // frames are eligible. Later loud speech is not sent as the same turn.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(peer.audio.expand((frame) => frame), isNot(contains(39)));
      expect(f.controller.phase, VoiceHomePhase.wakeRecognizing);
    },
  );

  test(
    'input lost while waiting fails closed with no network activity',
    () async {
      final peer = await _Peer.start();
      final f = _Fixture(peer);
      await f.initialize();
      await f.controller.armWake();
      f.capture.inputLost!();
      await until(() => f.controller.phase == VoiceHomePhase.error);
      expect(f.capture.active, false);
      expect(peer.sockets, isEmpty);
    },
  );
}
