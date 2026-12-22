import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

enum XiaozhiConnectionState {
  disconnected,
  connecting,
  awaitingHello,
  ready,
  failed,
}

enum XiaozhiConnectionFailure {
  invalidEndpoint,
  unauthorized,
  timedOut,
  unavailable,
  cancelled,
  protocol,
  httpRejected,
  closedBeforeHello,
  tls,
  helloMissing,
  checkInProgress,
}

class XiaozhiConnectionException implements Exception {
  const XiaozhiConnectionException(this.failure);
  final XiaozhiConnectionFailure failure;

  @override
  String toString() => switch (failure) {
    XiaozhiConnectionFailure.invalidEndpoint =>
      'Địa chỉ Xiaozhi không hợp lệ. Dùng WSS khi có thông tin xác thực.',
    XiaozhiConnectionFailure.unauthorized =>
      'Xiaozhi từ chối thiết bị hoặc token này.',
    XiaozhiConnectionFailure.timedOut =>
      'Xiaozhi chưa mở phiên trong thời gian chờ.',
    XiaozhiConnectionFailure.unavailable => 'Xiaozhi hiện không khả dụng.',
    XiaozhiConnectionFailure.cancelled => 'Đã hủy kết nối Xiaozhi.',
    XiaozhiConnectionFailure.protocol =>
      'Phản hồi phiên Xiaozhi không tương thích.',
    XiaozhiConnectionFailure.httpRejected =>
      'Máy chủ từ chối mở kết nối WebSocket.',
    XiaozhiConnectionFailure.closedBeforeHello =>
      'Máy chủ đóng WebSocket trước khi gửi gói chào Xiaozhi.',
    XiaozhiConnectionFailure.tls =>
      'Không thể xác minh kết nối TLS của Xiaozhi.',
    XiaozhiConnectionFailure.helloMissing =>
      'Máy chủ mở WebSocket nhưng chưa gửi hello.',
    XiaozhiConnectionFailure.checkInProgress =>
      'Đang kiểm tra kết nối Xiaozhi. Hãy dừng hoặc chờ kiểm tra xong.',
  };
}

typedef XiaozhiSocketOpener =
    Future<WebSocketChannel> Function(
      Uri endpoint,
      Map<String, String> headers,
    );

/// Keep Dart's native handshake and TLS validation, but do not forward
/// credentials to redirected URLs, even on the same host.
class _NoRedirectWebSocketClient implements HttpClient {
  final _delegate =
      HttpClient()..connectionTimeout = const Duration(seconds: 8);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      (await _delegate.openUrl(method, url))..followRedirects = false;

  @override
  void close({bool force = false}) => _delegate.close(force: force);

