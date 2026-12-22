import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/services/xiaozhi_websocket_manager.dart';
import 'package:flutter_test/flutter_test.dart';

const _guard = Duration(seconds: 5);
final _cancelled = isA<XiaozhiConnectionException>().having(
  (e) => e.failure,
  'failure',
  XiaozhiConnectionFailure.cancelled,
);

class _Audio implements XiaozhiAudio {
  final input = StreamController<Uint8List>.broadcast(sync: true);
  final startCalled = Completer<void>();
  final stopCalled = Completer<void>();
  Completer<void>? holdStart;
  Completer<void>? holdStop;
  bool active = false;
  int starts = 0;
  final flushes = <bool>[];

  @override
  Stream<Uint8List> get frames => input.stream;

  @override
  Future<void> start() async {
    starts++;
    if (!startCalled.isCompleted) startCalled.complete();
    await holdStart?.future;
    active = true;
  }

  @override
  Future<void> stop({required bool flush}) async {
    flushes.add(flush);
    if (!stopCalled.isCompleted) stopCalled.complete();
    await holdStop?.future;
    active = false;
  }

  @override
  Future<void> play(Uint8List bytes) async {}
  @override
  Future<void> stopPlaying() async {}
  @override
  void setMuted(bool muted) {}
}

class _Peer {
  _Peer(this.http);
  final HttpServer http;
  final controls = <Map<String, dynamic>>[];
  final frames = <List<int>>[];
  final closed = Completer<void>();

  String get url => 'ws://127.0.0.1:${http.port}/';

  int get starts =>
      controls
          .where(
            (event) => event['type'] == 'listen' && event['state'] == 'start',
          )
          .length;

  int get stops =>
      controls
          .where(
            (event) => event['type'] == 'listen' && event['state'] == 'stop',
          )
          .length;

  int get aborts => controls.where((event) => event['type'] == 'abort').length;

  static Future<_Peer> open() async {
    final fixture = _Peer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    fixture.http.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen(
        (wire) {
          if (wire is List<int>) {
            fixture.frames.add(wire);
            return;
          }
          final event = jsonDecode(wire as String) as Map<String, dynamic>;
          if (event['type'] == 'hello') {
            socket.add('{"type":"hello","session_id":"manual-fixture"}');
            return;
          }
          fixture.controls.add(event);
        },
        onDone: () {
          if (!fixture.closed.isCompleted) fixture.closed.complete();
        },
      );
    });
    addTearDown(() => fixture.http.close(force: true));
    return fixture;
  }
}

Future<({XiaozhiService service, _Audio audio, _Peer peer})> _setup() async {
  final peer = await _Peer.open();
  final audio = _Audio();
  final service = XiaozhiService(
    websocketUrl: peer.url,
    macAddress: 'fixture-device',
    token: '',
    audio: audio,
    retryDelays: const [],
    voiceDiagnosticsEnabled: false,
  );
  addTearDown(() async {
    for (final pending in [audio.holdStart, audio.holdStop]) {
      if (pending != null && !pending.isCompleted) pending.complete();
    }
    await service.dispose().timeout(_guard);
    await audio.input.close().timeout(_guard);
  });
  await service.connect().timeout(_guard);
  return (service: service, audio: audio, peer: peer);
}

Future<void> _finishWire(XiaozhiService service, _Peer peer) async {
  await service.disconnect().timeout(_guard);
  await peer.closed.future.timeout(_guard);
}

void main() {
  test(
    'release preempts a queued manual start without invoking the device',
    () async {
      final f = await _setup();
      final start = f.service.startListening();
      final cancelled = expectLater(start, throwsA(_cancelled));
      f.service.cancelPendingManualStart();
      await cancelled.timeout(_guard);
      expect(f.audio.starts, 0);
      expect(f.audio.flushes, isEmpty);
      await _finishWire(f.service, f.peer);
      expect(f.peer.controls, isEmpty);
    },
  );

  test(
    'release during pending native start cleans recorder without sending listen.start',
    () async {
      final f = await _setup();
      f.audio.holdStart = Completer<void>();
      final start = f.service.startListening();
      final cancelled = expectLater(start, throwsA(_cancelled));
      await f.audio.startCalled.future.timeout(_guard);
      f.service.cancelPendingManualStart();
      final abort = f.service.abortListening();
      f.audio.holdStart!.complete();
      await cancelled.timeout(_guard);
      await abort.timeout(_guard);
      expect(f.audio.active, false);
      expect(f.audio.flushes, [false]);
      expect(await f.service.finishManualChatCapture().timeout(_guard), false);
      await _finishWire(f.service, f.peer);
      expect(f.peer.controls, isEmpty);
      expect(f.peer.frames, isEmpty);
    },
  );

  test(
    'manual cancellation does not invalidate the next queued hands-free start',
    () async {
      final f = await _setup();
      f.audio.holdStart = Completer<void>();
      final start = f.service.startListening();
      final cancelled = expectLater(start, throwsA(_cancelled));
      await f.audio.startCalled.future.timeout(_guard);
      final auto = f.service.startListeningCall();
      f.service.cancelPendingManualStart();
      f.audio.holdStart!.complete();
      await cancelled.timeout(_guard);
      await auto.timeout(_guard);
      expect(f.audio.active, true);
      expect(await f.service.finishManualChatCapture().timeout(_guard), false);
      expect(f.audio.active, true);
      await _finishWire(f.service, f.peer);
      expect(f.peer.starts, 1);
      expect(f.peer.controls.single['mode'], 'auto');
    },
  );

  test(
    'empty manual capture aborts without listen.stop and drops frames during cleanup',
    () async {
      final f = await _setup();
      await f.service.startListening().timeout(_guard);
      // An empty encoder packet is not eligible audio.
      f.audio.input.add(Uint8List(0));
      f.audio.holdStop = Completer<void>();
      final ending = f.service.finishManualChatCapture();
      await f.audio.stopCalled.future.timeout(_guard);
      // The empty abort decision is already made. Native teardown is pending.
      f.audio.input.add(Uint8List.fromList([1, 2]));
      f.audio.holdStop!.complete();
      expect(await ending.timeout(_guard), false);
      expect(f.audio.active, false);
      expect(f.audio.flushes, [false]);
      await _finishWire(f.service, f.peer);
      expect(f.peer.starts, 1);
      expect(f.peer.stops, 0);
      expect(f.peer.aborts, 1);
      expect(f.peer.frames, isEmpty);
    },
  );

  test(
    'manual capture with accepted audio sends one stop; cancel alone never stops active capture',
    () async {
      final f = await _setup();
      await f.service.startListening().timeout(_guard);
      f.service.cancelPendingManualStart(); // Active capture is unaffected.
      expect(f.audio.active, true);
      expect(f.audio.flushes, isEmpty);
      f.audio.input.add(Uint8List.fromList([9, 1]));
      expect(await f.service.finishManualChatCapture().timeout(_guard), true);
      expect(await f.service.finishManualChatCapture().timeout(_guard), false);
      expect(f.audio.flushes, [true]);
      await _finishWire(f.service, f.peer);
      expect(f.peer.starts, 1);
      expect(f.peer.stops, 1);
      expect(f.peer.aborts, 0);
      expect(f.peer.frames, [
        [9, 1],
      ]);
    },
  );
}
