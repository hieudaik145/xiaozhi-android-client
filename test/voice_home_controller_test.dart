import 'package:permission_handler/permission_handler.dart';
import 'dart:async';

import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:flutter_test/flutter_test.dart';

XiaozhiConfig _profile([String id = 'fixture-a']) => XiaozhiConfig(
  id: id,
  name: id,
  websocketUrl: 'wss://fixture.invalid/',
  macAddress: 'fixture-device',
  token: 'fixture-token',
);

class _Port implements HomeVoicePort {
  int connects = 0;
  int starts = 0;
  int stops = 0;
  Completer<void>? connecting;
  Completer<void>? starting;
  Completer<void>? stopping;
  bool failStop = false;
  XiaozhiServiceListener? _listener;
  XiaozhiServiceListener? previousListener;

  @override
  Future<void> connect() async {
    connects++;
    await connecting?.future;
  }

  @override
  Future<void> start() async {
    starts++;
    await starting?.future;
  }

  @override
  Future<void> stop() async {
    stops++;
    if (failStop) throw StateError('synthetic stop failure');
    await stopping?.future;
  }

  @override
  void addListener(XiaozhiServiceListener listener) {
    _listener = listener;
    previousListener = listener;
  }

  @override
  void removeListener(XiaozhiServiceListener listener) {
    if (identical(_listener, listener)) _listener = null;
  }

  void send(XiaozhiServiceEvent event) => _listener?.call(event);
}

class _Fixture {
  _Fixture({HomeVoicePort Function(XiaozhiConfig)? createPort}) {
    controller = VoiceHomeController(
      createPort: (profile) {
        createdFor.add(profile);
        final port = createPort?.call(profile) ?? _Port();
        ports.add(port as _Port);
        return port;
      },
      micPermissionStatus: () async {
        statusCount++;
        return (await (status?.future ?? Future.value(granted)))
            ? PermissionStatus.granted
            : PermissionStatus.denied;
      },
      requestMicPermission: () async {
        requestCount++;
        return (await (request?.future ?? Future.value(granted)))
            ? PermissionStatus.granted
            : PermissionStatus.denied;
      },
      persistAutoListen: (value) async => preferences.add(value),
      onAcceptedEvent: (profile, event) => accepted.add((profile, event)),
    );
  }

  late final VoiceHomeController controller;
  final ports = <_Port>[];
  final preferences = <bool>[];
  final createdFor = <XiaozhiConfig>[];
  final accepted = <(XiaozhiConfig, XiaozhiServiceEvent)>[];
  int statusCount = 0;
  int requestCount = 0;
  bool granted = true;
  Completer<bool>? status;
  Completer<bool>? request;
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

const _listening = XiaozhiServiceEvent(
  XiaozhiServiceEventType.autoVoicePhase,
  XiaozhiAutoVoicePhase.listening,
);
const _playing = XiaozhiServiceEvent(
  XiaozhiServiceEventType.autoVoicePhase,
  XiaozhiAutoVoicePhase.playing,
);
const _interrupted = XiaozhiServiceEvent(
  XiaozhiServiceEventType.autoVoicePhase,
  XiaozhiAutoVoicePhase.interrupted,
);
const _userCaption = XiaozhiServiceEvent(
  XiaozhiServiceEventType.voiceCaption,
  XiaozhiVoiceCaption(XiaozhiCaptionSpeaker.user, 'Câu thử nghiệm'),
);

void main() {
  test(
    'no implicit permission or networking without a selected profile',
    () async {
      final f = _Fixture();
      addTearDown(f.controller.dispose);
      await f.controller.initialize(profile: null, autoListen: true);
      expect(f.controller.phase, VoiceHomePhase.noProfile);
      expect(f.statusCount, 0);
      expect(f.requestCount, 0);
      await f.controller.tapFace();
      expect(f.controller.trayVisible, isTrue);
      await f.controller.tapFace();
      expect(f.ports, isEmpty);
    },
  );

  test(
    'first face touch reveals controls only, second starts, third pauses',
    () async {
      final f = _Fixture();
      addTearDown(f.controller.dispose);
      await f.controller.initialize(profile: _profile(), autoListen: false);
      expect(f.controller.phase, VoiceHomePhase.standby);
      await f.controller.tapFace();
      expect(f.ports, isEmpty);
      expect(f.controller.trayVisible, isTrue);
      await f.controller.tapFace();
      expect(f.ports.single.starts, 1);
      expect(f.controller.phase, VoiceHomePhase.listening);
      await f.controller.tapFace();
      expect(f.ports.single.stops, 1);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.controller.trayVisible, isTrue);
      f.controller.tapBackground();
      expect(f.controller.trayVisible, isFalse);
    },
  );

