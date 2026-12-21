import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/services/xiaozhi_ota_service.dart';
import 'package:ai_assistant/services/xiaozhi_websocket_manager.dart';
import 'package:flutter_test/flutter_test.dart';

const _route = '/xiaozhi/v1/';
const _otaIdentity = XiaozhiOtaIdentity(
  '02:00:00:12:34:56',
  '262ceb26-5d43-40a8-9d71-3209689cff00',
);
const _otaToken = 'synthetic-native-ota';
const _fixtureTokens = {
  'a': 'synthetic-fixture-a',
  'b': 'synthetic-fixture-b',
  'silent': 'synthetic-fixture-silent',
  'missing-id': 'synthetic-fixture-missing-id',
  '02:00:00:12:34:56': _otaToken,
};

Future<String> _findOpenSsl() async {
  final candidates = [
    if (Platform.environment['ROBOTAI_OPENSSL'] case final String path) path,
    'openssl',
    if (Platform.isWindows) ...[
      r'C:\Program Files\Git\usr\bin\openssl.exe',
      r'C:\Program Files\Git\mingw64\bin\openssl.exe',
    ],
  ];
  for (final executable in candidates) {
    try {
      final result = await Process.run(executable, ['version']);
      if (result.exitCode == 0) return executable;
    } on ProcessException {
      // Try the next installed executable. Never fetch tools in tests.
    }
  }
  throw StateError(
    'OpenSSL is required for this local fixture; set ROBOTAI_OPENSSL.',
  );
}

class _Certificates {
  _Certificates(this.folder);
  final Directory folder;
  String path(String name) => '${folder.path}${Platform.pathSeparator}$name';

  static Future<_Certificates> generate() async {
    final openssl = await _findOpenSsl();
    final dir = await Directory.systemTemp.createTemp('robotai-test-wss-');
    final out = _Certificates(dir);
    Future<void> run(List<String> args) async {
      final r = await Process.run(openssl, args, workingDirectory: dir.path);
      if (r.exitCode != 0) {
        throw StateError('OpenSSL fixture setup failed: ${r.stderr}');
      }
    }

    try {
      await File(out.path('fixture.cnf')).writeAsString('''
[ req ]
distinguished_name = fixture_dn
prompt = no
[ fixture_dn ]
CN = RobotAI Local Test CA
[ root ]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
[ leaf ]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
''');
      await run([
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-sha256',
        '-days',
        '1',
        '-config',
        'fixture.cnf',
        '-extensions',
        'root',
        '-keyout',
        'root.key',
        '-out',
        'root.pem',
      ]);
      await run([
        'req',
        '-new',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-sha256',
        '-config',
        'fixture.cnf',
        '-subj',
        '/CN=localhost',
        '-keyout',
        'leaf.key',
        '-out',
        'leaf.csr',
      ]);
      await run([
        'x509',
        '-req',
        '-in',
        'leaf.csr',
        '-CA',
        'root.pem',
        '-CAkey',
        'root.key',
        '-set_serial',
        '19473',
        '-days',
        '1',
        '-sha256',
        '-extfile',
        'fixture.cnf',
        '-extensions',
        'leaf',
        '-out',
        'leaf.pem',
      ]);
      return out;
    } catch (_) {
      await dir.delete(recursive: true);
      rethrow;
    }
  }

  SecurityContext serverContext() =>
      SecurityContext()
        ..useCertificateChain(path('leaf.pem'))
        ..usePrivateKey(path('leaf.key'));
}

class _FixtureAudio implements XiaozhiAudio {
  final downlink = Completer<Uint8List>();
  @override
  Stream<Uint8List> get frames => const Stream.empty();
  @override
  Future<void> start() async =>
      throw StateError('Fixture must never start the microphone.');
  @override
  Future<void> stop({required bool flush}) async {}
  @override
  Future<void> play(Uint8List bytes) async {
    if (!downlink.isCompleted) downlink.complete(bytes);
  }

  @override
  Future<void> stopPlaying() async {}
  @override
  void setMuted(bool muted) {}
}

class _Fixture {
  _Fixture(this.server);
  final HttpServer server;
  final accepted = <String, int>{};
  final sockets = <String, WebSocket>{};
  final observedHello = <String, Map<String, dynamic>>{};
  final observedDetect = <String, Map<String, dynamic>>{};
  final helloReceived = Completer<void>();
  final releaseHello = Completer<void>();
  int rejected = 0;
  int requests = 0;
  int badHeaders = 0;
  int otaChecks = 0;
  int otaPolls = 0;
  int redirectSinkRequests = 0;

