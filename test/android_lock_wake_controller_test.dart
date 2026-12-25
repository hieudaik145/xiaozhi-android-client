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
  bool failBargeHold = false;
  Completer<void>? manualAck;
  bool manualEvent = true;
  int? manualRequest;

  @override
  void attach(LockWakeMessage receive) => _receiver = receive;
  @override
  void detach() => _receiver = null;

  void emit(String event, [Object? data]) => _receiver?.call(event, data);
  void pcm(int value, {bool dcOnly = false, bool barge = false}) {
    final frame = Uint8List(640);
    if (dcOnly) {
      frame.fillRange(0, 640, value);
    } else if (value != 0) {
      final samples = ByteData.sublistView(frame);
      samples.setInt16(0, value, Endian.little);
      for (var i = 1; i < 320; i++) {
        samples.setInt16(i * 2, i.isOdd ? 512 : -512, Endian.little);
      }
    }
    emit(barge ? 'bargePcm' : 'pcm', frame);
  }

  @override
  Future<void> call(String action, [Object? arguments]) async {
    actions.add(action);
    switch (action) {
      case 'manualCommand':
        manualRequest = arguments as int;
        if (manualEvent) {
          emit('state', 'command');
          emit('manualCommand', manualRequest);
        }
        await manualAck?.future;
      case 'holdBargeIn':
        if (failBargeHold) throw StateError('No AEC');
        await held?.future;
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
      pcm.first == 79
          ? VoiceWakeDecision.hangover
          : pcm.first >= 7
          ? VoiceWakeDecision.speech
          : VoiceWakeDecision.quiet;
  @override
  void close() {}
  @override
  void reset() {}
}

class _Verifier implements VoiceWakeBargeVerifier {
  bool ready = true;
  int calls = 0;
  final answers = <Completer<bool>>[];
  final firstFrames = <int>[];
  @override
  Future<bool> prepare() async => ready;
  @override
  Future<bool> verify(Uint8List pcm) {
    calls++;
    firstFrames.addAll([for (var n = 0; n < pcm.length; n += 640) pcm[n]]);
    final future = Completer<bool>();
    answers.add(future);
    return future.future;
  }
}

class _Output implements VoiceWakePlayback, VoiceWakeDuckPlayback {
  final ducks = <bool>[];
  bool allowDuck = true;
  @override
  Future<bool> setBargeDuck(bool enabled) async {
    ducks.add(enabled);
    return !enabled || allowDuck;
  }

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
  _Fixture(
    this.peer, {
    XiaozhiSocketOpener? open,
    bool voiceBargeIn = false,
    bool bargeProbeOnly = false,
    bool playbackBargeOnly = false,
    VoiceWakeBargeVerifier? bargeVerifier,
  }) {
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
          voiceBargeIn: voiceBargeIn,
          bargeProbeOnly: bargeProbeOnly,
          playbackBargeOnly: playbackBargeOnly,
          bargeVerifier: bargeVerifier,
          beforeFollowup: () async {
            await (playback as VoiceWakeInterruptPlayback).prepareForFollowup();
            await bridge.call('followup15');
          },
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
    controller.voiceBargeIn = voiceBargeIn;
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
    // Initial bridge buffer is bounded; subsequent frames arrive only once
    // the asynchronous post-cue port has had a chance to attach.
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 15), () {
        for (var n = 12; n <= 18; n++) {
          bridge.pcm(n);
        }
      }),
    );
  }
}

