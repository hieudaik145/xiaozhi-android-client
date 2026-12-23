import 'dart:convert';
import 'dart:async';
import 'package:ai_assistant/screens/settings_screen.dart';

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
  final actions = <String>[];
  int stops = 0;
  bool stopUnsafe = false;

  @override
  void attach(LockWakeMessage receive) => _listener = receive;
  @override
  void detach() => _listener = null;
  @override
  Future<void> call(String action) async {
    actions.add(action);
    if (action.startsWith('start')) {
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
      'robotai.voice.v2.lock': true,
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
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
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
    'late notification consent after navigation never arms native mic',
    (tester) async {
      final pending = Completer<Map<int, int>>();
      var requests = 0;
      messenger.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        m,
      ) async {
        if (m.method == 'checkPermissionStatus')
          return m.arguments == Permission.notification.value ? 0 : 1;
        if (m.method == 'requestPermissions') {
          requests++;
          return pending.future;
        }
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
      await tap(tester, 'voice-home-face');
      await tap(tester, 'voice-home-primary');
      expect(requests, 1);
      expect(entry.native.starts, 0);
      await tap(tester, 'voice-home-face');
      await tap(tester, 'voice-home-settings');
      expect(find.byType(SettingsScreen), findsOneWidget);
      pending.complete({Permission.notification.value: 1});
      await tester.pumpAndSettle();
      expect(entry.native.starts, 0);
      expect(entry.ordinaryStarts, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(entry.native.starts, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'turning off lock preference stops current session and uses foreground-only next time',
    (tester) async {
      messenger.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (m) async => 1,
      );
      addTearDown(
        () => messenger.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final entry = _Entry();
      await entry.mount(tester);
      await tap(tester, 'voice-home-face');
      await tap(tester, 'voice-home-primary');
      expect(entry.native.starts, 1);
      expect(entry.native.actions.last, 'start');
      await tap(tester, 'voice-home-face');
      await tap(tester, 'voice-home-settings');
      expect(entry.lock.active, false);
      expect(entry.native.stops, 2);
      await tester.tap(find.text('Giọng nói & đánh thức'));
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(
        SwitchListTile,
        'Cho phép gọi khi khóa màn',
      );
      await tester.scrollUntilVisible(
        toggle,
        180,
        scrollable:
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
      );
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, false);
      expect(entry.native.starts, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'voice-home-face');
      await tap(tester, 'voice-home-primary');
      expect(entry.native.starts, 2);
      expect(entry.native.actions.last, 'startForeground');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      expect(entry.lock.active, false);
      expect(entry.native.stops, 3);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(entry.native.starts, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );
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
      await tap(tester, 'voice-home-face');
      expect(entry.native.starts, 0);
      await tap(tester, 'voice-home-primary');
      expect(requests, 0);
      expect(entry.native.starts, 0); // blocked Android notification permission
      notifyGranted = true;
      if (find.byKey(const Key('voice-home-tray')).evaluate().isEmpty)
        await tap(tester, 'voice-home-face');
      await tap(tester, 'voice-home-primary');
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
      expect(find.byKey(const Key('voice-home-tray')), findsNothing);
      entry.native.stopUnsafe = false;
      await tap(tester, 'voice-home-face');
      await tap(tester, 'voice-home-primary');
      expect(entry.ordinaryStarts, 0);
      expect(entry.lock.active, false);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
