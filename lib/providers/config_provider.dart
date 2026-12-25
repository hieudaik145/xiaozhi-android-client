import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';
import '../models/xiaozhi_config.dart';
import '../services/credential_store.dart';
import '../services/xiaozhi_ota_service.dart';

class XiaozhiProfileChanged implements Exception {
  const XiaozhiProfileChanged();
}

class ConfigProvider extends ChangeNotifier {
  static const _xiaozhiKey = 'xiaozhiConfigs';
  static const voiceHomeProfileKey = 'robotai.voiceHome.profile.v1';
  static const voiceHomeAutoListenKey = 'robotai.voiceHome.autoListen.v1';
  final CredentialStore _credentials;
  final List<XiaozhiConfig> _xiaozhiConfigs = [];
  String? selectedVoiceHomeId;
  bool _isLoaded = false;
  bool _loadFailed = false;
  bool _disposed = false;
  late final Future<void> initialized;
  Future<void> _writes = Future.value();

  ConfigProvider({CredentialStore? credentials})
    : _credentials = credentials ?? const PlatformCredentialStore() {
    initialized = _loadConfigs();
  }

  List<XiaozhiConfig> get xiaozhiConfigs => List.unmodifiable(_xiaozhiConfigs);
  bool get isLoaded => _isLoaded;
  bool get loadFailed => _loadFailed;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  String _key(String group, String id) => 'robotai.$group.$id';
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  static Map<String, dynamic> _map(String value) =>
      jsonDecode(value) as Map<String, dynamic>;

  Future<void> _save(
    SharedPreferences prefs,
    String group,
    Iterable<Map<String, dynamic>> metadata,
  ) async {
    if (!await prefs.setStringList(group, metadata.map(jsonEncode).toList())) {
      throw StateError('Không thể lưu cài đặt hồ sơ.');
    }
  }

  // Only read Xiaozhi. Retired provider preferences/keychain entries are
  // intentionally neither inspected, migrated nor deleted on upgrade.
  Future<List<XiaozhiConfig>> _loadXiaozhi(SharedPreferences prefs) async {
    final originals = (prefs.getStringList(_xiaozhiKey) ?? []).map(_map);
    final profiles = <XiaozhiConfig>[];
    final metadata = <Map<String, dynamic>>[];
    var migrated = false;
    for (final input in originals) {
      final clean = Map<String, dynamic>.from(input);
      final key = _key(_xiaozhiKey, clean['id'] as String);
      final oldToken = clean.remove('token');
      var token = await _credentials.read(key);
      if (input.containsKey('token')) {
        migrated = true;
        if (token == null &&
            oldToken is String &&
            oldToken.isNotEmpty &&
            oldToken != 'test-token') {
          await _credentials.write(key, oldToken);
          token = oldToken;
        }
      }
      metadata.add(clean);
      profiles.add(XiaozhiConfig.fromJson({...clean, 'token': token ?? ''}));
    }
    // Remove only legacy Xiaozhi plaintext after secure writes have succeeded.
    if (migrated) await _save(prefs, _xiaozhiKey, metadata);
    return profiles;
  }

