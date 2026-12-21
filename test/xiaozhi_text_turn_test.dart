import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/services/xiaozhi_websocket_manager.dart';
import 'package:flutter_test/flutter_test.dart';

const _guard = Duration(seconds: 4);

class _Audio implements XiaozhiAudio {
  int starts = 0;
  @override
  Stream<Uint8List> get frames => const Stream.empty();
  @override
  Future<void> start() async => starts++;
  @override
  Future<void> stop({required bool flush}) async {}
  @override
  Future<void> play(Uint8List bytes) async {}
  @override
  Future<void> stopPlaying() async {}
  @override
  void setMuted(bool muted) {}
}

class _Peer {
  _Peer(this.socket, this.session) {
    socket.listen(
      (Object? wire) {
        final packet = jsonDecode(wire as String) as Map<String, dynamic>;
        if (packet['type'] == 'hello') {
          emit({'type': 'hello', 'transport': 'websocket'});
        }
        if (packet['type'] == 'listen' && packet['state'] == 'detect') {
          checks.add(packet);
          _requests.add(packet);
        }
      },
      onDone: () {
        disconnected.complete();
        unawaited(_requests.close());
      },
    );
  }

  final WebSocket socket;
  final String session;
  final disconnected = Completer<void>();
  final _requests = StreamController<Map<String, dynamic>>();
  final checks = <Map<String, dynamic>>[];
  late final _wait = StreamIterator(_requests.stream);

  Future<String> nextPrompt() async {
    expect(await _wait.moveNext().timeout(_guard), isTrue);
    expect(_wait.current['session_id'], session);
    return _wait.current['text'] as String;
  }

  void emit(Map<String, Object?> packet) =>
      socket.add(jsonEncode({'session_id': session, ...packet}));
  void start() => emit({'type': 'tts', 'state': 'start'});
  void sentence(String text) =>
      emit({'type': 'tts', 'state': 'sentence_start', 'text': text});
  void stop() => emit({'type': 'tts', 'state': 'stop'});

  Future<void> dispose() async {
    await socket.close().timeout(_guard, onTimeout: () {});
    await _wait.cancel();
  }
}

class _Fixture {
  _Fixture(this.server) {
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      final peer = _Peer(socket, 'fixture-session-${peers.length + 1}');
      peers.add(peer);
    });
  }

  final HttpServer server;
  final peers = <_Peer>[];
  final audio = _Audio();
  final visible = <String>[];
  final _nextVisible = <Completer<void>>[];

  XiaozhiService client({
    Duration firstTextTimeout = const Duration(seconds: 2),
    Duration textStopTimeout = const Duration(seconds: 2),
    Duration legacyQuiet = const Duration(milliseconds: 250),
  }) {
    final service = XiaozhiService(
      websocketUrl: 'ws://127.0.0.1:${server.port}/local-fixture',
      macAddress: 'synthetic-device-id',
      token: '',
      audio: audio,
      retryDelays: const [],
      firstTextTimeout: firstTextTimeout,
      textStopTimeout: textStopTimeout,
      legacyTextQuietPeriod: legacyQuiet,
    );
    service.addListener((event) {
      if (event.type == XiaozhiServiceEventType.textMessage) {
        visible.add(event.data as String);
        if (_nextVisible.isNotEmpty) _nextVisible.removeAt(0).complete();
      }
    });
    addTearDown(service.dispose);
    return service;
  }

  Future<void> expectVisible(int count) async {
    while (visible.length < count) {
      final next = Completer<void>();
      _nextVisible.add(next);
      await next.future.timeout(_guard);
    }
  }
}

Future<_Fixture> _localFixture() async {
  final fixture = _Fixture(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
  );
  addTearDown(() async {
    for (final peer in fixture.peers) {
      await peer.dispose();
    }
    await fixture.server.close(force: true);
  });
  return fixture;
}

Matcher _turnError(String text) => isA<XiaozhiTextTurnException>().having(
  (e) => e.message,
  'message',
  contains(text),
);

