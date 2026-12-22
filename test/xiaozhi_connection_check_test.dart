import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/services/xiaozhi_connection_check.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const _guard = Duration(seconds: 5);

XiaozhiConfig _profile(String url, {String id = 'fixture-a'}) => XiaozhiConfig(
  id: id,
  name: 'Local fixture',
  websocketUrl: url,
  macAddress: 'fixture-device',
  clientId: 'fixture-client',
  token: '',
);

class _Peer {
  _Peer._(this.http);

  static Future<_Peer> open({
    Object? answer,
    int? reject,
    int? closeBeforeHello,
    bool replyToText = false,
  }) async {
    final peer = _Peer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    peer.http.listen((request) async {
      peer.upgrades++;
      peer.paths.add(request.uri.path);
      peer.devices.add(request.headers.value('device-id'));
      peer.clients.add(request.headers.value('client-id'));
      if (reject != null) {
        request.response.statusCode = reject;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      peer.sockets.add(socket);
      socket.listen(
        (packet) {
          peer.frames.add(packet);
          if (!peer.firstFrame.isCompleted) peer.firstFrame.complete();
          if (closeBeforeHello != null) {
            unawaited(socket.close(closeBeforeHello));
          } else if (replyToText &&
              packet is String &&
              (jsonDecode(packet) as Map)['type'] == 'listen') {
            for (final reply in [
              {
                'type': 'tts',
                'state': 'sentence_start',
                'text': 'Fixture reply',
              },
              {'type': 'tts', 'state': 'stop'},
            ]) {
              socket.add(jsonEncode(reply));
            }
          } else if (answer != null) {
            socket.add(jsonEncode(answer));
          }
        },
        onDone: () {
          if (!peer.firstClosed.isCompleted) peer.firstClosed.complete();
        },
      );
    });
    addTearDown(() async {
      await peer.http.close(force: true);
      for (final socket in peer.sockets) {
        await socket.close().timeout(_guard, onTimeout: () {});
      }
    });
    return peer;
  }

  final HttpServer http;
  final sockets = <WebSocket>[];
  final paths = <String>[];
  final devices = <String?>[];
  final clients = <String?>[];
  final frames = <Object?>[];
  final firstFrame = Completer<void>();
  final firstClosed = Completer<void>();
  int upgrades = 0;

  String get url => 'ws://127.0.0.1:${http.port}/synthetic';
}

class _UnusedAudio implements XiaozhiAudio {
  @override
  Stream<Uint8List> get frames => const Stream.empty();

  @override
  Future<void> start() async => throw StateError('Unexpected capture');

  @override
  Future<void> stop({required bool flush}) async {}

  @override
  Future<void> play(Uint8List bytes) async =>
      throw StateError('Unexpected playback');

  @override
  Future<void> stopPlaying() async {}