void main() {
  Future<int> replying(_Peer peer, _Fixture f) async {
    await f.arm();
    f.command();
    await until(() => peer.audio.isNotEmpty);
    for (var i = 0; i < 80; i++) {
      f.bridge.pcm(0);
    }
    await until(
      () => peer.controls.where((m) => m['state'] == 'stop').length == 1,
    );
    peer.send({'type': 'stt', 'text': 'old'});
    // Speaking-like input while thinking must not nominate a candidate.
    for (var i = 90; i < 108; i++) {
      f.bridge.pcm(i);
    }
    expect(
      f.markers.where((m) => m.event == VoiceWakeDiagEvent.bargeCandidate),
      isEmpty,
    );
    peer.send({'type': 'tts', 'state': 'start'});
    peer.sockets.single.add(<int>[1, 2, 3]);
    await until(() => f.output.played == 1);
    return peer.audio.length;
  }

  void candidate(_Fixture f, {bool short = false}) {
    for (var i = 0; i < 10; i++) {
      f.bridge.pcm(0, barge: true);
    }
    for (var i = 0; i < 85; i++) {
      f.bridge.pcm(short && i >= 15 ? 0 : 40, barge: true);
    }
  }

  Iterable<Map<String, dynamic>> aborts(_Peer peer) =>
      peer.controls.where((m) => m['type'] == 'abort');

  test(
    'B49 long sustained noise rejected, ducks once, no abort nor upload',
    () async {
      final peer = await _Peer.bind();
      final verifier = _Verifier();
      final f = _Fixture(
        peer,
        voiceBargeIn: true,
        playbackBargeOnly: true,
        bargeVerifier: verifier,
      );
      final sent = await replying(peer, f);
      candidate(f);
      await until(() => verifier.calls == 1);
      expect(f.output.ducks, [true]);
      expect(aborts(peer), isEmpty);
      verifier.answers.single.complete(false);
      await until(() => f.output.ducks.length == 2);
      expect(f.output.ducks, [true, false]);
      for (var i = 0; i < 200; i++) {
        f.bridge.pcm(50, barge: true);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(verifier.calls, 1);
      expect(aborts(peer), isEmpty);
      expect(peer.audio.length, sent);
      peer.sockets.single.add(<int>[4, 5, 6]);
      await until(() => f.output.played == 2);
    },
  );

  test(
    'B49 short offline-confirmed correction retains onset, same wire no extra speech',
    () async {
      final peer = await _Peer.bind();
      final verifier = _Verifier();
      final f = _Fixture(
        peer,
        voiceBargeIn: true,
        playbackBargeOnly: true,
        bargeVerifier: verifier,
      );
      final sent = await replying(peer, f);
      candidate(f, short: true);
      await until(() => verifier.calls == 1);
      expect(verifier.firstFrames, contains(40));
      expect(aborts(peer), isEmpty);
      expect(peer.audio.length, sent);
      verifier.answers.single.complete(true);
      await until(
        () =>
            aborts(peer).length == 1 && f.bridge.actions.contains('followup15'),
      );
      await until(() => peer.audio.length > sent);
      expect(f.output.ducks, [true, false]);
      for (var i = 0; i < 80; i++) {
        f.bridge.pcm(0);
      }
      await until(
        () => peer.controls.where((m) => m['state'] == 'stop').length == 2,
      );
      expect(peer.sockets, hasLength(1));
      expect(peer.audio.skip(sent).expand((p) => p), contains(40));
      expect(
        f.markers.any(
          (m) => m.event == VoiceWakeDiagEvent.bargeLexicalAccepted,
        ),
        isTrue,
      );
    },
  );

  for (final reason in ['aec_loss', 'timeout', 'tap', 'drain', 'stop']) {
    test('B49 stale verifier result cannot abort after $reason', () async {
      final peer = await _Peer.bind();
      final verifier = _Verifier();
      final f = _Fixture(
        peer,
        voiceBargeIn: true,
        playbackBargeOnly: true,
        bargeVerifier: verifier,
      );
      await replying(peer, f);
      candidate(f);
      await until(() => verifier.calls == 1);
      expect(aborts(peer), isEmpty);
      if (reason == 'aec_loss') {
        f.bridge.emit('bargeUnavailable');
      } else if (reason == 'tap') {
        await f.controller.interruptReply();
      } else if (reason == 'drain') {
        peer.send({'type': 'tts', 'state': 'stop'});
        f.output.drain.complete(true);
      } else if (reason == 'stop') {
        await f.controller.stop();
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 1900));
      }
      await until(() => f.output.ducks.contains(false));
      verifier.answers.single.complete(true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(aborts(peer), hasLength(reason == 'tap' ? 1 : 0));
      expect(
        f.markers.where(
          (m) => m.event == VoiceWakeDiagEvent.bargeLexicalAccepted,
        ),
        isEmpty,
      );
    });
  }

  test('B49 verifier unavailable is fail closed, tap still works', () async {
    final peer = await _Peer.bind();
    final verifier = _Verifier()..ready = false;
    final f = _Fixture(
      peer,
      voiceBargeIn: true,
      playbackBargeOnly: true,
      bargeVerifier: verifier,
    );
    await replying(peer, f);
    candidate(f);
    expect(verifier.calls, 0);
    expect(f.output.ducks, isEmpty);
    expect(aborts(peer), isEmpty);
    await f.controller.interruptReply();
    await until(() => aborts(peer).length == 1);
  });

  test('B49 duck refused is fail closed', () async {
    final peer = await _Peer.bind();
    final verifier = _Verifier();
    final f = _Fixture(
      peer,
      voiceBargeIn: true,
      playbackBargeOnly: true,
      bargeVerifier: verifier,
    );
    f.output.allowDuck = false;
    await replying(peer, f);
    candidate(f);
    await until(() => f.output.ducks.length == 2);
    expect(verifier.calls, 0);
    expect(aborts(peer), isEmpty);
  });

  test(
    'manual-on-armed starts one command and stops instead of rearming',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer);
      await f.controller.start(f.profile, manualOnArmed: true);
      f.bridge.emit('state', 'armed');
      await until(() => f.turns == 1);
      f.bridge.emit('state', 'armed');
      expect(f.bridge.actions.where((a) => a == 'manualCommand'), hasLength(1));
      expect(f.turns, 1);
      expect(peer.sockets, isEmpty);
      f.bridge.emit('commandExpired');
      await until(() => !f.controller.active);
      expect(f.bridge.actions, isNot(contains('rearm')));
      expect(f.bridge.actions, contains('stop'));
    },
  );

  test(
    'communication probe logs candidate without cutting or uploading',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer, voiceBargeIn: true, bargeProbeOnly: true);
      await f.arm();
      f.command();
      await until(() => peer.audio.isNotEmpty);
      for (var i = 0; i < 80; i++) {
        f.bridge.pcm(0);
      }
      await until(
        () => peer.controls.where((m) => m['state'] == 'stop').length == 1,
      );
      peer.send({'type': 'stt', 'text': 'old'});
      peer.send({'type': 'tts', 'state': 'start'});
      peer.sockets.single.add(<int>[1, 2, 3]);
      await until(() => f.output.played == 1);
      final sent = peer.audio.length;
      for (var i = 40; i < 94; i++) {
        f.bridge.pcm(i, barge: true);
      }
      await until(
        () =>
            f.markers.any((m) => m.event == VoiceWakeDiagEvent.bargeCandidate),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(peer.controls.where((m) => m['type'] == 'abort'), isEmpty);
      expect(
        f.markers.any(
          (m) =>
              m.event == VoiceWakeDiagEvent.bargeProbeFrames &&
              (m.frames ?? 0) >= 50,
        ),
        isTrue,
      );
      expect(peer.audio.length, sent);
      expect(f.bridge.actions, isNot(contains('followup15')));
      peer.sockets.single.add(<int>[4, 5, 6]);
      await until(() => f.output.played == 2);
      await f.controller.interruptReply();
      await until(
        () => peer.controls.where((m) => m['type'] == 'abort').length == 1,
      );
      expect(peer.audio.length, sent);
    },
  );

  test(
    'AEC loss during an overlap candidate discards it before the next utterance',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer, voiceBargeIn: true);
      await f.arm();
      f.command();
      await until(() => peer.audio.isNotEmpty);
      for (var i = 0; i < 80; i++) {
        f.bridge.pcm(0);
      }
      await until(
        () => peer.controls.where((m) => m['state'] == 'stop').length == 1,
      );
      peer.send({'type': 'stt', 'text': 'old'});
      peer.send({'type': 'tts', 'state': 'start'});
      peer.sockets.single.add(<int>[1, 2, 3]);
      await until(() => f.output.played == 1);
      final sent = peer.audio.length;
      for (var i = 40; i < 54; i++) {
        f.bridge.pcm(i, barge: true);
      }
      f.bridge.emit('bargeUnavailable');
      await until(() => f.bridge.actions.contains('followup15'));
      for (var i = 60; i < 75; i++) {
        f.bridge.pcm(i);
      }
      await until(() => peer.audio.length > sent);
      for (var i = 0; i < 80; i++) {
        f.bridge.pcm(0);
      }
      await until(
        () => peer.controls.where((m) => m['state'] == 'stop').length == 2,
      );
      expect(
        peer.audio.skip(sent).expand((p) => p).any((v) => v >= 40 && v < 54),
        isFalse,
      );
    },
  );

  for (final acousticAck in [false, true]) {
    test(
      'experimental voice barge-in AEC ack=$acousticAck gates overlap and waits for fresh speech',
      () async {
        final peer = await _Peer.bind();
        final f = _Fixture(peer, voiceBargeIn: true);
        f.bridge.failBargeHold = !acousticAck;
        await f.arm();
        f.command();
        await until(() => peer.audio.isNotEmpty);
        for (var i = 0; i < 80; i++) {
          f.bridge.pcm(0);
        }
        await until(
          () => peer.controls.where((m) => m['state'] == 'stop').length == 1,
        );
        peer.send({'type': 'stt', 'text': 'old'});
        peer.send({'type': 'tts', 'state': 'start'});
        peer.sockets.single.add(<int>[1, 2, 3]);
        await until(() => f.output.played == 1);
        final sent = peer.audio.length;
        expect(f.bridge.actions.contains('holdBargeIn'), isTrue);
        // Hangover, silence, and DC alone must not trigger.
        for (var i = 0; i < 20; i++) {
          f.bridge.pcm(79, barge: true);
        }
        for (var i = 0; i < 20; i++) {
          f.bridge.pcm(9, barge: true, dcOnly: true);
        }
        expect(peer.controls.where((m) => m['type'] == 'abort'), isEmpty);
        for (var i = 40; i < 54; i++) {
          f.bridge.pcm(i, barge: true);
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(peer.audio.length, sent);
        if (!acousticAck) {
          expect(peer.controls.where((m) => m['type'] == 'abort'), isEmpty);
          expect(f.bridge.actions.contains('hold'), isTrue);
          return;
        }
        await until(() => f.bridge.actions.contains('followup15'));
        await until(
          () => peer.controls.where((m) => m['type'] == 'abort').length == 1,
        );
        expect(peer.audio.length, sent);
        // AEC-confirmed overlap itself never uploads; ongoing local speech
        // after the acoustic fence confirms it and preserves the onset.
        for (var i = 60; i < 75; i++) {
          f.bridge.pcm(i);
        }
        await until(() => peer.audio.length > sent);
        for (var i = 0; i < 80; i++) {
          f.bridge.pcm(0);
        }
        await until(
          () => peer.controls.where((m) => m['state'] == 'stop').length == 2,
        );
        expect(peer.sockets, hasLength(1));
        final corrected = peer.audio.skip(sent).expand((p) => p).toList();
        expect(corrected.any((v) => v >= 40 && v < 54), isTrue);
        expect(corrected.any((v) => v >= 60 && v < 75), isTrue);
      },
    );
  }
  test(
    'experimental voice candidate with no continued speech never uploads old overlap',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer, voiceBargeIn: true);
      await f.arm();
      f.command();
      await until(() => peer.audio.isNotEmpty);
      for (var i = 0; i < 80; i++) {
        f.bridge.pcm(0);
      }
      await until(
        () => peer.controls.where((m) => m['state'] == 'stop').length == 1,
      );
      peer.send({'type': 'stt', 'text': 'old'});
      peer.send({'type': 'tts', 'state': 'start'});
      peer.sockets.single.add(<int>[1, 2, 3]);
      await until(() => f.output.played == 1);
      final sent = peer.audio.length;
      for (var i = 40; i < 54; i++) {
        f.bridge.pcm(i, barge: true);
      }
      await until(() => f.bridge.actions.contains('followup15'));
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      expect(peer.audio.length, sent);
      for (var i = 60; i < 75; i++) {
        f.bridge.pcm(i);
      }
      await until(() => peer.audio.length > sent);
      for (var i = 0; i < 80; i++) {
        f.bridge.pcm(0);
      }
      await until(
        () => peer.controls.where((m) => m['state'] == 'stop').length == 2,
      );
      expect(
        peer.audio.skip(sent).expand((p) => p).any((v) => v >= 40 && v < 54),
        isFalse,
      );
    },
  );
  test('experimental voice while thinking needs no playback or AEC', () async {
    final peer = await _Peer.bind();
    final f = _Fixture(peer, voiceBargeIn: true);
    await f.arm();
    f.command();
    await until(() => peer.audio.isNotEmpty);
    for (var i = 0; i < 80; i++) {
      f.bridge.pcm(0);
    }
    await until(
      () => peer.controls.where((m) => m['state'] == 'stop').length == 1,
    );
    peer.send({'type': 'stt', 'text': 'old'});
    final sent = peer.audio.length;
    for (var i = 40; i < 54; i++) {
      f.bridge.pcm(i);
    }
    await until(() => f.bridge.actions.contains('followup15'));
    expect(peer.audio.length, sent);
    expect(f.output.played, 0);
    expect(peer.controls.where((m) => m['type'] == 'abort'), hasLength(1));
  });

  for (final speaking in [false, true]) {
    test(
      'lock-service interrupt speaking=$speaking returns native mic to followup',
      () async {
        final peer = await _Peer.bind();
        final f = _Fixture(peer);
        await f.arm();
        f.command();
        await until(() => peer.audio.isNotEmpty);
        for (var i = 0; i < 80; i++) {
          f.bridge.pcm(0);
        }
        await until(
          () => peer.controls.where((m) => m['state'] == 'stop').length == 1,
        );
        peer.send({'type': 'stt', 'text': 'old'});
        await until(() => f.controller.canInterrupt);
        if (speaking) {
          peer.send({'type': 'tts', 'state': 'start'});
          peer.sockets.single.add(<int>[1, 2, 3]);
          await until(() => f.output.played == 1);
        }
        await f.controller.interruptReply();
        await until(() => f.bridge.actions.contains('followup15'));
        expect(f.bridge.actions.where((a) => a == 'hold'), hasLength(1));
        expect(f.controller.status, 'Mời bạn nói tiếp');
        expect(peer.controls.where((c) => c['type'] == 'abort'), hasLength(1));
        final sent = peer.audio.length;
        for (var i = 0; i < 20; i++) {
          f.bridge.pcm(0);
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(peer.audio.length, sent);
        for (var i = 10; i < 25; i++) {
          f.bridge.pcm(i);
        }
        await until(() => peer.audio.length > sent);
        for (var i = 0; i < 80; i++) {
          f.bridge.pcm(0);
        }
        await until(
          () => peer.controls.where((m) => m['state'] == 'stop').length == 2,
        );
        peer.send({'type': 'stt', 'text': 'correct'});
        peer.send({'type': 'tts', 'state': 'start'});
        peer.sockets.single.add(<int>[1, 2, 3]);
        await until(() => f.output.played == (speaking ? 2 : 1));
        expect(peer.sockets, hasLength(1));
        expect(f.turns, 1);
      },
    );
  }

  test(
    'post-cue hangover and DC never open a wire; fresh speech still does',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer);
      await f.arm();
      f.bridge.emit('state', 'command');
      f.bridge.emit('keyword');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      for (var i = 0; i < 12; i++) {
        f.bridge.pcm(79); // AC present but only VAD hangover.
      }
      for (var i = 0; i < 12; i++) {
        f.bridge.pcm(9, dcOnly: true); // Direct vote with no usable AC signal.
      }
      // b34 false wake was a brief direct-voiced transient (~80 ms).
      for (var i = 0; i < 4; i++) {
        f.bridge.pcm(10);
      }
      for (var i = 0; i < 20; i++) {
        f.bridge.pcm(0);
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(peer.sockets, isEmpty);
      expect(
        f.markers.where((m) => m.event == VoiceWakeDiagEvent.dialStart),
        isEmpty,
      );
      // No sentence: native command timeout returns to keyword standby.
      f.bridge.emit('commandExpired');
      await until(() => f.bridge.actions.contains('rearm'));
      expect(peer.sockets, isEmpty);
      f.command();
      await until(() => peer.audio.isNotEmpty);
      expect(peer.sockets, hasLength(1));
      expect(
        f.markers.where((m) => m.event == VoiceWakeDiagEvent.vadAccepted),
        hasLength(1),
      );
    },
  );
  test(
    'post-keyword command drains then signals one upstream endpoint',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer);
      await f.arm();
      f.command();
      await until(() => peer.audio.isNotEmpty);
      for (var i = 0; i < 80; i++) {
        f.bridge.pcm(0);
      }
      await until(() => peer.controls.any((m) => m['state'] == 'stop'));
      final listen = peer.controls.where((m) => m['type'] == 'listen').toList();
      expect(listen.map((m) => m['state']), ['start', 'stop']);
      expect(listen.every((m) => m['mode'] == 'manual'), true);
      expect(jsonDecode(peer.messages.last as String)['state'], 'stop');
      peer.send({'type': 'stt', 'text': 'Fixture'});
      peer.send({'type': 'tts', 'state': 'start'});
      peer.sockets.single.add(<int>[111]);
      await until(() => f.output.played == 1);
      peer.send({'type': 'tts', 'state': 'stop'});
      f.output.drain.complete(true);
      await until(() => peer.closed == 1 && f.bridge.actions.contains('rearm'));
      expect(peer.controls.where((m) => m['state'] == 'stop'), hasLength(1));
      expect(
        f.markers.where((m) => m.event == VoiceWakeDiagEvent.listenStopQueued),
        hasLength(1),
      );
    },
  );
  test(
    'missing manual ownership event times out closed and rejects late event',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer);
      await f.arm();
      f.bridge.manualEvent = false;
      await f.controller.startManual();
      expect(f.controller.active, false);
      expect(f.turns, 0);
      f.bridge.emit('state', 'command');
      f.bridge.emit('manualCommand', f.bridge.manualRequest);
      f.bridge.pcm(9);
      expect(f.turns, 0);
      expect(peer.sockets, isEmpty);
    },
  );

  test(
    'armed manual bypass owns one turn and sends nothing before VAD',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer);
      await f.arm();
      expect(f.controller.canStartManual, true);
      await f.controller.startManual();
      expect(f.turns, 1);
      expect(peer.sockets, isEmpty);
      expect(f.controller.status, isNot(contains('tiếng báo')));
      expect(f.controller.canStartManual, false);
      await f.controller
          .startManual(); // duplicate tap must not call native again.
      f.bridge.emit('keyword');
      f.bridge.emit('manualCommand', f.bridge.manualRequest);
      expect(f.turns, 1);
      expect(f.bridge.actions.where((a) => a == 'manualCommand'), hasLength(1));
      for (var i = 0; i < 30; i++) {
        f.bridge.pcm(0);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(peer.sockets, isEmpty);
      for (var n = 7; n <= 18; n++) {
        f.bridge.pcm(n);
      }
      await until(() => peer.audio.isNotEmpty);
      expect(peer.sockets, hasLength(1));
      expect(f.controller.status, isNot(contains('tiếng báo')));
      expect(
        f.markers.where((m) => m.event == VoiceWakeDiagEvent.keywordAccepted),
        isEmpty,
      );
    },
  );
  test(
    'ACK before manual ownership event is bounded and does not claim readiness',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer);
      await f.arm();
      f.bridge.manualEvent = false;
      final pending = f.controller.startManual();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(f.turns, 0);
      expect(f.controller.status, contains('Đang mở'));
      f.bridge.emit('state', 'command');
      f.bridge.emit('manualCommand', f.bridge.manualRequest);
      await pending;
      expect(f.turns, 1);
    },
  );
  test('keyword wins pending manual race with exactly one owner', () async {
    final peer = await _Peer.bind();
    final f = _Fixture(peer);
    await f.arm();
    f.bridge.manualEvent = false;
    f.bridge.manualAck = Completer<void>();
    final pending = f.controller.startManual();
    f.command();
    f.bridge.manualAck!.completeError(StateError('native busy'));
    await pending;
    await until(() => peer.audio.isNotEmpty);
    expect(f.turns, 1);
    expect(peer.sockets, hasLength(1));
    f.bridge.emit('manualCommand', f.bridge.manualRequest);
    expect(f.turns, 1);
  });
  test('stop rejects late manual event and same request after rearm', () async {
    final peer = await _Peer.bind();
    final f = _Fixture(peer);
    await f.arm();
    f.bridge.manualEvent = false;
    f.bridge.manualAck = Completer<void>();
    final pending = f.controller.startManual();
    final request = f.bridge.manualRequest;
    await f.controller.stop();
    f.bridge.manualAck!.complete();
    await pending;
    await f.arm();
    f.bridge.emit('manualCommand', request);
    f.bridge.pcm(9);
    expect(f.turns, 0);
    expect(peer.sockets, isEmpty);
    expect(f.controller.canStartManual, true);
  });
  test(
    'pending manual loses foreground even when lock keyword is permitted',
    () async {
      final peer = await _Peer.bind();
      final f = _Fixture(peer);
      await f.arm();
      f.controller.allowLocked = true;
      f.bridge.manualEvent = false;
      f.bridge.manualAck = Completer<void>();
      final pending = f.controller.startManual();
      f.controller.noteLifecycle(VoiceWakeDiagReason.inactive);
      f.bridge.emit('state', 'command');
      f.bridge.emit('manualCommand', f.bridge.manualRequest);
      f.bridge.manualAck!.complete();
      await pending;
      await until(() => !f.controller.active);
      expect(f.turns, 0);
      expect(peer.sockets, isEmpty);
    },
  );
  test('manual cannot start during cue or output transition', () async {
    final peer = await _Peer.bind();
    final f = _Fixture(peer);
    await f.arm();
    for (final phase in ['cue', 'command', 'held', 'stopping']) {
      f.bridge.emit('state', phase);
      await f.controller.startManual();
    }
    expect(f.bridge.actions, isNot(contains('manualCommand')));
    expect(f.turns, 0);
    expect(peer.sockets, isEmpty);
  });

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
      f.bridge.pcm(0);
      for (var i = 7; i <= 18; i++) {
        f.bridge.pcm(i);
      }
      await until(() => peer.audio.length == 4);
      expect(peer.controls.map((m) => m['type']), ['hello', 'listen']);
      expect(peer.controls.last['state'], 'start');
      expect(peer.audio, [
        [0, 7, 8],
        [9, 10, 11],
        [12, 13, 14],
        [15, 16, 17],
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
      // Strong speech-like PCM and stale experimental callbacks must not
      // terminate the robot's answer while the held mic is playing.
      for (var i = 0; i < 25; i++) {
        f.bridge.pcm(255);
        f.bridge.emit('bargePcm', Uint8List(640)..fillRange(0, 640, 255));
      }
      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(peer.controls.where((m) => m['type'] == 'abort'), isEmpty);
      expect(peer.audio.length, 4);
      expect(f.bridge.actions, isNot(contains('followup15')));
      peer.sockets.last.add(<int>[112]);
      await until(() => f.output.played == 2);
      peer.send({'type': 'tts', 'state': 'stop'});
      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(peer.audio.length, 4);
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
