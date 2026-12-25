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
import 'package:ai_assistant/services/xiaozhi_service.dart';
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
  Future<void> call(String action, [Object? arguments]) async {
    actions.add(action);
    if (action.startsWith('start')) {
      starts++;
      _listener?.call('state', 'armed');
    }
    if (action == 'manualCommand') {
      _listener?.call('state', 'command');
      _listener?.call('manualCommand', arguments);
    }
    if (action == 'stop') {
      stops++;
      if (stopUnsafe) throw StateError('Cannot confirm stop');
      _listener?.call('state', 'off');
    }
  }
}

class _ManualPort implements HomeWakePort {
  int stops = 0;
  Completer<void>? gate;
  @override
  Future<void> arm(void Function(VoiceHomePhase) onPhase) async {
    await gate?.future;
    onPhase(VoiceHomePhase.wakeStandby);
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  @override
  Future<void> connect() async => throw StateError('No network in fixture');
  @override
  Future<void> start() async => throw StateError('Use arm');
  @override
  void addListener(XiaozhiServiceListener listener) {}
  @override
  void removeListener(XiaozhiServiceListener listener) {}
}

class _Entry {
  final native = _Native();
  final nativeTurns = <_ManualPort>[];
  final manualPorts = <_ManualPort>[];
  Completer<void>? manualGate;
  late final lock = AndroidLockWakeController(
    bridge: native,
    createTurn: (_, __, ___, ____) {
      final port = _ManualPort();
      nativeTurns.add(port);
      return port;
    },
  );
  int ordinaryStarts = 0;
  late final controller = VoiceHomeController(
    createPort: (_) {
      ordinaryStarts++;
      throw StateError('Unrequested ordinary capture');
    },
    createWakePort: (_) {
      final port = _ManualPort()..gate = manualGate;
      manualPorts.add(port);
      return port;
    },
    micPermissionStatus: () async => PermissionStatus.granted,
    requestMicPermission: () async => PermissionStatus.granted,
    persistAutoListen: (_) async {},
  );