  @override
  void setMuted(bool muted) {}
}

XiaozhiService _app(
  XiaozhiNetworkActivity activity,
  String url, {
  Future<WebSocketChannel> Function(Uri, Map<String, String>)? openSocket,
}) => XiaozhiService(
  websocketUrl: url,
  macAddress: 'fixture-app-device',
  token: '',
  networkActivity: activity,
  audio: _UnusedAudio(),
  voiceDiagnosticsEnabled: false,
  connectionTimeout: _guard,
  openSocket: openSocket,
);

// Fake time + an in-memory socket let this test distinguish a single budget
// from per-phase budgets without relying on the runner's wall-clock speed.
class _MemoryChannel implements WebSocketChannel {
  final inbound = StreamController<Object?>.broadcast(sync: true);
  @override
  final _MemorySink sink = _MemorySink();
  @override
  Stream<Object?> get stream => inbound.stream;
  @override
  int? get closeCode => null;
  @override
  Future<void> get ready => Future.value();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemorySink implements WebSocketSink {
  int closes = 0;
  final frames = <Object?>[];

  @override
  void add(Object? data) => frames.add(data);

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    closes++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _hello = {
  'type': 'hello',
  'transport': 'websocket',
  'session_id': 'synthetic-only',
};

void main() {
  setUp(() {
    // Registering testWidgets installs a global mock HTTP client. This
    // fixture's real network cases use only servers bound to loopback.
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
  });

  testWidgets('dial and hello share a single wall-clock budget', (
    tester,
  ) async {
    final dial = Completer<WebSocketChannel>();
    final socket = _MemoryChannel();
    final check = XiaozhiConnectionCheck(
      activity: XiaozhiNetworkActivity(),
      openSocket: (_, _) => dial.future,
      timeout: const Duration(seconds: 1),
    );
    XiaozhiCheckOutcome? outcome;
    final result = check
        .run(_profile('wss://fixture.invalid/'))
        .then((value) => outcome = value);
    await tester.pump(const Duration(milliseconds: 700));
    dial.complete(socket);
    await tester.pump();
    expect(socket.sink.frames, hasLength(1));

    await tester.pump(const Duration(milliseconds: 350));
    expect(outcome, XiaozhiCheckOutcome.noHello);
    await result;
    expect(socket.sink.closes, 1);
    unawaited(socket.inbound.close());
  });

  test(
    'a native hello proves handshake only and closes the one socket',
    () async {
      final peer = await _Peer.open(answer: _hello);
      final check = XiaozhiConnectionCheck(
        activity: XiaozhiNetworkActivity(),
        timeout: _guard,
      );
      expect(await check.run(_profile(peer.url)), XiaozhiCheckOutcome.verified);
      await peer.firstClosed.future.timeout(_guard);

      expect(peer.upgrades, 1);
      expect(peer.paths, ['/synthetic']);
      expect(peer.devices, ['fixture-device']);
      expect(peer.clients, ['fixture-client']);
      expect(peer.frames, hasLength(1));
      final sent = jsonDecode(peer.frames.single! as String) as Map;
      expect(sent['type'], 'hello');
      expect(
        sent.keys,
        unorderedEquals(['type', 'version', 'transport', 'audio_params']),
      );
      expect(sent['transport'], 'websocket');
    },
  );

  test('an invalid endpoint is rejected before an opener is invoked', () async {
    var dials = 0;
    final check = XiaozhiConnectionCheck(
      activity: XiaozhiNetworkActivity(),
      openSocket: (_, _) async {
        dials++;
        throw StateError('Unexpected opener');
      },
    );
    expect(
      await check.run(_profile('https://fixture.invalid/')),
      XiaozhiCheckOutcome.invalidAddress,
    );
    expect(dials, 0);
  });

  test('a saved OTA profile never dials a different authority', () async {
    var dials = 0;
    final check = XiaozhiConnectionCheck(
      activity: XiaozhiNetworkActivity(),
      openSocket: (_, _) async {
        dials++;
        throw StateError('Unexpected opener');
      },
    );
    final profile = XiaozhiConfig(
      id: 'synthetic-ota',
      name: 'OTA fixture',
      websocketUrl: 'wss://other.fixture.invalid/ws/',
      macAddress: 'fixture-device',
      clientId: 'fixture-client',
      token: 'fixture-token',
      otaEndpoint: 'https://ota.fixture.invalid/xiaozhi/ota/',
    );
    expect(await check.run(profile), XiaozhiCheckOutcome.invalidAddress);
    expect(dials, 0);
  });

  for (final code in [401, 403, 503]) {
    test(
      'HTTP $code is an explicit rejection, not an enrollment result',
      () async {
        final peer = await _Peer.open(reject: code);
        final check = XiaozhiConnectionCheck(
          activity: XiaozhiNetworkActivity(),
          timeout: _guard,
        );
        expect(
          await check.run(_profile(peer.url)),
          XiaozhiCheckOutcome.rejected,
        );
        expect(peer.upgrades, 1);
        expect(peer.frames, isEmpty);
      },
    );
  }

  for (final code in [1008, 4401, 4403]) {
    test(
      'a WebSocket close $code before hello is not an HTTP rejection',
      () async {
        final peer = await _Peer.open(closeBeforeHello: code);
        final check = XiaozhiConnectionCheck(
          activity: XiaozhiNetworkActivity(),
          timeout: _guard,
        );
        expect(
          await check.run(_profile(peer.url)),
          XiaozhiCheckOutcome.closedBeforeHello,
        );
        expect(peer.upgrades, 1);
        expect(jsonDecode(peer.frames.single! as String)['type'], 'hello');
      },
    );
  }

  test(
    'a successful check releases the gate for a same-profile chat text turn',
    () async {
      final peer = await _Peer.open(answer: _hello, replyToText: true);
      final profile = _profile(peer.url);
      final activity = XiaozhiNetworkActivity();
      final check = XiaozhiConnectionCheck(activity: activity, timeout: _guard);
      final app = XiaozhiService(
        websocketUrl: profile.websocketUrl,
        macAddress: profile.macAddress,
        clientId: profile.clientId,
        token: profile.token,
        networkActivity: activity,
        audio: _UnusedAudio(),
        voiceDiagnosticsEnabled: false,
        connectionTimeout: _guard,
      );
      addTearDown(app.dispose);

      expect(await check.run(profile), XiaozhiCheckOutcome.verified);
      await peer.firstClosed.future.timeout(_guard);
      await app.connect().timeout(_guard);
      expect(
        await app.sendTextMessage('Fixture question').timeout(_guard),
        'Fixture reply',
      );

      expect(peer.upgrades, 2);
      expect(peer.devices, [profile.macAddress, profile.macAddress]);
      expect(peer.clients, [profile.clientId, profile.clientId]);
      final frames =
          peer.frames
              .map((value) => jsonDecode(value! as String) as Map)
              .toList();
      expect(frames.map((frame) => frame['type']), [
        'hello',
        'hello',
        'listen',
      ]);
      expect(frames.last['source'], 'text');
      expect(frames.last['text'], 'Fixture question');
    },
  );

  test('TLS and generic connectivity errors do not guess the cause', () async {
    for (final (error, expected) in [
      (const HandshakeException('fixture TLS'), XiaozhiCheckOutcome.tlsError),
      (
        const SocketException('fixture transport'),
        XiaozhiCheckOutcome.unavailable,
      ),
    ]) {
      var dials = 0;
      final check = XiaozhiConnectionCheck(
        activity: XiaozhiNetworkActivity(),
        openSocket: (_, _) async {
          dials++;
          throw error;
        },
      );
      expect(await check.run(_profile('wss://fixture.invalid/')), expected);
      expect(dials, 1);
    }
  });

  test('an upgrade with no hello is not verified and never retries', () async {
    final peer = await _Peer.open();
    final check = XiaozhiConnectionCheck(
      activity: XiaozhiNetworkActivity(),
      timeout: const Duration(milliseconds: 500),
    );
    expect(await check.run(_profile(peer.url)), XiaozhiCheckOutcome.noHello);
    await peer.firstClosed.future.timeout(_guard);
    expect(peer.upgrades, 1);
    expect(peer.frames, hasLength(1));
  });

  test('an explicit hello without a valid session is incompatible', () async {
    final peer = await _Peer.open(
      answer: {'type': 'hello', 'session_id': 123, 'transport': 'websocket'},
    );
    final check = XiaozhiConnectionCheck(
      activity: XiaozhiNetworkActivity(),
      timeout: _guard,
    );
    expect(
      await check.run(_profile(peer.url)),
      XiaozhiCheckOutcome.invalidHello,
    );
    await peer.firstClosed.future.timeout(_guard);
    expect(peer.upgrades, 1);
    expect(peer.frames, hasLength(1));
  });

  test(
    'the dial timeout is bounded and a late socket sends no hello',
    () async {
      final peer = await _Peer.open(answer: _hello);
      final pending = Completer<WebSocketChannel>();
      var dials = 0;
      final check = XiaozhiConnectionCheck(
        activity: XiaozhiNetworkActivity(),
        openSocket: (_, _) {
          dials++;
          return pending.future;
        },
        timeout: const Duration(milliseconds: 100),
      );
      expect(
        await check.run(_profile(peer.url)).timeout(_guard),
        XiaozhiCheckOutcome.timedOut,
      );
      pending.complete(IOWebSocketChannel(await WebSocket.connect(peer.url)));
      await peer.firstClosed.future.timeout(_guard);
      expect(peer.frames, isEmpty);
      expect(dials, 1);
    },
  );

  test(
    'cancel, duplicate checks, and a late dial cannot interrupt a real session',
    () async {
      final peer = await _Peer.open(answer: _hello);
      final activity = XiaozhiNetworkActivity();
      final pending = Completer<WebSocketChannel>();
      final dialing = Completer<void>();
      var checkDials = 0;
      var appDials = 0;
      final check = XiaozhiConnectionCheck(
        activity: activity,
        openSocket: (_, _) {
          checkDials++;
          dialing.complete();
          return pending.future;
        },
        timeout: _guard,
      );
      final app = _app(
        activity,
        peer.url,
        openSocket: (_, _) async {
          appDials++;
          return IOWebSocketChannel(await WebSocket.connect(peer.url));
        },
      );
      addTearDown(app.dispose);

      final result = check.run(_profile(peer.url));
      await dialing.future.timeout(_guard);
      expect(await check.run(_profile(peer.url)), XiaozhiCheckOutcome.busy);
      await expectLater(app.connect(), throwsA(isA<Exception>()));
      expect(appDials, 0);
      expect(checkDials, 1);

      await check.cancel().timeout(_guard);
      expect(await result.timeout(_guard), XiaozhiCheckOutcome.cancelled);
      expect(activity.beginConversation(), isNull);
      pending.complete(IOWebSocketChannel(await WebSocket.connect(peer.url)));
      await peer.firstClosed.future.timeout(_guard);
      expect(peer.frames, isEmpty);

      // The peer can receive the close frame just before the local lease drops.
      void Function()? release;
      for (var i = 0; i < 100 && release == null; i++) {
        release = activity.beginConversation();
        if (release == null) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }
      expect(release, isNotNull);
      release?.call();
      await app.connect().timeout(_guard);
      expect(appDials, 1);
    },
  );

  test(
    'a real chat owns the gate both while dialing and after hello',
    () async {
      final peer = await _Peer.open(answer: _hello);
      final activity = XiaozhiNetworkActivity();
      final dial = Completer<WebSocketChannel>();
      final requested = Completer<void>();
      final app = _app(
        activity,
        peer.url,
        openSocket: (_, _) {
          requested.complete();
          return dial.future;
        },
      );
      addTearDown(app.dispose);
      final check = XiaozhiConnectionCheck(activity: activity, timeout: _guard);
      final connected = app.connect();
      await requested.future.timeout(_guard);
      for (final id in ['fixture-a', 'separate-profile']) {
        expect(
          await check.run(_profile(peer.url, id: id)),
          XiaozhiCheckOutcome.busy,
        );
      }
      expect(peer.upgrades, 0);
      dial.complete(IOWebSocketChannel(await WebSocket.connect(peer.url)));
      await connected.timeout(_guard);
      expect(await check.run(_profile(peer.url)), XiaozhiCheckOutcome.busy);
      expect(peer.upgrades, 1);
      await app.disconnect();
      expect(await check.run(_profile(peer.url)), XiaozhiCheckOutcome.verified);
      expect(peer.upgrades, 2);
    },
  );
}