  // WebSocket.connect uses only openUrl on the supplied client.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class XiaozhiWebSocketManager {
  XiaozhiWebSocketManager({
    required this.deviceId,
    this.clientId,
    required this.onState,
    required this.onMessage,
    XiaozhiSocketOpener? openSocket,
    this.checkOnly = false,
    this.timeout = const Duration(seconds: 10),
    this.retryDelays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
    ],
  }) : _customOpener = openSocket;

  final String deviceId;
  final String? clientId;
  final void Function(XiaozhiConnectionState, XiaozhiConnectionException?)
  onState;
  final void Function(Object?) onMessage;
  final Duration timeout;
  final List<Duration> retryDelays;
  final bool checkOnly;
  final XiaozhiSocketOpener? _customOpener;
  _NoRedirectWebSocketClient? _dialClient;
  final _pending = <Future<void>>{};
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Completer<String>? _hello;
  Completer<void>? _connection;
  Timer? _retry;
  int _generation = 0;
  int _retries = 0;
  String? sessionId;
  XiaozhiConnectionState state = XiaozhiConnectionState.disconnected;

  Future<WebSocketChannel> _openNative(
    Uri endpoint,
    Map<String, String> headers,
  ) async {
    final client = _dialClient = _NoRedirectWebSocketClient();
    try {
      final socket = await WebSocket.connect(
        endpoint.toString(),
        headers: headers,
        customClient: client,
      );
      return IOWebSocketChannel(socket);
    } finally {
      if (identical(_dialClient, client)) _dialClient = null;
      client.close();
    }
  }

  void _cancelDial() {
    final client = _dialClient;
    _dialClient = null;
    client?.close(force: true);
  }

  void _track(Future<void> work) {
    final settled = work.catchError((Object _) {});
    _pending.add(settled);
    unawaited(settled.then((_) => _pending.remove(settled)));
  }

  // Call after disconnect. A late opener must close its channel before a
  // replacement with the same device identity may leave the activity gate.
  void releaseWhenQuiescent(void Function() release) {
    if (_pending.isEmpty) {
      release();
    } else {
      unawaited(_waitForQuiescence().then((_) => release()));
    }
  }

  Future<void> _waitForQuiescence() async {
    while (_pending.isNotEmpty) {
      await Future.wait(List.of(_pending));
    }
  }

  bool get isReady =>
      state == XiaozhiConnectionState.ready && sessionId != null;

  void _set(XiaozhiConnectionState next, [XiaozhiConnectionException? error]) {
    state = next;
    onState(next, error);
  }

  static Uri endpointFor(String url, String token) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasQuery ||
        !(uri.scheme == 'wss' || (uri.scheme == 'ws' && token.isEmpty))) {
      throw const XiaozhiConnectionException(
        XiaozhiConnectionFailure.invalidEndpoint,
      );
    }
    return uri;
  }

  Future<void> connect(String url, String token) {
    if (isReady) return Future.value();
    final pending = _connection;
    if (pending != null) return pending.future;
    _retry?.cancel();
    return _begin(url, token);
  }

  Future<void> _begin(String url, String token) {
    final ready = Completer<void>();
    _connection = ready;
    final epoch = ++_generation;
    _track(_attempt(url, token, epoch, ready));
    return ready.future;
  }

  Future<void> _attempt(
    String url,
    String token,
    int epoch,
    Completer<void> ready,
  ) async {
    try {
      final uri = endpointFor(url, token);
      _set(XiaozhiConnectionState.connecting);
      if (epoch != _generation) return;
      final opener = _customOpener ?? _openNative;
      final dial = opener(uri, {
        'device-id': deviceId,
        'client-id': clientId ?? deviceId,
        'protocol-version': '1',
        if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      }).then((socket) async {
        if (epoch != _generation) {
          await _closeSocket(socket);
          throw const XiaozhiConnectionException(
            XiaozhiConnectionFailure.cancelled,
          );
        }
        return socket;
      });
      _track(dial.then<void>((_) {}));
      final socket = await dial.timeout(timeout);
      if (epoch != _generation) {
        await _closeSocket(socket);
        return;
      }
      _channel = socket;
      final hello = Completer<String>();
      _hello = hello;
      final verified = hello.future.timeout(
        timeout,
        onTimeout:
            () =>
                throw XiaozhiConnectionException(
                  checkOnly
                      ? XiaozhiConnectionFailure.helloMissing
                      : XiaozhiConnectionFailure.timedOut,
                ),
      );
      _set(XiaozhiConnectionState.awaitingHello);
      _sub = socket.stream.listen(
        (packet) => _receive(epoch, packet),
        onError: (Object _) => _lost(epoch, url, token),
        onDone: () => _lost(epoch, url, token),
      );
      try {
        socket.sink.add(
          jsonEncode({
            'type': 'hello',
            'version': 1,
            'transport': 'websocket',
            'audio_params': {
              'format': 'opus',
              'sample_rate': 16000,
              'channels': 1,
              'frame_duration': 60,
            },
          }),
        );
      } catch (_) {
        _rejectHello(XiaozhiConnectionFailure.unavailable);
      }
      final id = await verified;
      if (epoch != _generation) return;
      _hello = null;
      sessionId = id;
      _retries = 0;
      _set(XiaozhiConnectionState.ready);
      if (!ready.isCompleted) ready.complete();
    } catch (error) {
      if (epoch != _generation) return;
      ++_generation;
      _cancelDial();
      final kind = switch (error) {
        XiaozhiConnectionException(:final failure) => failure,
        WebSocketException(httpStatusCode: 401 || 403) =>
          XiaozhiConnectionFailure.unauthorized,
        WebSocketException(:final httpStatusCode)
            when checkOnly && httpStatusCode != null =>
          XiaozhiConnectionFailure.httpRejected,
        TlsException() when checkOnly => XiaozhiConnectionFailure.tls,
        TimeoutException() => XiaozhiConnectionFailure.timedOut,
        _ => XiaozhiConnectionFailure.unavailable,
      };
      await _teardown();
      if (epoch + 1 != _generation) return;
      final safeError = XiaozhiConnectionException(kind);
      _set(XiaozhiConnectionState.failed, safeError);
      if (!ready.isCompleted) ready.completeError(safeError);
      if (kind == XiaozhiConnectionFailure.unavailable ||
          kind == XiaozhiConnectionFailure.timedOut) {
        _schedule(url, token);
      }
    } finally {
      if (identical(_connection, ready)) _connection = null;
    }
  }

  void _receive(int epoch, Object? packet) {
    if (epoch != _generation) return;
    if (packet is String) {
      final Object? decoded;
      try {
        decoded = jsonDecode(packet);
      } on FormatException {
        return;
      }
      if (decoded is! Map<String, dynamic>) return;
      if (state == XiaozhiConnectionState.awaitingHello) {
        final id = decoded['session_id'];
        if (decoded['type'] == 'hello' &&
            id is String &&
            id.trim().isNotEmpty &&
            (decoded['transport'] == null ||
                decoded['transport'] == 'websocket')) {
          final hello = _hello;
          if (hello != null && !hello.isCompleted) hello.complete(id);
        } else if (decoded['type'] == 'hello') {
          _rejectHello(XiaozhiConnectionFailure.protocol);
        }
        return;
      }
      if (!checkOnly &&
          isReady &&
          (decoded['session_id'] == null ||
              decoded['session_id'] == sessionId)) {
        onMessage(decoded);
      }
    } else if (!checkOnly && isReady && packet is List<int>) {
      onMessage(packet);
    }
  }

  void _rejectHello(XiaozhiConnectionFailure kind) {
    final hello = _hello;
    if (hello != null && !hello.isCompleted) {
      hello.completeError(XiaozhiConnectionException(kind));
    }
  }

  void _lost(int epoch, String url, String token) {
    if (epoch != _generation) return;
    final unauthorized = const [1008, 4401, 4403].contains(_channel?.closeCode);
    if (!isReady) {
      _rejectHello(
        unauthorized
            ? (checkOnly
                ? XiaozhiConnectionFailure.closedBeforeHello
                : XiaozhiConnectionFailure.unauthorized)
            : checkOnly
            ? XiaozhiConnectionFailure.helloMissing
            : XiaozhiConnectionFailure.unavailable,
      );
      return;
    }
    ++_generation;
    _track(_teardown());
    final failure =
        unauthorized
            ? XiaozhiConnectionFailure.unauthorized
            : XiaozhiConnectionFailure.unavailable;
    _set(XiaozhiConnectionState.failed, XiaozhiConnectionException(failure));
    if (!unauthorized) _schedule(url, token);
  }

  void _schedule(String url, String token) {
    if (_retry?.isActive == true || _retries >= retryDelays.length) return;
    final delay = retryDelays[_retries++];
    _retry = Timer(delay, () {
      _retry = null;
      unawaited(_begin(url, token).catchError((Object _) {}));
    });
  }

  void send(Object frame) {
    final channel = _channel;
    if (!isReady || channel == null) {
      throw const XiaozhiConnectionException(
        XiaozhiConnectionFailure.unavailable,
      );
    }
    try {
      channel.sink.add(frame);
    } catch (_) {
      throw const XiaozhiConnectionException(
        XiaozhiConnectionFailure.unavailable,
      );
    }
  }

  static Future<void> _closeSocket(WebSocketChannel socket) async {
    try {
      await socket.sink.close(1000).timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  Future<void> _teardown() async {
    final sub = _sub;
    final socket = _channel;
    _sub = null;
    _channel = null;
    _hello = null;
    sessionId = null;
    final close = socket == null ? null : _closeSocket(socket);
    try {
      await sub?.cancel().timeout(const Duration(seconds: 2));
    } catch (_) {
      // Closing the socket is still required if stream cancellation stalls.
    } finally {
      await close;
    }
  }

  Future<void> disconnect() async {
    ++_generation;
    _cancelDial();
    _retry?.cancel();
    _retry = null;
    _retries = 0;
    _rejectHello(XiaozhiConnectionFailure.cancelled);
    final pending = _connection;
    _connection = null;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(
        const XiaozhiConnectionException(XiaozhiConnectionFailure.cancelled),
      );
    }
    _set(XiaozhiConnectionState.disconnected);
    await _teardown();
  }
}
