import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/services/android_lock_wake_controller.dart';
import 'package:ai_assistant/services/android_voice_wake_port.dart';
import 'package:ai_assistant/services/voice_wake_diagnostics.dart';
import 'package:ai_assistant/services/xiaozhi_connection_check.dart';
import 'package:ai_assistant/services/xiaozhi_websocket_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

Future<void> until(bool Function() matches) async {
  final t = Stopwatch()..start();
  while (!matches()) {
    if (t.elapsed > const Duration(seconds: 5)) {
      throw StateError('Fixture did not settle');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _Bridge implements LockWakeBridge {
  LockWakeMessage? _receiver;
  final actions = <String>[];
  Completer<void>? held;
  Completer<void>? stopped;
  bool failStop = false;

  @override
  void attach(LockWakeMessage receive) => _receiver = receive;
  @override
  void detach() => _receiver = null;

  void emit(String event, [Object? data]) => _receiver?.call(event, data);
  void pcm(int value) {
    emit('pcm', Uint8List(640)..fillRange(0, 640, value));
  }

  @override
  Future<void> call(String action) async {
    actions.add(action);
    switch (action) {
      case 'hold':
        await held?.future;
      case 'stop':
        await stopped?.future;
        if (failStop)
          throw StateError('Fixture cannot confirm recorder release');
      case 'rearm':
        emit('state', 'armed');
    }
  }
}

class _Vad implements VoiceWakeDetector {
  @override
  VoiceWakeDecision classify(Uint8List pcm) =>
      pcm.first >= 7 ? VoiceWakeDecision.hangover : VoiceWakeDecision.quiet;
  @override
  void close() {}
  @override
  void reset() {}
}

class _Output implements VoiceWakePlayback {
  int played = 0;
  int acquired = 0;
  int released = 0;
  final drain = Completer<bool>();
  @override
  Future<bool> acquire() async {
    acquired++;
    return true;
  }

  @override
  Future<void> release() async => released++;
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
  final messages = <Object>[];
  final sockets = <WebSocket>[];
  int closed = 0;

  String get url => 'ws://127.0.0.1:${server.port}/';
  List<List<int>> get audio => messages.whereType<List<int>>().toList();
  List<Map<String, dynamic>> get controls =>
      messages
          .whereType<String>()
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
  void send(Map<String, String> control) =>
      sockets.last.add(jsonEncode(control));

  static Future<_Peer> bind() async {
    final peer = _Peer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    peer.server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      peer.sockets.add(socket);
      socket.listen((message) {
        peer.messages.add(message as Object);
        if (message is String && jsonDecode(message)['type'] == 'hello') {
          socket.add('{"type":"hello","session_id":"lock-wake-test"}');
        }
      }, onDone: () => peer.closed++);
    });
    addTearDown(() => peer.server.close(force: true));
    return peer;
  }
}

class _Fixture {
  _Fixture(this.peer, {XiaozhiSocketOpener? open}) {
    controller = AndroidLockWakeController(
      bridge: bridge,
      output: output,
      diagnostics: VoiceWakeDiagnostics(VoiceWakeDiagScope.lock, markers.add),
      createTurn: (profile, capture, playback, current) {
        turns++;
        final result = AndroidVoiceWakePort(
          profile,
          capture: capture,
          playback: playback,
          postKeyword: true,
          diagnostics: VoiceWakeDiagnostics(
            VoiceWakeDiagScope.lockTurn,
            markers.add,
          ),
          isForeground: current,
          detector: _Vad.new,
          openSocket: open,
          activity: XiaozhiNetworkActivity(),
          encodeForTest:
              (pcm) => Uint8List.fromList([pcm[0], pcm[640], pcm[1280]]),
        );
        return result;
      },
    );
    addTearDown(() async {
      bridge.failStop = false;
      await controller.stop();
      controller.dispose();
    });
  }

  final _Peer peer;
  final markers = <VoiceWakeDiagRecord>[];
  final bridge = _Bridge();
  final output = _Output();
  late final AndroidLockWakeController controller;
  int turns = 0;
  XiaozhiConfig get profile => XiaozhiConfig(
    id: 'fixture',
    name: 'Fixture',
    websocketUrl: peer.url,
    macAddress: 'synthetic-lock',
    token: '',
  );

  Future<void> arm() async {
    await controller.start(profile);
    bridge.emit('state', 'armed');
  }

  void command() {
    bridge.emit('state', 'cue');
    bridge.emit('state', 'command');
    bridge.emit('keyword');
    // First command PCM can arrive before the Dart audio port's async arm.
    bridge.pcm(0);
    bridge.pcm(7);
    bridge.pcm(8);
    bridge.pcm(9);
    bridge.pcm(10);
    bridge.pcm(11);
  }
}

void main() {
  for (final reason in [
    VoiceWakeDiagReason.inactive,
    VoiceWakeDiagReason.paused,
    VoiceWakeDiagReason.hidden,
    VoiceWakeDiagReason.detached,
  ]) {
    test(
      'foreground-only consent invalidates queued keyword on $reason',
      () async {
        final peer = await _Peer.bind();
        final f = _Fixture(peer);
        f.controller.allowLocked = false;
        await f.arm();
        expect(f.bridge.actions, contains('startForeground'));
        final stop = f.bridge.stopped = Completer<void>();
        f.controller.noteLifecycle(reason);
        f.command();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(f.turns, 0);
        expect(peer.sockets, isEmpty);
        expect(f.bridge.actions, contains('stop'));
        stop.complete();
        await until(() => !f.controller.active);
        f.controller.noteLifecycle(VoiceWakeDiagReason.foreground);
        f.command();
        expect(f.turns, 0);
        expect(peer.sockets, isEmpty);
      },
    );
  }

  test(
    'no pre-keyword audio and no wire for keyword alone; post-cue reply holds native then rearms',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer);
      f.bridge.pcm(255);
      f.bridge.emit('keyword');
      expect(f.turns, 0);
      await f.arm();
      for (var i = 0; i < 30; i++) {
        f.bridge.pcm(255);
      }
      f.bridge.emit('state', 'cue');
      for (var i = 0; i < 12; i++) {
        f.bridge.pcm(255);
      }
      expect(peer.sockets, isEmpty);
      f.bridge.emit('state', 'command');
      f.bridge.emit('keyword');
      f.bridge.emit('keyword'); // No reentry while port arms.
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(peer.sockets, isEmpty);
      expect(f.turns, 1);
      expect(
        f.markers.where((m) => m.event == VoiceWakeDiagEvent.dialStart),
        isEmpty,
      );
      for (final i in [0, 7, 8, 9, 10, 11]) {
        f.bridge.pcm(i);
      }
      await until(() => peer.audio.length == 2);
      expect(peer.controls.map((m) => m['type']), ['hello', 'listen']);
      expect(peer.controls.last['state'], 'start');
      expect(peer.audio, [
        [0, 7, 8],
        [9, 10, 11],
      ]);
      final hold = f.bridge.held = Completer<void>();
      peer.send({'type': 'tts', 'state': 'start'});
      peer.send({
        'type': 'tts',
        'state': 'sentence_start',
        'text': 'Phản hồi giả',
      });
      peer.sockets.last.add(<int>[111]);
      await until(() => f.bridge.actions.contains('hold'));
      expect(f.output.played, 0);
      expect(f.output.acquired, 0);
      hold.complete();
      await until(() => f.output.played == 1);
      expect(f.controller.caption?.text, 'Phản hồi giả');
      for (var i = 0; i < 25; i++) {
        f.bridge.pcm(255);
      }
      peer.send({'type': 'tts', 'state': 'stop'});
      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(peer.audio.length, 2);
      expect(f.bridge.actions.where((s) => s == 'rearm'), isEmpty);
      f.output.drain.complete(true);
      await until(() => peer.closed == 1 && f.bridge.actions.contains('rearm'));
      expect(f.output.released, 1);
      expect(f.controller.status, contains('chờ Hey Robot'));
      expect(f.controller.caption, isNull);
      expect(peer.controls.where((m) => m['state'] == 'start').length, 1);
      expect(
        f.markers.map((m) => m.event),
        containsAllInOrder([
          VoiceWakeDiagEvent.cueStarted,
          VoiceWakeDiagEvent.commandOpened,
          VoiceWakeDiagEvent.keywordAccepted,
          VoiceWakeDiagEvent.vadAccepted,
          VoiceWakeDiagEvent.dialStart,
          VoiceWakeDiagEvent.socketOpened,
          VoiceWakeDiagEvent.helloAccepted,
          VoiceWakeDiagEvent.listenStartQueued,
          VoiceWakeDiagEvent.ttsStart,
          VoiceWakeDiagEvent.holdConfirmed,
          VoiceWakeDiagEvent.ttsStop,
          VoiceWakeDiagEvent.replyDrained,
          VoiceWakeDiagEvent.commandRetired,
          VoiceWakeDiagEvent.rearmed,
        ]),
      );
      final lines = f.markers.map((m) => m.toLogLine()).join('\n');
      for (final privateFixture in [
        'synthetic-lock',
        peer.url,
        'lock-wake-test',
        'Phản hồi giả',
      ]) {
        expect(lines, isNot(contains(privateFixture)));
      }
    },
  );

  test(
    'notification STOP invalidates an in-flight dial and waits recorder ACK',
    () async {
      final peer = await _Peer.bind();
      var dialing = false;
      final pending = Completer<WebSocketChannel>();
      final f = _Fixture(
        peer,
        open: (_, __) {
          dialing = true;
          return pending.future;
        },
      );
      await f.arm();
      f.command();
      await until(() => dialing);
      final stopped = f.bridge.stopped = Completer<void>();
      f.controller.noteLifecycle(VoiceWakeDiagReason.paused);
      f.bridge.emit('state', 'stopping');
      expect(f.controller.active, true);
      expect(f.controller.status, contains('tắt mic'));
      pending.complete(IOWebSocketChannel(await WebSocket.connect(peer.url)));
      await until(() => peer.closed == 1);
      expect(peer.messages, isEmpty);
      expect(f.controller.active, true);
      expect(
        f.markers.where((m) => m.event == VoiceWakeDiagEvent.stopConfirmed),
        isEmpty,
      );
      stopped.complete();
      await until(() => !f.controller.active);
      expect(
        f.markers
            .firstWhere((m) => m.event == VoiceWakeDiagEvent.lifecycle)
            .reason,
        VoiceWakeDiagReason.paused,
      );
      expect(
        f.markers
            .firstWhere((m) => m.event == VoiceWakeDiagEvent.stopConfirmed)
            .reason,
        VoiceWakeDiagReason.nativeStopping,
      );
      f.bridge.emit('state', 'armed');
      f.bridge.emit('keyword');
      f.bridge.pcm(255);
      expect(f.turns, 1);
      expect(f.bridge.actions.where((s) => s == 'start').length, 1);
      expect(f.bridge.actions.where((s) => s == 'rearm'), isEmpty);
    },
  );

  test('cue without command expires locally, rearms and never dials', () async {
    final peer = await _Peer.bind();
    final f = _Fixture(peer);
    await f.arm();
    f.bridge.emit('state', 'command');
    f.bridge.emit('keyword');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    for (var i = 0; i < 15; i++) {
      f.bridge.pcm(0);
    }
    f.bridge.emit('commandExpired');
    await until(() => f.bridge.actions.contains('rearm'));
    expect(peer.sockets, isEmpty);
    expect(f.controller.active, true);
    expect(f.controller.status, contains('chờ Hey Robot'));
    final summary = f.markers.singleWhere(
      (m) => m.event == VoiceWakeDiagEvent.postCueSummary,
    );
    expect(summary.frames, 15);
    expect(summary.bytes, 9600);
    expect(
      f.markers.where((m) => m.event == VoiceWakeDiagEvent.dialStart),
      isEmpty,
    );
  });

  test('ambiguous native stop prevents rearm or a new consent start', () async {
    final peer = await _Peer.bind();
    final f = _Fixture(peer);
    await f.arm();
    f.bridge.failStop = true;
    await expectLater(f.controller.stop(), throwsStateError);
    expect(f.controller.active, true);
    expect(f.controller.status, contains('Chưa xác nhận'));
    await f.controller.start(f.profile);
    expect(f.bridge.actions.where((s) => s == 'start').length, 1);
    f.bridge.failStop = false;
    await f.controller.stop();
    expect(f.controller.active, false);
    expect(peer.sockets, isEmpty);
  });

  test(
    'initialization refuses legacy handoff when orphaned native stop fails',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer);
      f.bridge.failStop = true;
      await f.controller.clearOrphanedService();
      expect(f.controller.active, true);
      expect(f.controller.status, contains('Chưa xác nhận'));
      expect(f.bridge.actions, ['stop']);
      expect(f.turns, 0);
    },
  );
}