  test(
    'initial saved opt-in: real permission status required and only one auto start',
    () async {
      final f = _Fixture();
      addTearDown(f.controller.dispose);
      await f.controller.initialize(profile: _profile(), autoListen: true);
      expect(f.ports.single.starts, 1);
      expect(f.controller.trayVisible, isFalse);
      expect(f.requestCount, 0);
      await f.controller.tapFace();
      expect(f.ports.single.stops, 0);
      expect(f.controller.trayVisible, isTrue);
      await f.controller.setForeground(false);
      expect(f.ports.single.stops, 1);
      expect(f.controller.trayVisible, isFalse);
      await f.controller.setForeground(true);
      await f.controller.pauseAndHide();
      await f.controller.initialize(profile: _profile(), autoListen: true);
      expect(f.ports, hasLength(1));
      expect(f.controller.phase, VoiceHomePhase.standby);
    },
  );

  test(
    'ungranted consent never requests from launch; explicit grant does not listen',
    () async {
      final f = _Fixture()..granted = false;
      addTearDown(f.controller.dispose);
      await f.controller.initialize(profile: _profile(), autoListen: true);
      expect(f.controller.phase, VoiceHomePhase.permissionRequired);
      expect(f.requestCount, 0);
      expect(f.ports, isEmpty);
      f.granted = true;
      await f.controller.authorizeMicrophone();
      expect(f.requestCount, 1);
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.ports, isEmpty);
    },
  );

  test(
    'background before initialization is remembered and no foreground auto retry',
    () async {
      final f = _Fixture();
      addTearDown(f.controller.dispose);
      await f.controller.setForeground(false);
      await f.controller.initialize(profile: _profile(), autoListen: true);
      expect(f.controller.foreground, isFalse);
      expect(f.statusCount, 0);
      await f.controller.setForeground(true);
      expect(f.ports, isEmpty);
    },
  );

  test(
    'late permission status after background bounce must not construct a port',
    () async {
      final f = _Fixture()..status = Completer<bool>();
      addTearDown(f.controller.dispose);
      final start = f.controller.initialize(
        profile: _profile(),
        autoListen: true,
      );
      await _tick();
      expect(f.statusCount, 1);
      await f.controller.setForeground(false);
      f.status!.complete(true);
      await start;
      await f.controller.setForeground(true);
      expect(f.ports, isEmpty);
      expect(f.controller.phase, VoiceHomePhase.standby);
    },
  );

  test(
    'return from an OS permission overlay updates status but never opens mic',
    () async {
      final f =
          _Fixture()
            ..granted = false
            ..request = Completer<bool>();
      addTearDown(f.controller.dispose);
      await f.controller.initialize(profile: _profile(), autoListen: false);
      final request = f.controller.authorizeMicrophone();
      await f.controller.setForeground(false);
      await f.controller.setForeground(true);
      expect(f.controller.phase, VoiceHomePhase.permissionRequired);
      f.granted = true;
      f.request!.complete(true);
      await request;
      expect(f.controller.phase, VoiceHomePhase.standby);
      expect(f.ports, isEmpty);
      expect(f.requestCount, 1);
    },
  );

  test(
    'late explicit permission after profile replacement does not open capture',
    () async {
      final f =
          _Fixture()
            ..granted = false
            ..request = Completer<bool>();
      addTearDown(f.controller.dispose);
      await f.controller.initialize(profile: _profile(), autoListen: false);
      final requesting = f.controller.authorizeMicrophone();
      final replacement = _profile('fixture-b');
      await f.controller.replaceProfile(replacement);
      f.request!.complete(true);
      await requesting;
      expect(f.controller.profile, replacement);
      expect(f.controller.phase, VoiceHomePhase.permissionRequired);
      expect(f.ports, isEmpty);
    },
  );

  test(
    'late connect cannot start after route navigation or profile replacement',
    () async {
      final old = _Port()..connecting = Completer<void>();
      final f = _Fixture(
        createPort: (profile) => profile.id == 'fixture-a' ? old : _Port(),
      );
      addTearDown(f.controller.dispose);
      final start = f.controller.initialize(
        profile: _profile(),
        autoListen: true,
      );
      await _tick();
      expect(old.connects, 1);
      final replacement = _profile('fixture-b');
      await f.controller.replaceProfile(replacement);
      expect(old.stops, 1);
      old.connecting!.complete();
      await start;
      expect(old.starts, 0);
      expect(f.ports, hasLength(1));
      expect(f.controller.caption, isNull);
      expect(f.controller.phase, VoiceHomePhase.standby);
      f.controller.tapBackground();
      await f.controller.tapFace();
      expect(f.createdFor.last, replacement);
      expect(f.ports.last.starts, 1);
    },
  );

  test(
    'await actual stop; late start callbacks never restore phase or caption',
    () async {
      final port =
          _Port()
            ..starting = Completer<void>()
            ..stopping = Completer<void>();
      final f = _Fixture(createPort: (_) => port);
      addTearDown(f.controller.dispose);
      final start = f.controller.initialize(
        profile: _profile(),
        autoListen: true,
      );
      await _tick();
      expect(port.starts, 1);
      bool stopped = false;
      final pause = f.controller.pauseAndHide().then((_) => stopped = true);
      expect(port.stops, 1);
      expect(f.controller.phase, VoiceHomePhase.stopping);
      port.previousListener!(_userCaption);
      port.previousListener!(_playing);
      port.starting!.complete();
      await start;
      expect(f.accepted, isEmpty);
      expect(f.controller.caption, isNull);
      expect(f.controller.phase, VoiceHomePhase.stopping);
      expect(stopped, isFalse);
      port.stopping!.complete();
      await pause;
      expect(stopped, isTrue);
      expect(f.controller.phase, VoiceHomePhase.standby);
    },
  );

  test(
    'teardown failure blocks another port until a cleanup retry succeeds',
    () async {
      final port = _Port()..failStop = true;
      final f = _Fixture(
        createPort: (_) => port.connects == 0 ? port : _Port(),
      );
      addTearDown(f.controller.dispose);
      await f.controller.initialize(profile: _profile(), autoListen: true);
      await expectLater(f.controller.pauseAndHide(), throwsStateError);
      expect(f.controller.phase, VoiceHomePhase.error);
      expect(f.controller.cleanupUncertain, isTrue);
      f.controller.tapBackground();
      await f.controller.tapFace();
      expect(f.ports, hasLength(1));
      port.failStop = false;
      await f.controller.tapFace();
      expect(f.ports, hasLength(2));
      expect(f.controller.cleanupUncertain, isFalse);
      expect(f.controller.phase, VoiceHomePhase.listening);
    },
  );

  test(
    'keep latest typed caption only and never forward duplicate generic text',
    () async {
      final f = _Fixture();
      addTearDown(f.controller.dispose);
      final profile = _profile();
      await f.controller.initialize(profile: profile, autoListen: true);
      final port = f.ports.single;
      port.send(
        const XiaozhiServiceEvent(
          XiaozhiServiceEventType.userMessage,
          'generic',
        ),
      );
      port.send(
        const XiaozhiServiceEvent(
          XiaozhiServiceEventType.textMessage,
          'generic',
        ),
      );
      expect(f.accepted, isEmpty);
      port.send(_userCaption);
      expect(f.controller.caption?.text, 'Câu thử nghiệm');
      expect(f.accepted.single, (profile, _userCaption));
      port.send(_playing);
      expect(f.controller.phase, VoiceHomePhase.replying);
      port.send(_interrupted);
      port.send(_userCaption);
      expect(f.controller.caption, isNull);
      expect(f.accepted, <(XiaozhiConfig, XiaozhiServiceEvent)>[
        (profile, _userCaption),
        (profile, _playing),
        (profile, _interrupted),
      ]);
      await f.controller.pauseAndHide();
      port.previousListener!(_listening);
      expect(f.controller.phase, VoiceHomePhase.standby);
    },
  );

  testWidgets('no guessed inactivity cutoff for long speech or playback', (
    tester,
  ) async {
    final f = _Fixture();
    addTearDown(f.controller.dispose);
    await f.controller.initialize(profile: _profile(), autoListen: true);
    final port = f.ports.single;
    await tester.pump(const Duration(seconds: 90));
    expect(f.controller.phase, VoiceHomePhase.listening);
    expect(port.stops, 0);
    port.send(_playing);
    await tester.pump(const Duration(seconds: 90));
    expect(f.controller.phase, VoiceHomePhase.replying);
    expect(port.stops, 0);
  });

  test(
    'consent is explicitly persisted and enabling it does not start this visit',
    () async {
      final f = _Fixture();
      addTearDown(f.controller.dispose);
      await f.controller.initialize(profile: _profile(), autoListen: false);
      expect(f.preferences, isEmpty);
      await f.controller.setAutoListen(true);
      expect(f.preferences, [true]);
      expect(f.controller.autoListen, isTrue);
      expect(f.ports, isEmpty);
      await f.controller.setAutoListen(false);
      expect(f.preferences, [true, false]);
      expect(f.controller.autoListen, isFalse);
    },
  );
}
