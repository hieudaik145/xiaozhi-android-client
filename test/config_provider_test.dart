import 'dart:convert';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/services/credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MemoryCredentials implements CredentialStore {
  final Map<String, String> values = {};
  bool failWrite = false;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    if (failWrite) throw StateError('unavailable');
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _XiaozhiOnlyCredentials extends MemoryCredentials {
  final seen = <String>[];

  void _guard(String key) {
    seen.add(key);
    if (!key.startsWith('robotai.xiaozhiConfigs.')) {
      throw StateError('Retired credential accessed');
    }
  }

  @override
  Future<String?> read(String key) async {
    _guard(key);
    return super.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    _guard(key);
    await super.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    _guard(key);
    await super.delete(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'migrates Xiaozhi while leaving retired provider storage untouched',
    () async {
      final retired = <String, Object>{
        'difyConfig':
            '{"apiKey":"legacy-dify-value","apiUrl":"https://d.invalid"}',
        'difyConfigs': ['{"id":"d1","name":"D","apiKey":"legacy-dify-list"}'],
        'minimaxConfigs': [
          '{"id":"m1","name":"M","apiKey":"legacy-minimax-value"}',
        ],
        'robotai.dify.d1.history': 'legacy-dify-remote-id',
      };
      SharedPreferences.setMockInitialValues({
        ...retired,
        'xiaozhiConfigs': [
          jsonEncode({
            'id': 'x1',
            'name': 'A',
            'websocketUrl': 'wss://a.invalid/s',
            'macAddress': 'device-a',
            'token': 'sentinel-xs',
          }),
        ],
      });
      final store = _XiaozhiOnlyCredentials();
      final retiredSecure = <String, String>{
        'robotai.difyConfigs.d1': 'legacy-secure-dify-value',
        'robotai.minimaxConfigs.m1': 'legacy-secure-minimax-value',
      };
      store.values.addAll(retiredSecure);
      final config = ConfigProvider(credentials: store);
      addTearDown(config.dispose);
      await config.initialized;
      expect(config.loadFailed, isFalse);
      expect(config.xiaozhiConfigs.single.token, 'sentinel-xs');
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList('xiaozhiConfigs').toString(),
        isNot(contains('sentinel-xs')),
      );
      await config.addXiaozhiConfig(
        'New',
        'wss://new.invalid/s',
        customMacAddress: 'fixture',
        token: 'new-token',
      );
      final reload = ConfigProvider(credentials: store);
      addTearDown(reload.dispose);
      await reload.initialized;
      expect(reload.xiaozhiConfigs.first.token, 'sentinel-xs');
      expect(reload.xiaozhiConfigs.last.token, 'new-token');
      expect({for (final key in retired.keys) key: prefs.get(key)}, retired);
      expect({
        for (final key in retiredSecure.keys) key: store.values[key],
      }, retiredSecure);
      expect(store.seen, isNotEmpty);
      expect(store.seen, everyElement(startsWith('robotai.xiaozhiConfigs.')));
    },
  );

  test('Add, edit, reload, clear and delete a profile token', () async {
    SharedPreferences.setMockInitialValues({});
    final store = MemoryCredentials();
    final config = ConfigProvider(credentials: store);
    await config.initialized;
    await config.addXiaozhiConfig(
      'A',
      'wss://example.invalid/s',
      customMacAddress: 'device-a',
      token: 'sentinel-add',
    );
    expect(config.xiaozhiConfigs.single.token, 'sentinel-add');
    await config.updateXiaozhiConfig(
      config.xiaozhiConfigs.single.copyWith(token: 'sentinel-edit'),
    );
    final reload = ConfigProvider(credentials: store);
    await reload.initialized;
    expect(reload.xiaozhiConfigs.single.token, 'sentinel-edit');
    await reload.updateXiaozhiConfig(
      reload.xiaozhiConfigs.single.copyWith(token: ''),
    );
    expect(store.values, isEmpty);
    await reload.deleteXiaozhiConfig(reload.xiaozhiConfigs.single.id);
    expect(reload.xiaozhiConfigs, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('xiaozhiConfigs'), isEmpty);
    config.dispose();
    reload.dispose();
  });

  test(
    'failed secure write does not discard legacy profile or replace it',
    () async {
      final row = jsonEncode({
        'id': 'a',
        'name': 'A',
        'websocketUrl': 'wss://a.invalid/s',
        'macAddress': 'device-a',
        'token': 'sentinel-retry',
      });
      SharedPreferences.setMockInitialValues({
        'xiaozhiConfigs': [row],
      });
      final store = MemoryCredentials()..failWrite = true;
      final config = ConfigProvider(credentials: store);
      await config.initialized;
      expect(config.loadFailed, isTrue);
      await expectLater(
        config.addXiaozhiConfig(
          'B',
          'wss://b.invalid/s',
          customMacAddress: 'b',
        ),
        throwsStateError,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('xiaozhiConfigs'), [row]);
      config.dispose();
    },
  );
  test('confirmed deletion refuses a replacement queued before it', () async {
    SharedPreferences.setMockInitialValues({});
    final store = MemoryCredentials();
    final profiles = ConfigProvider(credentials: store);
    addTearDown(profiles.dispose);
    await profiles.addXiaozhiConfig(
      'Hồ sơ thử',
      'wss://example.invalid/',
      customMacAddress: 'device-fixture',
      token: 'fake-fixture-token',
    );
    final original = profiles.xiaozhiConfigs.single;
    final edit = profiles.updateXiaozhiConfig(
      original.copyWith(name: 'Tên mới'),
    );
    final result = expectLater(
      profiles.deleteXiaozhiConfig(original.id, expected: original),
      throwsA(isA<XiaozhiProfileChanged>()),
    );
    await edit;
    await result;
    expect(profiles.xiaozhiConfigs.single.name, 'Tên mới');
    expect(store.values.values, ['fake-fixture-token']);
  });
}