  Future<void> _loadConfigs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _xiaozhiConfigs.addAll(await _loadXiaozhi(prefs));
      selectedVoiceHomeId = prefs.getString(voiceHomeProfileKey);
    } catch (_) {
      // Fail closed; profiles cannot be replaced while secure storage is locked.
      _loadFailed = true;
    } finally {
      _isLoaded = true;
      _changed();
    }
  }

  Future<void> _serial(Future<void> Function() action) {
    final operation = _writes.then((_) async {
      await initialized;
      if (_loadFailed)
        throw StateError('Kho hồ sơ an toàn hiện không khả dụng.');
      await action();
    });
    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return operation;
  }

  Future<void> _put<T>(
    List<T> items,
    String group,
    String id,
    T entry,
    String secret,
    String Function(T) getId,
    Map<String, dynamic> Function(T) serialize, {
    required bool create,
    Future<void> Function(SharedPreferences, T?)? beforeWrite,
  }) => _serial(() async {
    final index = items.indexWhere((item) => getId(item) == id);
    if (!create && index < 0) throw StateError('Không tìm thấy hồ sơ.');
    final prefs = await SharedPreferences.getInstance();
    await beforeWrite?.call(prefs, index < 0 ? null : items[index]);
    final key = _key(group, id);
    final previous = await _credentials.read(key);
    if (secret.isEmpty) {
      await _credentials.delete(key);
    } else {
      await _credentials.write(key, secret);
    }
    final next = List<T>.of(items);
    if (create) {
      next.add(entry);
    } else {
      next[index] = entry;
    }
    try {
      await _save(prefs, group, next.map(serialize));
    } catch (_) {
      if (previous == null) {
        await _credentials.delete(key);
      } else {
        await _credentials.write(key, previous);
      }
      rethrow;
    }
    items
      ..clear()
      ..addAll(next);
    _changed();
  });

  Future<void> _delete<T>(
    List<T> items,
    String group,
    String id,
    String Function(T) getId,
    Map<String, dynamic> Function(T) serialize, {
    T? expected,
  }) => _serial(() async {
    // Recheck after any earlier profile writes in this queue finish.
    if (expected != null &&
        !identical(
          items.where((item) => getId(item) == id).firstOrNull,
          expected,
        )) {
      throw const XiaozhiProfileChanged();
    }
    final next = items.where((item) => getId(item) != id).toList();
    if (next.length == items.length) return;
    final prefs = await SharedPreferences.getInstance();
    await _save(prefs, group, next.map(serialize));
    try {
      await _credentials.delete(_key(group, id));
    } catch (_) {
      await _save(prefs, group, items.map(serialize));
      rethrow;
    }
    items
      ..clear()
      ..addAll(next);
    _changed();
  });

  void _validateEndpoint(String value, Set<String> schemes, String message) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.host.isEmpty ||
        !schemes.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError(message);
    }
  }

  Future<void> addXiaozhiConfig(
    String name,
    String websocketUrl, {
    String? customMacAddress,
    String token = '',
    String? clientId,
  }) async {
    _validateEndpoint(
      websocketUrl,
      token.isEmpty ? {'ws', 'wss'} : {'wss'},
      'Dùng URL WebSocket không chứa thông tin đăng nhập hoặc tham số truy vấn.',
    );
    final config = XiaozhiConfig(
      id: const Uuid().v4(),
      name: name,
      websocketUrl: websocketUrl,
      macAddress: customMacAddress ?? await _getDeviceMacAddress(),
      token: token,
      clientId: clientId,
    );
    await _putXiaozhi(config, create: true);
  }

  Future<void> saveXiaozhiEnrollment(XiaozhiOtaEnrollment enrollment) async {
    await initialized;
    final ota = XiaozhiOtaSession.parseEndpoint(
      enrollment.otaEndpoint.toString(),
    );
    final ws = XiaozhiOtaSession.trustedWebsocket(
      ota,
      enrollment.websocket.toString(),
      enrollment.token,
    );
    final previous =
        _xiaozhiConfigs
            .where((item) => item.otaEndpoint == ota.toString())
            .firstOrNull;
    await _putXiaozhi(
      XiaozhiConfig(
        id: previous?.id ?? const Uuid().v4(),
        name:
            previous?.name ??
            (ota.toString() == defaultXiaozhiOtaUrl
                ? 'Xiaozhi'
                : 'Xiaozhi · ${ota.host}'),
        websocketUrl: ws.toString(),
        macAddress: enrollment.identity.deviceId,
        clientId: enrollment.identity.clientId,
        otaEndpoint: ota.toString(),
        token: enrollment.token,
      ),
      create: previous == null,
    );
  }

  Future<void> selectVoiceHomeProfile(XiaozhiConfig expected) =>
      _serial(() async {
        final current =
            _xiaozhiConfigs.where((p) => p.id == expected.id).firstOrNull;
        if (!identical(current, expected)) throw const XiaozhiProfileChanged();
        final prefs = await SharedPreferences.getInstance();
        if (selectedVoiceHomeId != expected.id) {
          await _writeVoiceConsent(prefs, false);
          if (!await prefs.setString(voiceHomeProfileKey, expected.id))
            throw StateError('Không chọn được hồ sơ.');
          selectedVoiceHomeId = expected.id;
          _changed();
        }
      });

  Future<void> updateXiaozhiConfig(XiaozhiConfig config) async {
    if (config.otaEndpoint != null) {
      throw StateError('Cần kích hoạt lại qua OTA để cập nhật hồ sơ OTA.');
    }
    _validateEndpoint(
      config.websocketUrl,
      config.token.isEmpty ? {'ws', 'wss'} : {'wss'},
      'Dùng URL WebSocket không chứa thông tin đăng nhập hoặc tham số truy vấn.',
    );
    await _putXiaozhi(config);
  }

  Future<void> _putXiaozhi(XiaozhiConfig c, {bool create = false}) => _put(
    _xiaozhiConfigs,
    _xiaozhiKey,
    c.id,
    c,
    c.token,
    (v) => v.id,
    (v) => v.toJson(),
    create: create,
    beforeWrite: (prefs, previous) async {
      if (previous != null &&
          prefs.get(voiceHomeProfileKey) == previous.id &&
          !hasSameVoiceTrust(previous, c)) {
        // Always write before changing credential or metadata, even if the
        // prefs cache now reads false after a failed earlier platform write.
        await _writeVoiceConsent(prefs, false);
      }
    },
  );

  /// Consent changes and connection edits share the same write queue.
  /// An enable request must still match the exact Home-selected connection.
  Future<void> setVoiceHomeAutoListen(bool enabled, XiaozhiConfig? expected) =>
      _serial(() async {
        final prefs = await SharedPreferences.getInstance();
        if (enabled) {
          final selected = prefs.get(voiceHomeProfileKey);
          final current =
              _xiaozhiConfigs
                  .where((profile) => profile.id == selected)
                  .firstOrNull;
          if (current == null ||
              expected == null ||
              !hasSameVoiceTrust(current, expected)) {
            throw StateError('Hồ sơ giọng nói đã thay đổi.');
          }
        }
        await _writeVoiceConsent(prefs, enabled);
      });

  static Future<void> _writeVoiceConsent(
    SharedPreferences prefs,
    bool enabled,
  ) async {
    if (!await prefs.setBool(voiceHomeAutoListenKey, enabled)) {
      // SharedPreferences caches values before the platform confirms the
      // write. A failed revoke must never authorize changing the profile.
      throw StateError('Không lưu được tùy chọn tự nghe; hồ sơ chưa đổi.');
    }
  }

  static bool hasSameVoiceTrust(XiaozhiConfig? a, XiaozhiConfig? b) =>
      identical(a, b) ||
      a != null &&
          b != null &&
          a.id == b.id &&
          a.websocketUrl == b.websocketUrl &&
          a.macAddress == b.macAddress &&
          a.clientId == b.clientId &&
          a.otaEndpoint == b.otaEndpoint &&
          a.token == b.token;

  Future<void> deleteXiaozhiConfig(String id, {XiaozhiConfig? expected}) =>
      _delete(
        _xiaozhiConfigs,
        _xiaozhiKey,
        id,
        (v) => v.id,
        (v) => v.toJson(),
        expected: expected,
      );

  Future<String> _getSimpleDeviceId() async {
    final deviceInfo = DeviceInfoPlugin();
    String deviceId = '';

    try {
      // 简单地尝试获取Android或iOS设备ID，不依赖平台判断
      try {
        final androidInfo = await deviceInfo.androidInfo;
        deviceId = androidInfo.id;
      } catch (_) {
        try {
          final iosInfo = await deviceInfo.iosInfo;
          deviceId = iosInfo.identifierForVendor ?? '';
        } catch (_) {
          final webInfo = await deviceInfo.webBrowserInfo;
          deviceId = webInfo.userAgent ?? '';
        }
      }
    } catch (e) {
      // 出现任何错误，使用时间戳
      deviceId = DateTime.now().millisecondsSinceEpoch.toString();
    }

    // 如果ID为空，使用时间戳
    if (deviceId.isEmpty) {
      deviceId = DateTime.now().millisecondsSinceEpoch.toString();
    }

    return deviceId;
  }

  String _generateMacFromDeviceId(String deviceId) {
    final bytes = utf8.encode(deviceId);
    final digest = md5.convert(bytes);
    final hash = digest.toString();

    // Format as MAC address (XX:XX:XX:XX:XX:XX)
    final List<String> macParts = [];
    for (int i = 0; i < 6; i++) {
      macParts.add(hash.substring(i * 2, i * 2 + 2));
    }

    return macParts.join(':');
  }

  // 获取设备MAC地址
  Future<String> _getDeviceMacAddress() async {
    final deviceId = await _getSimpleDeviceId();

    // 如果设备ID本身就是MAC地址格式，直接使用
    if (_isMacAddress(deviceId)) {
      return deviceId;
    }

    // 否则生成一个MAC地址
    return _generateMacFromDeviceId(deviceId);
  }

  // 检查字符串是否是MAC地址格式
  bool _isMacAddress(String str) {
    final macRegex = RegExp(r'^([0-9A-Fa-f]{2}[:-]){5}([0-9A-Fa-f]{2})$');
    return macRegex.hasMatch(str);
  }
}
