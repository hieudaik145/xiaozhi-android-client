import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

const defaultXiaozhiOtaUrl = String.fromEnvironment('ROBOTAI_XIAOZHI_OTA_URL');

class XiaozhiOtaException implements Exception {
  const XiaozhiOtaException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Random app-install aliases, not the phone's MAC, OS ID, or a hardware serial.
class XiaozhiOtaIdentity {
  const XiaozhiOtaIdentity(this.deviceId, this.clientId);
  final String deviceId;
  final String clientId;
  static const storageKey = 'robotai.xiaozhi.otaIdentity.v1';

  static Future<XiaozhiOtaIdentity> load() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(storageKey);
    if (stored != null) {
      try {
        final parts = stored.split('/');
        if (parts.length == 2 &&
            RegExp(
              r'^[0-9a-f][26ae](?::[0-9a-f]{2}){5}$',
            ).hasMatch(parts.first) &&
            RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
            ).hasMatch(parts.last)) {
          return XiaozhiOtaIdentity(parts.first, parts.last);
        }
      } on FormatException {
        // Fall through; don't rotate an already enrolled identity on read errors.
      }
      throw const XiaozhiOtaException('Không đọc được định danh OTA đã lưu.');
    }
    final random = const Uuid().v4().replaceAll('-', '');
    final first = (int.parse(random.substring(0, 2), radix: 16) & 0xfc) | 2;
    final rest = [
      first.toRadixString(16).padLeft(2, '0'),
      for (var i = 2; i < 12; i += 2) random.substring(i, i + 2),
    ];
    final identity = XiaozhiOtaIdentity(rest.join(':'), const Uuid().v4());
    if (!await prefs.setString(
      storageKey,
      '${identity.deviceId}/${identity.clientId}',
    )) {
      throw const XiaozhiOtaException('Không thể lưu định danh thiết bị OTA.');
    }
    return identity;
  }
}

class XiaozhiOtaEnrollment {
  const XiaozhiOtaEnrollment({
    required this.otaEndpoint,
    required this.websocket,
    required this.token,
    required this.identity,
  });

  final Uri otaEndpoint;
  final Uri websocket;
  final String token;
  final XiaozhiOtaIdentity identity;
}

/// Owns a single attempt. Never follows redirects or logs response material.
class XiaozhiOtaSession {
  static const _appVersion = '2.0.10';

  XiaozhiOtaSession({
    http.Client Function()? clientFactory,
    this.pollInterval = const Duration(seconds: 5),
    this.waitTimeout = const Duration(minutes: 10),
    this.requestTimeout = const Duration(seconds: 15),
  }) : _clientFactory = clientFactory ?? http.Client.new;

  final http.Client Function() _clientFactory;
  final Duration pollInterval;
  final Duration waitTimeout;
  final Duration requestTimeout;
  final _stop = Completer<void>();
  http.Client? _client;
  bool _started = false;
  bool _expired = false;

  static const _invalidOta = XiaozhiOtaException(
    'Nhập URL OTA đầy đủ dùng HTTPS, không chứa thông tin đăng nhập, query hoặc fragment.',
  );
  static const _invalidWs = XiaozhiOtaException(
    'OTA không cấp đủ cấu hình WSS an toàn trên cùng máy chủ. Chưa lưu hồ sơ.',
  );
  static const _network = XiaozhiOtaException(
    'Không liên lạc được máy chủ OTA. Kiểm tra mạng, URL và chứng chỉ rồi thử lại.',
  );
  static const _pendingTimeout = XiaozhiOtaException(
    'Hết thời gian chờ kích hoạt. Bạn có thể thử lại với cùng định danh thiết bị.',
  );
  static const _cancelled = XiaozhiOtaException('Đã hủy kích hoạt OTA.');

  static bool _safe(Uri uri, String scheme) =>
      uri.scheme == scheme &&
      uri.host.isNotEmpty &&
      !uri.authority.contains('@') &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.port <= 65535 &&
      uri.pathSegments.any((segment) => segment.isNotEmpty) &&
      !uri.pathSegments.any(
        (segment) =>
            segment == '.' ||
            segment == '..' ||
            segment.contains('/') ||
            segment.contains(r'\'),
      );

  static Uri parseEndpoint(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !_safe(uri, 'https') ||
        uri.pathSegments.where((s) => s.isNotEmpty).last == 'activate') {
      throw _invalidOta;
    }
    return uri.replace(path: '${uri.path.replaceFirst(RegExp(r'/+$'), '')}/');
  }

  static Uri trustedWebsocket(Uri ota, String url, String token) {
    final ws = Uri.tryParse(url);
    if (ws == null ||
        !_safe(ws, 'wss') ||
        ota.host != ws.host ||
        (ota.hasPort ? ota.port : 443) != (ws.hasPort ? ws.port : 443) ||
        ws.path.startsWith(ota.path) ||
        '${ws.path}/' == ota.path ||
        token.isEmpty ||
        token.length > 4096 ||
        !RegExp(r'^[\x21-\x7e]+$').hasMatch(token)) {
      throw _invalidWs;
    }
    return ws;
  }

  void cancel() {
    if (!_stop.isCompleted) _stop.complete();
    _client?.close();
    _client = null;
  }

  XiaozhiOtaException get _stopped => _expired ? _pendingTimeout : _cancelled;
  void _ensureRunning() {
    if (_stop.isCompleted) throw _stopped;
  }

  Future<T> _interruptible<T>(Future<T> work) =>
      Future.any<T>([work, _stop.future.then<T>((_) => throw _stopped)]);

