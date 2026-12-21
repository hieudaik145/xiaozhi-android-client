import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/services/xiaozhi_websocket_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/io.dart';

class _Audio implements XiaozhiAudio {
  final source = StreamController<Uint8List>.broadcast(sync: true);
  bool running = false;
  bool deny = false;
  @override
  Stream<Uint8List> get frames => source.stream;
  @override
  Future<void> start() async {
    if (deny) throw StateError('Mic denied');
    running = true;
  }

  @override
  Future<void> stop({required bool flush}) async => running = false;
  @override
  Future<void> play(Uint8List bytes) async {}
  @override
  Future<void> stopPlaying() async {}
  @override
  void setMuted(bool muted) {}
}

void main() {
  test(
    'awaits hello, sends audio only when ready/unmuted and binds each profile',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final headers = <String?>[];
      final urls = <String>[];
      final frames = <List<int>>[];
      final sockets = <WebSocket>[];
      final firstHello = Completer<void>();
      final releaseHello = Completer<void>();
      server.listen((request) async {
        final id = request.headers.value('device-id');
        headers.add(request.headers.value('authorization'));
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        socket.listen((Object? packet) async {
          if (packet is List<int>) {
            frames.add(packet);
            return;
          }
          final event = jsonDecode(packet as String) as Map<String, dynamic>;
          if (event['type'] == 'hello') {
            if (id == 'a') {
              if (!firstHello.isCompleted) firstHello.complete();
              await releaseHello.future;
            }
            socket.add(
              jsonEncode({'type': 'hello', 'session_id': 'session-$id'}),
            );
          } else if (event['state'] == 'detect') {
            socket.add(
              jsonEncode({
                'type': 'tts',
                'state': 'sentence_start',
                'session_id': 'session-$id',
                'text': 'reply-$id',
              }),
            );
            socket.add(
              jsonEncode({
                'type': 'tts',
                'state': 'stop',
                'session_id': 'session-$id',
              }),
            );
          }
        });
      });
      void closeServer() {
        unawaited(server.close(force: true));
      }

      addTearDown(closeServer);
      XiaozhiService make(String profile, _Audio audio) => XiaozhiService(
        websocketUrl: 'wss://$profile.invalid/xiaozhi',
        macAddress: profile,
        token: 'synthetic-$profile',
        audio: audio,
        retryDelays: const [],
        openSocket: (endpoint, metadata) async {
          urls.add(endpoint.host);
          return IOWebSocketChannel(
            await WebSocket.connect(
              'ws://127.0.0.1:${server.port}/',
              headers: metadata,
            ),
          );
        },
      );
      final audio = _Audio();
      final a = make('a', audio);
      final network1 = a.connect();
      await firstHello.future;
      expect(a.isConnected, isFalse);
      await expectLater(
        a.sendTextMessage('early'),
        throwsA(isA<XiaozhiConnectionException>()),
      );
      releaseHello.complete();
      await network1;
      expect(await a.sendTextMessage('first'), 'reply-a');
      audio.deny = true;
      await expectLater(a.startListening(), throwsStateError);
      expect(a.isRecording, isFalse);
      audio.deny = false;
      await a.startListening();
      audio.source.add(Uint8List.fromList([1]));
      a.toggleMute();
      audio.source.add(Uint8List.fromList([2]));
      a.toggleMute();
      audio.source.add(Uint8List.fromList([3]));
      await a.stopListening();
      expect(await a.sendTextMessage('barrier'), 'reply-a');
      expect(frames, [
        [1],
        [3],
      ]);
      await a.dispose();
      expect(audio.running, isFalse);
      final b = make('b', audio);
      await b.connect();
      expect(await b.sendTextMessage('second'), 'reply-b');
      // Voice had no terminal before the barrier text: reconnect to the same
      // profile rather than let its late voice reply complete a text turn.
      expect(headers, [
        'Bearer synthetic-a',
        'Bearer synthetic-a',
        'Bearer synthetic-b',
      ]);
      expect(urls, ['a.invalid', 'a.invalid', 'b.invalid']);
      await b.dispose();
      await audio.source.close();
      for (final socket in sockets) {
        await socket.close();
      }
    },
  );

  test('rejects explicit synthetic auth failure without retry', () async {
    var attempts = 0;
    final service = XiaozhiService(
      websocketUrl: 'wss://example.invalid/s',
      macAddress: 'fixture',
      token: 'synthetic',
      audio: _Audio(),
      retryDelays: const [Duration.zero],
      openSocket: (_, __) async {
        attempts++;
        throw const WebSocketException('secret pretend raw body', 401);
      },
    );
    await expectLater(
      service.connect(),
      throwsA(
        isA<XiaozhiConnectionException>()
            .having(
              (e) => e.failure,
              'failure',
              XiaozhiConnectionFailure.unauthorized,
            )
            .having(
              (e) => e.toString(),
              'safe text',
              isNot(contains('secret')),
            ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(attempts, 1);
    await service.dispose();
  });

  test('hello timeout does not expose a ready session', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) {});
    });
    addTearDown(() async => server.close(force: true));
    final audio = _Audio();
    final service = XiaozhiService(
      websocketUrl: 'ws://127.0.0.1:${server.port}/',
      macAddress: 'fixture',
      token: '',
      audio: audio,
      retryDelays: const [],
      connectionTimeout: const Duration(milliseconds: 250),
    );
    await expectLater(
      service.connect(),
      throwsA(
        isA<XiaozhiConnectionException>().having(
          (e) => e.failure,
          'failure',
          XiaozhiConnectionFailure.timedOut,
        ),
      ),
    );
    expect(service.isConnected, isFalse);
    expect(audio.running, isFalse);
    await service.dispose();
    await audio.source.close();
  });

  test(
    'close reopens one fresh session; explicit close prevents reconnect',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));
      var opens = 0;
      final first = Completer<WebSocket>();
      server.listen((request) async {
        final index = ++opens;
        final socket = await WebSocketTransformer.upgrade(request);
        if (index == 1) first.complete(socket);
        socket.listen((data) {
          final event = jsonDecode(data as String) as Map<String, dynamic>;
          if (event['type'] == 'hello') {
            socket.add(
              jsonEncode({'type': 'hello', 'session_id': 'session-$index'}),
            );
          } else if (event['state'] == 'detect') {
            socket.add(
              jsonEncode({
                'type': 'tts',
                'state': 'sentence_start',
                'text': 'reply-$index',
                'session_id': 'session-$index',
              }),
            );
            socket.add(
              jsonEncode({
                'type': 'tts',
                'state': 'stop',
                'session_id': 'session-$index',
              }),
            );
          }
        });
      });
      final audio = _Audio();
      final service = XiaozhiService(
        websocketUrl: 'ws://127.0.0.1:${server.port}/',
        macAddress: 'fixture',
        token: '',
        audio: audio,
        retryDelays: const [Duration(milliseconds: 20)],
      );
      var readyCount = 0;
      final recovered = Completer<void>();
      service.addListener((event) {
        if (event.type == XiaozhiServiceEventType.connected &&
            ++readyCount == 2)
          recovered.complete();
      });
      await service.connect();
      await (await first.future).close(1011);
      await recovered.future.timeout(const Duration(seconds: 4));
      expect(await service.sendTextMessage('new'), 'reply-2');
      await service.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(opens, 2);
      await audio.source.close();
    },
  );
}