  static Future<_Fixture> start(_Certificates certs) async {
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      certs.serverContext(),
    );
    final fixture = _Fixture(server);
    server.listen(fixture._request);
    return fixture;
  }

  String url({String host = 'localhost'}) =>
      'wss://$host:${server.port}$_route';

  Future<void> _request(HttpRequest request) async {
    requests++;
    final path = request.uri.path;
    if (path == '/redirect/ota/' || path == '/redirect/wss') {
      await request.drain<void>();
      request.response
        ..statusCode = HttpStatus.temporaryRedirect
        ..headers.set(HttpHeaders.locationHeader, '/redirect/sink');
      await request.response.close();
      return;
    }
    if (path == '/redirect/sink') {
      redirectSinkRequests++;
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
      return;
    }
    if (path == '/xiaozhi/ota/' || path == '/xiaozhi/ota/activate') {
      final content = await utf8.decoder.bind(request).join();
      final headers = request.headers;
      if (request.method != 'POST' ||
          headers.value('device-id') != _otaIdentity.deviceId ||
          headers.value('client-id') != _otaIdentity.clientId ||
          headers.value('authorization') != null) {
        badHeaders++;
        request.response.statusCode = HttpStatus.badRequest;
      } else if (path.endsWith('/activate')) {
        otaPolls++;
        request.response.statusCode = otaPolls == 1 ? 202 : 200;
      } else {
        otaChecks++;
        final report = jsonDecode(content) as Map<String, dynamic>;
        if (report['mac_address'] != _otaIdentity.deviceId ||
            report['uuid'] != _otaIdentity.clientId) {
          badHeaders++;
          request.response.statusCode = HttpStatus.badRequest;
        } else {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode(
              otaPolls < 2
                  ? {
                    'activation': {'code': '003146'},
                  }
                  : {
                    'websocket': {'url': url(), 'token': _otaToken},
                  },
            ),
          );
        }
      }
      await request.response.close();
      return;
    }
    if (path != _route) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final device = request.headers.value('device-id');
    if (device == null ||
        request.headers.value('client-id') !=
            (device == _otaIdentity.deviceId
                ? _otaIdentity.clientId
                : device) ||
        request.headers.value('protocol-version') != '1') {
      badHeaders++;
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final token = _fixtureTokens[device];
    if (token == null ||
        request.headers.value('authorization') != 'Bearer $token') {
      rejected++;
      request.response.statusCode = HttpStatus.unauthorized;
      await request.response.close();
      return;
    }
    final ordinal = accepted.update(
      device,
      (count) => count + 1,
      ifAbsent: () => 1,
    );
    final id = 'session-$device-$ordinal';
    final connection = await WebSocketTransformer.upgrade(request);
    sockets[device] = connection;
    connection.listen((message) async {
      if (message is! String) return;
      final event = jsonDecode(message) as Map<String, dynamic>;
      if (event['type'] == 'hello') {
        observedHello[device] = event;
        if (device == 'silent') return;
        if (device == 'a') {
          if (!helloReceived.isCompleted) helloReceived.complete();
          await releaseHello.future;
        }
        connection.add(
          jsonEncode({
            'type': 'hello',
            'transport': 'websocket',
            if (device != 'missing-id') 'session_id': id,
            'audio_params': {
              'format': 'opus',
              'sample_rate': 24000,
              'channels': 1,
              'frame_duration': 60,
            },
          }),
        );
        return;
      }
      if (event['type'] == 'listen' && event['state'] == 'detect') {
        observedDetect[device] = event;
        // Follow the upstream examples: the incoming text command carries
        // the active session ID. LLM emotion and TTS start are not replies.
        connection.add(
          jsonEncode({
            'type': 'llm',
            'session_id': id,
            'emotion': 'happy',
            'text': '😀',
          }),
        );
        connection.add(
          jsonEncode({
            'type': 'tts',
            'session_id': 'stale-id',
            'state': 'sentence_start',
            'text': 'wrong session',
          }),
        );
        connection.add(
          jsonEncode({'type': 'tts', 'session_id': id, 'state': 'start'}),
        );
        if (event['session_id'] == id) {
          connection.add(
            jsonEncode({
              'type': 'tts',
              'session_id': id,
              'state': 'sentence_start',
              'text': 'reply-$id',
            }),
          );
        }
        // Synthetic bytes to check WebSocket delivery only; no codec or mic.
        connection.add([0xFA, 0x10, 0x00]);
        connection.add(
          jsonEncode({'type': 'tts', 'session_id': id, 'state': 'stop'}),
        );
      }
    });
  }

  Future<void> close() async {
    if (!releaseHello.isCompleted) releaseHello.complete();
    await server.close(force: true);
    await Future.wait(
      sockets.values.map((socket) async {
        await socket.close().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
      }),
    );
  }
}