  Future<({int status, Map<String, dynamic>? response})> _post(
    Uri uri,
    XiaozhiOtaIdentity identity, {
    Map<String, dynamic>? body,
    bool parseJson = false,
  }) async {
    _ensureRunning();
    final client = _clientFactory();
    _client = client;
    try {
      return await _interruptible(
        Future(() async {
          final request =
              http.Request('POST', uri)
                ..followRedirects = false
                ..headers.addAll({
                  'Device-Id': identity.deviceId,
                  'Client-Id': identity.clientId,
                  'User-Agent': 'RobotAI/$_appVersion',
                  'Accept-Language': 'vi-VN',
                  'Content-Type': 'application/json',
                });
          if (body != null) request.body = jsonEncode(body);
          final reply = await client.send(request);
          if (!parseJson || reply.statusCode != 200) {
            return (status: reply.statusCode, response: null);
          }
          final bytes = <int>[];
          await for (final chunk in reply.stream) {
            if (bytes.length + chunk.length > 65536) {
              throw const XiaozhiOtaException('Phản hồi OTA vượt giới hạn.');
            }
            bytes.addAll(chunk);
          }
          final decoded = jsonDecode(utf8.decode(bytes));
          if (decoded is! Map<String, dynamic>) {
            throw const XiaozhiOtaException(
              'Máy chủ gửi phản hồi OTA không hợp lệ.',
            );
          }
          return (status: reply.statusCode, response: decoded);
        }).timeout(requestTimeout),
      );
    } on FormatException {
      throw const XiaozhiOtaException('Máy chủ gửi phản hồi OTA không hợp lệ.');
    } on XiaozhiOtaException {
      rethrow;
    } on Exception {
      _ensureRunning();
      throw _network;
    } finally {
      if (identical(_client, client)) {
        client.close();
        _client = null;
      }
    }
  }

  Map<String, dynamic> _report(XiaozhiOtaIdentity identity) => {
    'version': 2,
    'language': 'vi-VN',
    'mac_address': identity.deviceId,
    'uuid': identity.clientId,
    'application': {'name': 'RobotAI', 'version': _appVersion},
    // A Xiaozhi-compatible board profile, not real firmware or phone inventory.
    'board': {
      'type': 'bread-compact-wifi',
      'name': 'RobotAI Mobile',
      'mac': identity.deviceId,
    },
  };

  Future<XiaozhiOtaEnrollment> enroll(
    Uri endpoint,
    XiaozhiOtaIdentity identity, {
    required void Function(String code) onCode,
  }) async {
    if (_started)
      throw StateError('Mỗi lần kích hoạt cần một phiên đăng ký mới.');
    _started = true;
    final ota = parseEndpoint(endpoint.toString());
    final activate = ota.resolve('activate');
    final timer = Timer(waitTimeout, () {
      _expired = true;
      cancel();
    });
    try {
      var codeShown = false;
      var checkIn = true;
      while (true) {
        try {
          if (checkIn) {
            final reply = await _post(
              ota,
              identity,
              body: _report(identity),
              parseJson: true,
            );
            if (reply.status != 200) {
              if (reply.status == 429 || reply.status >= 500) throw _network;
              throw XiaozhiOtaException(
                'Máy chủ từ chối yêu cầu OTA (HTTP ${reply.status}).',
              );
            }
            final data = reply.response!;
            final activation = data['activation'];
            if (activation != null && activation is! Map<String, dynamic>) {
              throw const XiaozhiOtaException(
                'Phản hồi kích hoạt OTA không hợp lệ.',
              );
            }
            final pending = (activation as Map<String, dynamic>?)?['code'];
            if (pending != null && pending != '') {
              final code =
                  pending is String || pending is int ? '$pending' : '';
              if (!RegExp(r'^[0-9]{1,6}$').hasMatch(code)) {
                throw const XiaozhiOtaException(
                  'Máy chủ gửi mã kích hoạt không hợp lệ.',
                );
              }
              onCode(code.padLeft(6, '0'));
              codeShown = true;
              checkIn = false;
            } else {
              if (data.containsKey('error') ||
                  (activation is Map<String, dynamic> &&
                      (activation['challenge'] != null ||
                          activation['message'] != null))) {
                throw const XiaozhiOtaException(
                  'Máy chủ chưa cấp được mã hoặc cấu hình kích hoạt.',
                );
              }
              final ws = data['websocket'];
              if (ws is! Map<String, dynamic> ||
                  ws['url'] is! String ||
                  ws['token'] is! String) {
                throw _invalidWs;
              }
              final token = ws['token'] as String;
              return XiaozhiOtaEnrollment(
                otaEndpoint: ota,
                websocket: trustedWebsocket(ota, ws['url'] as String, token),
                token: token,
                identity: identity,
              );
            }
          } else {
            final poll = await _post(activate, identity);
            if (poll.status == 200) {
              checkIn = true;
              continue;
            }
            if (poll.status != 202 && poll.status != 429 && poll.status < 500) {
              throw XiaozhiOtaException(
                'Máy chủ từ chối kiểm tra kích hoạt (HTTP ${poll.status}).',
              );
            }
          }
        } on XiaozhiOtaException catch (error) {
          // Retry transient failures only after the user knows their code.
          if (!codeShown || !identical(error, _network)) rethrow;
        }
        final delay = Completer<void>();
        final tick = Timer(pollInterval, delay.complete);
        try {
          await _interruptible(delay.future);
        } finally {
          tick.cancel();
        }
      }
    } finally {
      timer.cancel();
      cancel();
    }
  }
}
