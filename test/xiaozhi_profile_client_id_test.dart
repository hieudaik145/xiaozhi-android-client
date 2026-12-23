import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'clearing optional Client ID restores device fallback without empty header',
    () {
      final original = XiaozhiConfig(
        id: 'fixture',
        name: 'Fixture',
        websocketUrl: 'wss://fixture.invalid/',
        macAddress: 'device',
        token: '',
        clientId: 'custom',
      );
      expect(original.copyWith(name: 'Renamed').clientId, 'custom');
      final cleared = original.copyWith(clientId: '', clearClientId: true);
      expect(cleared.clientId, isNull);
      expect(cleared.toJson()['clientId'], isNull);
    },
  );
}
