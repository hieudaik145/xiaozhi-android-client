import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/screens/xiaozhi_ota_screen.dart';
import 'package:ai_assistant/services/xiaozhi_ota_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

final _endpoint = XiaozhiOtaSession.parseEndpoint(
  'https://test.invalid/xiaozhi/ota',
);
const _wss = 'wss://test.invalid/xiaozhi/v1/';
const _token = 'synthetic-fixture-ota-token';
const _identity = XiaozhiOtaIdentity(
  '02:11:22:33:44:55',
  '86145f65-a8d9-4df3-8c16-aaa2f10dc93f',
);
final _ready = {
  'websocket': {'url': _wss, 'token': _token},
};
final _pending = {
  'activation': {'code': '001123', 'message': 'not UI text'},
};

http.Response _json(Map<String, Object?> response) =>
    http.Response(jsonEncode(response), 200);

XiaozhiOtaSession _session(
  FutureOr<http.Response> Function(http.Request) mock, {
  Duration poll = const Duration(milliseconds: 1),
  Duration deadline = const Duration(seconds: 3),
  Duration request = const Duration(seconds: 2),
}) => XiaozhiOtaSession(
  clientFactory: () => MockClient((r) async => await mock(r)),
  pollInterval: poll,
  waitTimeout: deadline,
  requestTimeout: request,
);

