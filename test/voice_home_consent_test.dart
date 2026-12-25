import 'package:ai_assistant/providers/config_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Locked transitive dependency used only to inject a failing backend.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'config_provider_test.dart' show MemoryCredentials;

class _ConsentBackend extends InMemorySharedPreferencesStore {
  _ConsentBackend() : super.empty();
  bool failRevoke = false;
  int revocationAttempts = 0;

  @override
  Future<bool> setValue(String type, String key, Object value) {
    if (key == 'flutter.${ConfigProvider.voiceHomeAutoListenKey}' &&
        value == false) {
      revocationAttempts++;
      if (failRevoke) return Future.value(false);
    }
    return super.setValue(type, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _ConsentBackend backend;
  late SharedPreferences prefs;
  late ConfigProvider profiles;
  late MemoryCredentials credentials;
  const consent = ConfigProvider.voiceHomeAutoListenKey;
  const selected = ConfigProvider.voiceHomeProfileKey;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    backend = _ConsentBackend();
    SharedPreferencesStorePlatform.instance = backend;
    prefs = await SharedPreferences.getInstance();
    credentials = MemoryCredentials();
    profiles = ConfigProvider(credentials: credentials);
    addTearDown(profiles.dispose);
    await profiles.initialized;
    await profiles.addXiaozhiConfig(
      'Đã chọn',
      'wss://first.invalid/ws',
      customMacAddress: 'first',
      token: 'fixture-old',
    );
    await prefs.setString(selected, profiles.xiaozhiConfigs.single.id);
    await profiles.setVoiceHomeAutoListen(true, profiles.xiaozhiConfigs.single);
  });

  test(
    'profile selection revokes durably, rejects stale identity, and preserves selection on failure',
    () async {
      final first = profiles.xiaozhiConfigs.single;
      await profiles.selectVoiceHomeProfile(first);
      await profiles.setVoiceHomeAutoListen(true, first);
      await profiles.addXiaozhiConfig(
        'Khác',
        'wss://second.invalid/ws',
        customMacAddress: 'second',
      );
      final second = profiles.xiaozhiConfigs.last;
      backend.failRevoke = true;
      await expectLater(
        profiles.selectVoiceHomeProfile(second),
        throwsStateError,
      );
      expect(profiles.selectedVoiceHomeId, first.id);
      expect((await backend.getAll())['flutter.$selected'], first.id);
      backend.failRevoke = false;
      await profiles.selectVoiceHomeProfile(second);
      expect(profiles.selectedVoiceHomeId, second.id);
      expect((await backend.getAll())['flutter.$consent'], false);
      await profiles.updateXiaozhiConfig(second.copyWith(name: 'Tên mới'));
      await expectLater(
        profiles.selectVoiceHomeProfile(second),
        throwsA(isA<XiaozhiProfileChanged>()),
      );
      expect(profiles.selectedVoiceHomeId, second.id);
    },
  );

  test(
    'failed durable revoke always blocks changing the selected trust or token',
    () async {
      final old = profiles.xiaozhiConfigs.single;
      backend.failRevoke = true;
      for (var i = 0; i < 2; i++) {
        await expectLater(
          profiles.updateXiaozhiConfig(
            old.copyWith(
              websocketUrl: 'wss://different.invalid/ws',
              token: 'fixture-new',
            ),
          ),
          throwsStateError,
        );
        expect(profiles.xiaozhiConfigs.single.websocketUrl, old.websocketUrl);
        expect(credentials.values.values.single, 'fixture-old');
        expect((await backend.getAll())['flutter.$consent'], true);
      }
      expect(backend.revocationAttempts, 2);
      backend.failRevoke = false;
      await profiles.updateXiaozhiConfig(old.copyWith(token: 'fixture-new'));
      expect((await backend.getAll())['flutter.$consent'], false);
      expect(credentials.values.values.single, 'fixture-new');
    },
  );

  test(
    'rename alone and unrelated profile edits do not revoke consent',
    () async {
      final old = profiles.xiaozhiConfigs.single;
      await profiles.updateXiaozhiConfig(old.copyWith(name: 'Đổi tên'));
      await profiles.addXiaozhiConfig(
        'Khác',
        'wss://other.invalid/ws',
        customMacAddress: 'other',
      );
      final other = profiles.xiaozhiConfigs.last;
      await profiles.updateXiaozhiConfig(
        other.copyWith(macAddress: 'other-new'),
      );
      expect(backend.revocationAttempts, 0);
      expect((await backend.getAll())['flutter.$consent'], true);
    },
  );

  test(
    'queued consent referring to the old trust cannot re-enable after an edit',
    () async {
      final old = profiles.xiaozhiConfigs.single;
      final changing = profiles.updateXiaozhiConfig(
        old.copyWith(macAddress: 'fixture-new'),
      );
      final late = profiles.setVoiceHomeAutoListen(true, old);
      final denied = expectLater(late, throwsStateError);
      await changing;
      await denied;
      expect((await backend.getAll())['flutter.$consent'], false);
      await profiles.setVoiceHomeAutoListen(
        true,
        profiles.xiaozhiConfigs.single,
      );
      expect((await backend.getAll())['flutter.$consent'], true);
    },
  );
}