void main() {
  test(
    'A1 is visible; B/mic cannot start until the real stop after A2',
    () async {
      final f = await _localFixture();
      final service = f.client();
      await service.connect();
      final wire = f.peers.single;
      var finishedA = false;
      final a = service.sendTextMessage('prompt A').then((reply) {
        finishedA = true;
        return reply;
      });
      expect(await wire.nextPrompt(), 'prompt A');
      wire.emit({'type': 'llm', 'text': 'sentence 1 sentence 2'});
      wire.start();
      wire.sentence('sentence 1');
      await f.expectVisible(1);
      expect(finishedA, isFalse);
      await expectLater(
        service.sendTextMessage('too early'),
        throwsA(_turnError('chờ lượt')),
      );
      await expectLater(
        service.startListening(),
        throwsA(_turnError('dùng mic')),
      );
      expect(f.audio.starts, 0);
      wire.emit({
        'type': 'tts',
        'state': 'stop',
        'session_id': 'previous-session',
      });
      wire.sentence('sentence 2');
      await f.expectVisible(2);
      expect(finishedA, isFalse);
      expect(wire.checks, hasLength(1));
      wire.stop();
      expect(await a, 'sentence 1\nsentence 2');
      expect(f.visible, ['sentence 1', 'sentence 2']);

      final b = service.sendTextMessage('prompt B');
      expect(await wire.nextPrompt(), 'prompt B');
      wire.sentence('prompt B');
      wire.stop();
      expect(
        await b,
        'prompt B',
        reason: 'A genuine exact-match TTS reply is not an echo.',
      );
      expect(f.visible, ['sentence 1', 'sentence 2', 'prompt B']);
      await service.startListening();
      expect(f.audio.starts, 1);
      await service.abortListening();
    },
  );

  test(
    'missing stop preserves visible partial TTS and retires the old stream',
    () async {
      final f = await _localFixture();
      final service = f.client(
        textStopTimeout: const Duration(milliseconds: 350),
      );
      await service.connect();
      final first = f.peers.single;
      final pending = service.sendTextMessage('old');
      expect(await first.nextPrompt(), 'old');
      first.sentence('part');
      await f.expectVisible(1);
      expect(await pending.timeout(_guard), 'part');
      await first.disconnected.future.timeout(_guard);
      expect(service.isConnected, isFalse);
      expect(f.visible, ['part']);
      await expectLater(
        service.sendTextMessage('not connected'),
        throwsA(isA<XiaozhiConnectionException>()),
      );

      await service.connect();
      final fresh = f.peers.last;
      expect(fresh.session, isNot(first.session));
      final b = service.sendTextMessage('new');
      expect(await fresh.nextPrompt(), 'new');
      fresh.sentence('new answer');
      fresh.stop();
      expect(await b, 'new answer');
      expect(first.checks, hasLength(1));
      expect(f.visible, ['part', 'new answer']);
    },
  );

  test(
    'legacy text-only reply survives quiet fallback, but not on the old stream',
    () async {
      final f = await _localFixture();
      final service = f.client();
      await service.connect();
      final old = f.peers.single;
      final a = service.sendTextMessage('legacy');
      expect(await old.nextPrompt(), 'legacy');
      old.emit({'type': 'llm', 'text': 'smile', 'emotion': 'happy'});
      old.emit({'type': 'llm', 'text': 'legacy answer'});
      expect(await a.timeout(_guard), 'legacy answer');
      await old.disconnected.future.timeout(_guard);
      expect(service.isConnected, isFalse);
      expect(f.visible, ['legacy answer']);

      await service.connect();
      final fresh = f.peers.last;
      final b = service.sendTextMessage('next');
      expect(await fresh.nextPrompt(), 'next');
      fresh.emit({'type': 'llm', 'text': 'new text-only answer'});
      fresh.stop(); // A text-only backend may still provide the real terminal.
      expect(await b, 'new text-only answer');
      expect(service.isConnected, isTrue);
      expect(f.visible, ['legacy answer', 'new text-only answer']);
    },
  );

  test('no reply times out explicitly and retires its session', () async {
    final f = await _localFixture();
    final service = f.client(
      firstTextTimeout: const Duration(milliseconds: 400),
    );
    await service.connect();
    final old = f.peers.single;
    final a = service.sendTextMessage('silent');
    final failure = expectLater(a, throwsA(_turnError('không trả lời')));
    expect(await old.nextPrompt(), 'silent');
    old.start();
    old.emit({'type': 'llm', 'text': 'not a reply', 'emotion': 'happy'});
    await failure.timeout(_guard);
    await old.disconnected.future.timeout(_guard);
    expect(service.isConnected, isFalse);
    expect(f.visible, isEmpty);
  });

  test(
    'disconnect and explicit cancel fail an in-flight turn without replay',
    () async {
      final f = await _localFixture();
      final service = f.client();
      await service.connect();
      final old = f.peers.single;
      final a = service.sendTextMessage('broken');
      final failure = expectLater(
        a,
        throwsA(isA<XiaozhiConnectionException>()),
      );
      expect(await old.nextPrompt(), 'broken');
      old.sentence('visible partial');
      await f.expectVisible(1);
      await old.socket.close(1011);
      await failure.timeout(_guard);
      expect(service.isConnected, isFalse);

      await service.connect();
      final fresh = f.peers.last;
      expect(fresh.checks, isEmpty, reason: 'Never replay a failed prompt.');
      final b = service.sendTextMessage('cancelled');
      final cancelled = expectLater(
        b,
        throwsA(
          isA<XiaozhiConnectionException>().having(
            (e) => e.failure,
            'failure',
            XiaozhiConnectionFailure.cancelled,
          ),
        ),
      );
      expect(await fresh.nextPrompt(), 'cancelled');
      await service.disconnect();
      await cancelled.timeout(_guard);
      expect(f.visible, ['visible partial']);
    },
  );
}
