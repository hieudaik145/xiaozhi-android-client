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

  void feed(int mark) {
    final frame = Uint8List(640)..fillRange(0, 640, mark);
    pcm?.call(frame);
  }

  void wake() {
    feed(1); // Audible onset intentionally missed by fixture detector.
    feed(10);
    feed(11);
    feed(12);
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
  @override
  bool accepts(Uint8List data) => data.first >= 10;
  @override
  void reset() => resets++;
  @override
  void close() => closes++;
}

class _Playback implements VoiceWakePlayback {
  int acquisitions = 0;
  int releases = 0;
  int played = 0;
  final drain = Completer<bool>();
  Completer<bool>? focus;
  @override
  Future<bool> acquire() async {
    acquisitions++;
    return focus?.future ?? true;
  }

  @override
  Future<void> release() async => releases++;
  @override
  Future<void> play(Uint8List packet) async => played++;
  @override
  Future<void> stop() async {}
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
  }) {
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
            diagnostics: VoiceWakeDiagnostics(
              VoiceWakeDiagScope.foreground,
              markers.add,
            ),
            detector: () => detector,
            activity: XiaozhiNetworkActivity(),
            openSocket: opener,
            isForeground: () => true,
            coldLimit: coldLimit,
            turnLimit: turnLimit,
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
  final Duration coldLimit;
  final Duration turnLimit;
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
      f.capture.feed(13);
      f.capture.feed(14);
      peer.hello();
      await until(() => peer.audio.length >= 3);
      expect(peer.messages[1], isA<String>());
      expect(jsonDecode(peer.messages[1] as String)['state'], 'start');
      expect(peer.audio.expand((frame) => frame), [
        0,
        0,
        0,
        0,
        1,
        10,
        11,
        12,
        13,
      ]);
      // Boundary between queued packets and newly arriving microphone is ordered.
      f.capture.feed(15);
      f.capture.feed(16);
      await until(() => peer.audio.length >= 4);
      expect(peer.audio.last, [14, 15, 16]);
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
      f.capture.wake();
      await until(() => f.controller.phase == VoiceHomePhase.listening);
      for (var i = 0; i < 80; i++) {
        f.capture.feed(0);
      }
      await until(() => f.controller.phase == VoiceHomePhase.wakeProcessing);
      for (var i = 0; i < 20; i++) {
        f.capture.feed(39);
      }
      await until(() => peer.audio.length == 26);
      // Replay was paced; only the original 4 candidate frames plus 75 silent
      // frames are eligible. Later loud speech is not sent as the same turn.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(peer.audio.expand((frame) => frame), isNot(contains(39)));
      expect(f.controller.phase, VoiceHomePhase.wakeProcessing);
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