void main() {
  test('OTA default is supplied only by an explicit build define', () {
    expect(
      defaultXiaozhiOtaUrl,
      const String.fromEnvironment('ROBOTAI_XIAOZHI_OTA_URL'),
    );
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'installation identity is random, local-unicast, independent and stable',
    () async {
      SharedPreferences.setMockInitialValues({});
      final a = await XiaozhiOtaIdentity.load();
      final b = await XiaozhiOtaIdentity.load();
      expect(a.deviceId, matches(r'^[0-9a-f][26ae](?::[0-9a-f]{2}){5}$'));
      expect(a.deviceId, isNot(a.clientId));
      expect(a.deviceId, b.deviceId);
      expect(a.clientId, b.clientId);
      SharedPreferences.setMockInitialValues({});
      final fresh = await XiaozhiOtaIdentity.load();
      expect(fresh.deviceId, isNot(a.deviceId));
      expect(fresh.clientId, isNot(a.clientId));
    },
  );

  test(
    'pending OTA -> pending poll -> bound -> recheck for secure WSS',
    () async {
      final paths = <String>[];
      final codes = <String>[];
      final replies = [
        _json({..._pending, ..._ready}),
        http.Response('pending', 202),
        http.Response('bound', 200),
        _json(_ready),
      ];
      final session = _session((r) {
        paths.add(r.url.path);
        expect(r.method, 'POST');
        expect(r.followRedirects, false);
        expect(r.headers['device-id'], _identity.deviceId);
        expect(r.headers['client-id'], _identity.clientId);
        expect(r.headers['authorization'], isNull);
        if (r.url.path.endsWith('/activate')) {
          expect(r.body, isEmpty);
        } else {
          final report = jsonDecode(r.body);
          expect(report['mac_address'], _identity.deviceId);
          expect(report['uuid'], _identity.clientId);
          expect(report['application']['name'], 'RobotAI');
          final packageVersion = RegExp(
            r'^version: ([^+]+)',
            multiLine: true,
          ).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
          expect(report['application']['version'], packageVersion);
          expect(report['language'], 'vi-VN');
          expect(r.body, isNot(contains(_token)));
        }
        return replies.removeAt(0);
      });
      final result = await session.enroll(
        _endpoint,
        _identity,
        onCode: codes.add,
      );
      expect(codes, ['001123']);
      expect(paths, [
        '/xiaozhi/ota/',
        '/xiaozhi/ota/activate',
        '/xiaozhi/ota/activate',
        '/xiaozhi/ota/',
      ]);
      expect(result.token, _token);
      expect(result.websocket.toString(), _wss);
    },
  );

  test(
    'already bound skips code; resumed attempt uses original identity',
    () async {
      final session = _session((r) {
        expect(r.headers['device-id'], _identity.deviceId);
        expect(r.headers['client-id'], _identity.clientId);
        expect(r.url.path, _endpoint.path);
        return _json(_ready);
      });
      final result = await session.enroll(
        _endpoint,
        _identity,
        onCode: (_) => fail('unexpected activation code'),
      );
      expect(result.identity, _identity);
    },
  );

  test('never accepts unsafe or wrong-authority WSS configuration', () async {
    final badUrls = [
      'ws://test.invalid/xiaozhi/v1/',
      'wss://other.invalid/xiaozhi/v1/',
      'wss://test.invalid:8443/xiaozhi/v1/',
      'wss://user@test.invalid/xiaozhi/v1/',
      'wss://test.invalid/xiaozhi/v1/?token=x',
      'wss://test.invalid/xiaozhi/ota/activate',
      'wss://test.invalid/',
    ];
    for (final url in badUrls) {
      final session = _session(
        (_) => _json({
          'websocket': {'url': url, 'token': _token},
        }),
      );
      await expectLater(
        session.enroll(_endpoint, _identity, onCode: (_) {}),
        throwsA(isA<XiaozhiOtaException>()),
      );
    }
    for (final missing in [
      <String, Object?>{},
      {
        'activation': {'challenge': 'no-code'},
        ..._ready,
      },
      {
        'websocket': {'url': _wss},
      },
      {
        'websocket': {'url': _wss, 'token': 'bad\r\nheader'},
      },
    ]) {
      await expectLater(
        _session(
          (_) => _json(missing),
        ).enroll(_endpoint, _identity, onCode: (_) {}),
        throwsA(isA<XiaozhiOtaException>()),
      );
    }
    expect(
      () => XiaozhiOtaSession.parseEndpoint('http://test.invalid/ota/'),
      throwsA(isA<XiaozhiOtaException>()),
    );
    expect(
      () => XiaozhiOtaSession.parseEndpoint('https://test.invalid/ota?hi=x'),
      throwsA(isA<XiaozhiOtaException>()),
    );
  });

  test('rejects redirects and emits no raw response or token', () async {
    var requests = 0;
    final session = _session((_) {
      requests++;
      return http.Response(
        _token,
        307,
        headers: {'location': 'https://bad.invalid/'},
      );
    });
    await expectLater(
      session.enroll(_endpoint, _identity, onCode: (_) {}),
      throwsA(
        isA<XiaozhiOtaException>().having(
          (e) => e.message,
          'safe error',
          isNot(contains(_token)),
        ),
      ),
    );
    expect(requests, 1);
  });

  test(
    'cancel stops pending poll immediately; wait deadline and request timeout end',
    () async {
      var calls = 0;
      final pendingCode = Completer<void>();
      final session = _session((_) {
        calls++;
        return _json(_pending);
      }, poll: const Duration(seconds: 2));
      final underway = session.enroll(
        _endpoint,
        _identity,
        onCode: (_) => pendingCode.complete(),
      );
      final expected = expectLater(
        underway,
        throwsA(isA<XiaozhiOtaException>()),
      );
      await pendingCode.future;
      session.cancel();
      await expected;
      expect(calls, 1);

      final deadline = _session(
        (req) =>
            req.url.path.endsWith('/activate')
                ? http.Response('', 202)
                : _json(_pending),
        deadline: const Duration(milliseconds: 30),
      );
      await expectLater(
        deadline.enroll(_endpoint, _identity, onCode: (_) {}),
        throwsA(
          isA<XiaozhiOtaException>().having(
            (e) => e.message,
            'deadline',
            contains('Hết thời gian'),
          ),
        ),
      );
      final waiting = Completer<http.Response>();
      final slow = _session(
        (_) => waiting.future,
        request: const Duration(milliseconds: 30),
      );
      await expectLater(
        slow.enroll(_endpoint, _identity, onCode: (_) {}),
        throwsA(
          isA<XiaozhiOtaException>().having(
            (e) => e.message,
            'request timeout',
            contains('lạc được'),
          ),
        ),
      );
      waiting.complete(_json(_ready));
    },
  );

  test(
    'secure storage, reopen and refresh one OTA profile, manual profile retained',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = MemoryCredentials();
      final config = ConfigProvider(credentials: store);
      await config.initialized;
      addTearDown(config.dispose);
      await config.addXiaozhiConfig('Manual', 'wss://manual.invalid/hello');
      final saved = await _session(
        (_) => _json(_ready),
      ).enroll(_endpoint, _identity, onCode: (_) {});
      await config.saveXiaozhiEnrollment(saved);
      final before = config.xiaozhiConfigs.last;
      await config.saveXiaozhiEnrollment(saved);
      expect(config.xiaozhiConfigs, hasLength(2));
      expect(config.xiaozhiConfigs.first.clientId, isNull);
      final reload = ConfigProvider(credentials: store);
      addTearDown(reload.dispose);
      await reload.initialized;
      final known = reload.xiaozhiConfigs.last;
      expect(known.id, before.id);
      expect(known.macAddress, _identity.deviceId);
      expect(known.clientId, _identity.clientId);
      expect(known.token, _token);
      expect(store.values.values, contains(_token));
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList('xiaozhiConfigs').toString(),
        isNot(contains(_token)),
      );
      await expectLater(
        reload.updateXiaozhiConfig(
          known.copyWith(websocketUrl: 'wss://bad.invalid/v1'),
        ),
        throwsStateError,
      );
      await reload.deleteXiaozhiConfig(known.id);
      expect(store.values.values, isNot(contains(_token)));
    },
  );

  testWidgets(
    'activation UI shows code only after user action; cancel hides it',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final config = ConfigProvider(credentials: MemoryCredentials());
      await t.runAsync(() => config.initialized);
      addTearDown(config.dispose);
      var calls = 0;
      await t.pumpWidget(
        ChangeNotifierProvider.value(
          value: config,
          child: MaterialApp(
            home: XiaozhiOtaScreen(
              initialEndpoint: _endpoint.toString(),
              createSession:
                  () => _session((_) {
                    calls++;
                    return _json(_pending);
                  }, poll: const Duration(seconds: 2)),
            ),
          ),
        ),
      );
      expect(calls, 0);
      await t.tap(find.byKey(const Key('ota-enroll')));
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 30));
      }
      expect(calls, 1);
      expect(find.text('001123'), findsOneWidget);
      expect(
        find.textContaining('Xiaozhi → Thêm thiết bị → nhập mã'),
        findsOneWidget,
      );
      expect(find.text('not UI text'), findsNothing);
      await t.tap(find.text('Dừng chờ'));
      await t.pump();
      expect(find.text('001123'), findsNothing);
      expect(find.text('Thử lại'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      expect(calls, 1);
      expect(config.xiaozhiConfigs, isEmpty);
    },
  );
}