Matcher _failure(XiaozhiConnectionFailure kind) =>
    isA<XiaozhiConnectionException>().having((e) => e.failure, 'failure', kind);

Future<XiaozhiConnectionFailure?> _dialWithDefaultTrust(String url) async {
  final client = XiaozhiService(
    websocketUrl: url,
    macAddress: 'a',
    token: _fixtureTokens['a']!,
    audio: _FixtureAudio(),
    retryDelays: const [],
  );
  try {
    await client.connect();
    return null;
  } on XiaozhiConnectionException catch (error) {
    return error.failure;
  } finally {
    await client.dispose();
  }
}

// Capture only a String; the test closure itself owns HTTP server handles.
Future<XiaozhiConnectionFailure?> _dialInFreshIsolate(String url) =>
    Isolate.run(() => _dialWithDefaultTrust(url));

void main() {
  late _Certificates certs;
  late _Fixture server;
  setUpAll(() async {
    certs = await _Certificates.generate();
    addTearDown(() => certs.folder.delete(recursive: true));
    server = await _Fixture.start(certs);
    // Dart maintains a separate default trust context for each isolate.
    // This CA is generated for this test; the app and OS trust are untouched.
    SecurityContext.defaultContext.setTrustedCertificatesBytes(
      await File(certs.path('root.pem')).readAsBytes(),
    );
  });
  tearDownAll(() async => server.close());

  XiaozhiService client(
    String profile, {
    String? token,
    _FixtureAudio? audio,
    List<Duration> retries = const [],
    Duration timeout = const Duration(seconds: 4),
  }) => XiaozhiService(
    websocketUrl: server.url(),
    macAddress: profile,
    token: token ?? _fixtureTokens[profile]!,
    audio: audio ?? _FixtureAudio(),
    retryDelays: retries,
    connectionTimeout: timeout,
  );

  test(
    'native TLS rejects an untrusted CA, then a wrong hostname even with a trusted CA',
    () async {
      final requests = server.requests;
      final goodHost = server.url();
      // Different isolate does not inherit the fixture trust.
      final untrusted = await _dialInFreshIsolate(goodHost);
      expect(untrusted, XiaozhiConnectionFailure.unavailable);
      expect(
        await _dialWithDefaultTrust(server.url(host: '127.0.0.1')),
        XiaozhiConnectionFailure.unavailable,
      );
      expect(
        server.requests,
        requests,
        reason: 'No HTTP upgrade before successful TLS validation',
      );
    },
  );

  test(
    'native WSS auth rejects a synthetic invalid token without retry',
    () async {
      final rejected = server.rejected;
      final originalRequests = server.requests;
      final service = client(
        'a',
        token: 'synthetic-invalid',
        retries: const [Duration(milliseconds: 30)],
      );
      addTearDown(service.dispose);
      await expectLater(
        service.connect(),
        throwsA(_failure(XiaozhiConnectionFailure.unauthorized)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.requests, originalRequests + 1);
      expect(server.rejected, rejected + 1);
      expect(service.isConnected, isFalse);
    },
  );

  test(
    'native WSS hello gates readiness and keeps text, session, and binary framed on the selected profile',
    () async {
      final audio = _FixtureAudio();
      final a = client('a', audio: audio);
      addTearDown(a.dispose);
      final text = <Object?>[];
      a.addListener((event) {
        if (event.type == XiaozhiServiceEventType.textMessage)
          text.add(event.data);
      });
      final online = a.connect();
      await server.helloReceived.future.timeout(const Duration(seconds: 3));
      expect(a.isConnected, isFalse);
      await expectLater(
        a.sendTextMessage('early'),
        throwsA(_failure(XiaozhiConnectionFailure.unavailable)),
      );
      server.releaseHello.complete();
      await online;
      expect(a.isConnected, isTrue);
      final hello = server.observedHello['a']!;
      expect(hello['version'], 1);
      expect(hello['transport'], 'websocket');
      expect(hello['audio_params'], {
        'format': 'opus',
        'sample_rate': 16000,
        'channels': 1,
        'frame_duration': 60,
      });
      expect(
        await a
            .sendTextMessage('synthetic text A')
            .timeout(const Duration(seconds: 3)),
        'reply-session-a-1',
      );
      expect(text, ['reply-session-a-1']);
      expect(await audio.downlink.future.timeout(const Duration(seconds: 3)), [
        0xFA,
        0x10,
        0x00,
      ]);
      expect(server.observedDetect['a']?['session_id'], 'session-a-1');
      await a.dispose();
      expect(a.isConnected, isFalse);

      final priorB = server.accepted['b'] ?? 0;
      final b = client('b');
      addTearDown(b.dispose);
      await b.connect();
      expect(
        await b
            .sendTextMessage('synthetic text B')
            .timeout(const Duration(seconds: 3)),
        'reply-session-b-${priorB + 1}',
      );
      expect(
        server.observedDetect['b']?['session_id'],
        'session-b-${priorB + 1}',
      );
      expect(server.badHeaders, isZero);
    },
  );

  test(
    'native valid TLS is not ready without hello or without a session ID',
    () async {
      final silent = client('silent', timeout: const Duration(seconds: 1));
      final missing = client('missing-id');
      addTearDown(silent.dispose);
      addTearDown(missing.dispose);
      await expectLater(
        silent.connect(),
        throwsA(_failure(XiaozhiConnectionFailure.timedOut)),
      );
      await expectLater(
        missing.connect(),
        throwsA(_failure(XiaozhiConnectionFailure.protocol)),
      );
      expect(silent.isConnected, isFalse);
      expect(missing.isConnected, isFalse);
    },
  );

  test(
    'native HTTPS OTA polls and enrolls, then native WSS uses distinct IDs',
    () async {
      final session = XiaozhiOtaSession(
        pollInterval: const Duration(milliseconds: 5),
      );
      final codes = <String>[];
      final result = await session.enroll(
        Uri.parse('https://localhost:${server.server.port}/xiaozhi/ota/'),
        _otaIdentity,
        onCode: codes.add,
      );
      expect(codes, ['003146']);
      expect(server.otaChecks, 2);
      expect(server.otaPolls, 2);
      final transport = XiaozhiService(
        websocketUrl: result.websocket.toString(),
        macAddress: result.identity.deviceId,
        token: result.token,
        clientId: result.identity.clientId,
        audio: _FixtureAudio(),
        retryDelays: const [],
      );
      addTearDown(transport.dispose);
      await transport.connect();
      expect(transport.isConnected, isTrue);
      expect(server.accepted[_otaIdentity.deviceId], 1);
      expect(
        await transport.sendTextMessage('synthetic OTA text'),
        'reply-session-${_otaIdentity.deviceId}-1',
      );
      expect(server.badHeaders, 0);
    },
  );

  test('native HTTPS and native WSS each refuse same-host redirects', () async {
    final port = server.server.port;
    final previous = server.requests;
    final ota = XiaozhiOtaSession();
    await expectLater(
      ota.enroll(
        Uri.parse('https://localhost:$port/redirect/ota'),
        _otaIdentity,
        onCode: (_) => fail('redirect has no code'),
      ),
      throwsA(isA<XiaozhiOtaException>()),
    );
    final service = XiaozhiService(
      websocketUrl: 'wss://localhost:$port/redirect/wss',
      macAddress: _otaIdentity.deviceId,
      clientId: _otaIdentity.clientId,
      token: _otaToken,
      audio: _FixtureAudio(),
      retryDelays: const [],
    );
    addTearDown(service.dispose);
    await expectLater(
      service.connect(),
      throwsA(_failure(XiaozhiConnectionFailure.unavailable)),
    );
    expect(server.requests, previous + 2);
    expect(server.redirectSinkRequests, 0);
  });

  test(
    'native WSS reconnect takes a new session and explicit disposal stops dialing',
    () async {
      final previous = server.accepted['b'] ?? 0;
      final b = client('b', retries: const [Duration(milliseconds: 40)]);
      addTearDown(b.dispose);
      final reconnected = Completer<void>();
      var readyCount = 0;
      b.addListener((event) {
        if (event.type == XiaozhiServiceEventType.connected &&
            ++readyCount == 2) {
          reconnected.complete();
        }
      });
      await b.connect();
      await server.sockets['b']!.close(1011);
      await reconnected.future.timeout(const Duration(seconds: 4));
      expect(
        await b
            .sendTextMessage('after reconnect')
            .timeout(const Duration(seconds: 3)),
        'reply-session-b-${previous + 2}',
      );
      await b.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.accepted['b'], previous + 2);
    },
  );
}
