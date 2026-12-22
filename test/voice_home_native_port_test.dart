import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/services/xiaozhi_websocket_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _Audio implements XiaozhiAudio {
  final pendingStart = Completer<void>();
  final starting = Completer<void>();
  final source = StreamController<Uint8List>.broadcast();
  bool active = false;

  @override
  Stream<Uint8List> get frames => source.stream;
  @override
  Future<void> start() async {
    starting.complete();
    await pendingStart.future;
    active = true;
  }

  @override
  Future<void> stop({required bool flush}) async => active = false;
  @override
  Future<void> play(Uint8List bytes) async {}
  @override
  Future<void> stopPlaying() async {}
  @override
  void setMuted(bool muted) {}
}

class _Peer {
  _Peer(this.server);
  final HttpServer server;
  final closed = Completer<void>();
  final packets = <Object?>[];
  String get url => 'ws://127.0.0.1:${server.port}/';

  static Future<_Peer> start() async {
    final peer = _Peer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    peer.server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen(
        (data) {
          peer.packets.add(data);
          if (data is String && (jsonDecode(data) as Map)['type'] == 'hello') {
            socket.add('{"type":"hello","session_id":"fixture"}');
          }
        },
        onDone: () {
          if (!peer.closed.isCompleted) peer.closed.complete();
        },
      );
    });
    addTearDown(() => peer.server.close(force: true));
    return peer;
  }
}

void main() {
  const guard = Duration(seconds: 5);

  test(
    'terminal Home close waits for an already pending dial and closes it without sending hello',
    () async {
      final peer = await _Peer.start();
      final opened = Completer<WebSocketChannel>();
      final dialing = Completer<void>();
      final audio = _Audio();
      addTearDown(audio.source.close);
      final service = XiaozhiService(
        websocketUrl: peer.url,
        macAddress: 'fixture',
        token: '',
        audio: audio,
        requestMicInAudio: false,
        openSocket: (_, _) {
          dialing.complete();
          return opened.future;
        },
      );
      final connect = service.connect();
      final canceled = expectLater(
        connect,
        throwsA(isA<XiaozhiConnectionException>()),
      );
      await dialing.future.timeout(guard);
      var terminal = false;
      final stopping = service.closeHomeVoice().then((_) => terminal = true);
      await canceled.timeout(guard);
      expect(terminal, false);
      opened.complete(IOWebSocketChannel(await WebSocket.connect(peer.url)));
      await stopping.timeout(guard);
      await peer.closed.future.timeout(guard);
      expect(peer.packets, isEmpty);
      expect(audio.starting.isCompleted, false);
      await expectLater(
        service.connect(),
        throwsA(isA<XiaozhiConnectionException>()),
      );
    },
  );

  test(
    'capture that opens late after Home close is stopped without a listen frame',
    () async {
      final peer = await _Peer.start();
      final audio = _Audio();
      addTearDown(audio.source.close);
      final service = XiaozhiService(
        websocketUrl: peer.url,
        macAddress: 'fixture',
        token: '',
        audio: audio,
        requestMicInAudio: false,
      );
      await service.connect().timeout(guard);
      final start = service.startListeningCall();
      final canceled = expectLater(
        start,
        throwsA(isA<XiaozhiConnectionException>()),
      );
      await audio.starting.future.timeout(guard);
      final stopping = service.closeHomeVoice();
      await peer.closed.future.timeout(guard);
      audio.pendingStart.complete();
      await canceled.timeout(guard);
      await stopping.timeout(guard);
      expect(audio.active, false);
      expect(
        peer.packets.whereType<String>().map(
          (s) => (jsonDecode(s) as Map)['type'],
        ),
        ['hello'],
      );
    },
  );
}