  Future<void> mount(
    WidgetTester tester, {
    bool autoListen = false,
    bool keywordEnabled = true,
  }) async {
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
      'robotai.voice.v2.keywordEnabled': keywordEnabled,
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
    'direct probe face starts one native command without a keyword',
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
      await entry.mount(tester, keywordEnabled: false);
      expect(entry.native.starts, 0);
      await tap(tester, 'voice-home-face');
      expect(entry.native.starts, 1);
      expect(entry.native.actions, contains('startQuietProbeForeground'));
      expect(
        entry.native.actions.where((a) => a == 'manualCommand'),
        hasLength(1),
      );
      expect(entry.nativeTurns, hasLength(1));
      expect(entry.manualPorts, isEmpty);
      expect(entry.ordinaryStarts, 0);
      await tap(tester, 'voice-home-controls');
      await tap(tester, 'voice-home-stop');
      expect(entry.nativeTurns.single.stops, 1);
      expect(entry.lock.active, false);
      await tester.pumpWidget(const SizedBox());
    },
    skip: !const bool.fromEnvironment('ROBOTAI_COMM_AEC_PROBE'),
  );
  testWidgets(
    'stale keyword callback cannot preempt a pending ordinary manual start',
    (tester) async {
      final entry = _Entry()..manualGate = Completer<void>();
      await entry.mount(tester);
      await tap(tester, 'voice-home-controls');
      final oldKeyword =
          tester
              .widget<OutlinedButton>(
                find.byKey(const Key('voice-home-keyword')),
              )
              .onPressed!;
      await tap(tester, 'voice-home-face');
      expect(entry.manualPorts, hasLength(1));
      for (var i = 0; i < 4; i++) {
        await tap(tester, 'voice-home-controls');
      }
      expect(entry.ordinaryStarts, 0);
      expect(entry.manualPorts, hasLength(1));
      oldKeyword();
      await tester.pumpAndSettle();
      expect(entry.native.starts, 0);
      expect(entry.manualPorts.single.stops, 0);
      entry.manualGate!.complete();
      await tester.pumpAndSettle();
      if (find.byKey(const Key('voice-home-tray')).evaluate().isEmpty)
        await tap(tester, 'voice-home-controls');
      await tap(tester, 'voice-home-stop');
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final enabled in [false, true]) {
    testWidgets('manual remains available with keyword preference $enabled', (
      tester,
    ) async {
      final entry = _Entry();
      await entry.mount(tester, keywordEnabled: enabled);
      expect(entry.manualPorts, isEmpty);
      expect(entry.native.starts, 0);
      expect(find.byKey(const Key('voice-home-primary')), findsNothing);
      await tap(tester, 'voice-home-controls');
      expect(entry.manualPorts, isEmpty);
      expect(
        find.byKey(const Key('voice-home-keyword')),
        enabled ? findsOneWidget : findsNothing,
      );
      await tap(tester, 'voice-home-controls');
      expect(find.byKey(const Key('voice-home-tray')), findsNothing);
      await tap(tester, 'voice-home-face');
      expect(entry.manualPorts, hasLength(1));
      expect(entry.native.starts, 0);
      if (find.byKey(const Key('voice-home-tray')).evaluate().isEmpty)
        await tap(tester, 'voice-home-controls');
      expect(
        tester.widget<InkWell>(find.byKey(const Key('voice-home-face'))).onTap,
        isNull,
      );
      await tap(tester, 'voice-home-stop');
      expect(entry.manualPorts.single.stops, 1);
      expect(entry.native.starts, 0);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('armed face tap uses native recorder and distinct stop', (
    tester,
  ) async {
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
    await tap(tester, 'voice-home-controls');
    await tap(tester, 'voice-home-keyword');
    expect(entry.native.starts, 1);
    expect(entry.nativeTurns, isEmpty);
    await tap(tester, 'voice-home-controls');
    expect(entry.nativeTurns, isEmpty);
    expect(entry.manualPorts, isEmpty);
    await tap(tester, 'voice-home-face');
    expect(entry.native.actions, contains('manualCommand'));
    expect(entry.nativeTurns, hasLength(1));
    expect(entry.manualPorts, isEmpty);
    expect(entry.ordinaryStarts, 0);
    expect(find.text('Mời bạn nói'), findsOneWidget);
    expect(
      tester.widget<InkWell>(find.byKey(const Key('voice-home-face'))).onTap,
      isNull,
    );
    await tap(tester, 'voice-home-stop');
    expect(entry.nativeTurns.single.stops, 1);
    expect(entry.lock.active, false);
    expect(entry.native.starts, 1);
    await tester.pumpWidget(const SizedBox());
  });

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
      await tap(tester, 'voice-home-controls');
      await tap(tester, 'voice-home-keyword');
      expect(requests, 1);
      expect(entry.native.starts, 0);
      await tap(tester, 'voice-home-controls');
      expect(
        tester.widget<InkWell>(find.byKey(const Key('voice-home-face'))).onTap,
        isNull,
      );
      expect(entry.manualPorts, isEmpty);
      for (var i = 0; i < 2; i++) {
        await tap(tester, 'voice-home-controls');
      }
      expect(entry.ordinaryStarts, 0);
      expect(entry.manualPorts, isEmpty);
      await tap(tester, 'voice-home-settings');
      expect(find.byType(SettingsScreen), findsOneWidget);
      // Returning Home cannot revive the old explicit arm intent either.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      pending.complete({Permission.notification.value: 1});
      await tester.pumpAndSettle();
      expect(entry.native.starts, 0);
      expect(entry.ordinaryStarts, 0);
      expect(entry.manualPorts, isEmpty);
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
      await tap(tester, 'voice-home-controls');
      await tap(tester, 'voice-home-keyword');
      expect(entry.native.starts, 1);
      expect(entry.native.actions.last, 'start');
      await tap(tester, 'voice-home-controls');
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
      await tap(tester, 'voice-home-controls');
      await tap(tester, 'voice-home-keyword');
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
      await tap(tester, 'voice-home-controls');
      expect(entry.native.starts, 0);
      await tap(tester, 'voice-home-keyword');
      expect(requests, 0);
      expect(entry.native.starts, 0); // blocked Android notification permission
      if (find.byKey(const Key('voice-home-tray')).evaluate().isEmpty)
        await tap(tester, 'voice-home-controls');
      expect(
        tester.widget<InkWell>(find.byKey(const Key('voice-home-face'))).onTap,
        isNotNull,
      );
      expect(
        entry.manualPorts,
        isEmpty,
      ); // failed keyword does not implicitly start manual.
      notifyGranted = true;
      if (find.byKey(const Key('voice-home-tray')).evaluate().isEmpty)
        await tap(tester, 'voice-home-controls');
      await tap(tester, 'voice-home-keyword');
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
      await tap(tester, 'voice-home-controls');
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
      await tap(tester, 'voice-home-controls');
      await tap(tester, 'voice-home-stop');
      expect(entry.ordinaryStarts, 0);
      expect(entry.lock.active, false);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
