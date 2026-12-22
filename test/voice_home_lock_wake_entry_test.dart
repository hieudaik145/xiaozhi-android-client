import 'dart:convert';

import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/screens/home_screen.dart';
import 'package:ai_assistant/screens/voice_home_screen.dart';
import 'package:ai_assistant/services/android_lock_wake_controller.dart';
import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

class _Native implements LockWakeBridge {
  LockWakeMessage? _listener;
  int starts = 0;
  int stops = 0;
  bool stopUnsafe = false;

  @override
  void attach(LockWakeMessage receive) => _listener = receive;
  @override
  void detach() => _listener = null;
  @override
  Future<void> call(String action) async {
    if (action == 'start') {
      starts++;
      _listener?.call('state', 'armed');
    }
    if (action == 'stop') {
      stops++;
      if (stopUnsafe) throw StateError('Cannot confirm stop');
      _listener?.call('state', 'off');
    }
  }
}

class _Entry {
  final native = _Native();
  late final lock = AndroidLockWakeController(bridge: native);
  int ordinaryStarts = 0;
  late final controller = VoiceHomeController(
    createPort: (_) {
      ordinaryStarts++;
      throw StateError('Unrequested ordinary capture');
    },
    micPermissionStatus: () async => PermissionStatus.granted,
    requestMicPermission: () async => PermissionStatus.granted,
    persistAutoListen: (_) async {},
  );

  Future<void> mount(WidgetTester tester, {bool autoListen = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    const id = 'fixture-lock-wake';
    SharedPreferences.setMockInitialValues({
      VoiceHomeScreen.profileKey: id,
      VoiceHomeScreen.autoListenKey: autoListen,
      'xiaozhiConfigs': [
        jsonEncode({
          'id': id,
          'name': 'Hồ sơ thử',
          'websocketUrl': 'wss://fixture.invalid/xiaozhi/',
          'macAddress': 'fixture-lock',
        }),
      ],
    });
    final prefs = await SharedPreferences.getInstance();
    final store = ConfigProvider(credentials: MemoryCredentials());
    final conversations = ConversationProvider();
    final theme = ThemeProvider();
    await store.initialized;
    await conversations.initialized;
    addTearDown(() {
      lock.dispose();
      controller.dispose();
      conversations.dispose();
      store.dispose();
      theme.dispose();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider.value(value: conversations),
          ChangeNotifierProvider.value(value: theme),
        ],
        child: MaterialApp(
          home: VoiceHomeScreen(
            controller: controller,
            preferences: prefs,
            lockWake: lock,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> tap(WidgetTester tester, String key) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
  final messenger = TestDefaultBinaryMessengerBinding.instance;
  testWidgets(
    'mounted Home respects notification consent and stops on navigation',
    (tester) async {
      var notifyGranted = false;
      var requests = 0;
      messenger.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        m,
      ) async {
        if (m.method == 'checkPermissionStatus') {
          return m.arguments == Permission.notification.value && !notifyGranted
              ? 4
              : 1;
        }
        if (m.method == 'requestPermissions') requests++;
        throw MissingPluginException(m.method);
      });
      addTearDown(
        () => messenger.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final entry = _Entry();
      await entry.mount(tester);
      expect(entry.native.starts, 0);
      expect(entry.native.stops, 1); // startup safety check
      await tap(tester, 'voice-home-lock-wake-offer');
      expect(entry.native.starts, 0);
      await tap(tester, 'voice-home-lock-wake-confirm');
      expect(requests, 0);
      expect(entry.native.starts, 0); // blocked Android notification permission
      notifyGranted = true;
      await tap(tester, 'voice-home-lock-wake-offer');
      await tap(tester, 'voice-home-lock-wake-confirm');
      expect(entry.native.starts, 1);
      expect(entry.ordinaryStarts, 0);
      expect(entry.lock.active, true);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      // Only the native owner decides whether screen-off can remain armed.
      expect(entry.native.stops, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(entry.native.starts, 1);
      await tap(tester, 'voice-home-face');
      await tap(tester, 'voice-home-messages');
      expect(entry.native.stops, 2);
      expect(entry.lock.active, false);
      expect(find.byType(HomeScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'mounted Home does not auto-listen after unconfirmed service release',
    (tester) async {
      final entry = _Entry()..native.stopUnsafe = true;
      await entry.mount(tester, autoListen: true);
      expect(entry.ordinaryStarts, 0);
      expect(entry.native.starts, 0);
      expect(entry.lock.status, contains('Chưa xác nhận'));
      expect(
        find.byKey(const Key('voice-home-lock-wake-stop')),
        findsOneWidget,
      );
      entry.native.stopUnsafe = false;
      await tap(tester, 'voice-home-lock-wake-stop');
      expect(entry.ordinaryStarts, 0);
      expect(entry.lock.active, false);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
