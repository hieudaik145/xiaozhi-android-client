import 'dart:async';

import 'package:ai_assistant/utils/audio_util.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const recorder = MethodChannel('com.llfbandit.record/messages');
  const permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FutureOr<bool> Function() nativeCheck;
  late int calls;

  setUp(() async {
    calls = 0;
    nativeCheck = () => false;
    messenger.setMockMethodCallHandler(permissions, (_) async => 1);
    messenger.setMockMethodCallHandler(recorder, (call) async {
      switch (call.method) {
        case 'create':
          final id = (call.arguments as Map)['recorderId'];
          for (final name in ['events', 'eventsRecord']) {
            messenger.setMockMethodCallHandler(
              MethodChannel('com.llfbandit.record/$name/$id'),
              (_) async => null,
            );
          }
          return null;
        case 'isEncoderSupported':
          return true;
        case 'isRecording':
          calls++;
          return await nativeCheck();
        default:
          fail(
            'Offline skill lease attempted unexpected native ${call.method}',
          );
      }
    });
    // Create the plugin's legacy recorder handle without starting capture.
    // isRecording() returns false locally until a native handle exists.
    await AudioUtil.initRecorder(
      requestPermission: false,
      activateSession: false,
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(recorder, null);
    messenger.setMockMethodCallHandler(permissions, null);
  });

  test('reject native activity after legacy Dart flags were cleared', () async {
    final owner = Object();
    addTearDown(() => AudioUtil.releaseExternalCapture(owner));
    nativeCheck = () => true;
    expect(AudioUtil.isRecording, isFalse);
    await expectLater(
      AudioUtil.reserveExternalCapture(owner),
      throwsStateError,
    );
    expect(calls, 1);
    nativeCheck = () => false;
    await AudioUtil.reserveExternalCapture(owner);
    expect(calls, 2);
    AudioUtil.releaseExternalCapture(owner);
  });

  test('native status query failure releases only its own lease', () async {
    final owner = Object();
    final other = Object();
    addTearDown(() {
      AudioUtil.releaseExternalCapture(owner);
      AudioUtil.releaseExternalCapture(other);
    });
    nativeCheck = () => throw PlatformException(code: 'synthetic-check-error');
    await expectLater(
      AudioUtil.reserveExternalCapture(owner),
      throwsA(isA<PlatformException>()),
    );
    nativeCheck = () => false;
    await AudioUtil.reserveExternalCapture(other);
    AudioUtil.releaseExternalCapture(other);
  });

  test('reservation is held while native query is pending', () async {
    final owner = Object();
    final entered = Completer<void>();
    final check = Completer<bool>();
    addTearDown(() {
      if (!check.isCompleted) check.complete(false);
      AudioUtil.releaseExternalCapture(owner);
    });
    nativeCheck = () {
      entered.complete();
      return check.future;
    };
    final pending = AudioUtil.reserveExternalCapture(owner);
    await entered.future;
    await expectLater(
      AudioUtil.reserveExternalCapture(Object()),
      throwsStateError,
    );
    await expectLater(
      AudioUtil.startRecording(requestPermission: false),
      throwsStateError,
    );
    expect(
      () => AudioUtil.startWakeCapture(
        Object(),
        mayStart: () => true,
        onPcm: (_) {},
        onInputLost: () {},
      ),
      throwsStateError,
    );
    expect(calls, 1);
    AudioUtil.releaseExternalCapture(Object()); // Wrong owner has no effect.
    check.complete(false);
    await pending;
    await expectLater(
      AudioUtil.reserveExternalCapture(Object()),
      throwsStateError,
    );
    AudioUtil.releaseExternalCapture(owner);
  });

  test(
    'cancelled old native probe cannot acquire or clear a newer lease',
    () async {
      final oldOwner = Object();
      final newOwner = Object();
      final thirdOwner = Object();
      final entered = Completer<void>();
      final check = Completer<bool>();
      addTearDown(() {
        if (!check.isCompleted) check.complete(false);
        for (final owner in [oldOwner, newOwner, thirdOwner]) {
          AudioUtil.releaseExternalCapture(owner);
        }
      });
      nativeCheck = () {
        if (calls == 1) {
          entered.complete();
          return check.future;
        }
        return false;
      };
      final stale = AudioUtil.reserveExternalCapture(oldOwner);
      final staleFailure = expectLater(stale, throwsStateError);
      await entered.future;
      AudioUtil.releaseExternalCapture(oldOwner);
      final newer = AudioUtil.reserveExternalCapture(newOwner);
      check.complete(false);
      await staleFailure;
      await newer;
      await expectLater(
        AudioUtil.reserveExternalCapture(thirdOwner),
        throwsStateError,
      );
      AudioUtil.releaseExternalCapture(newOwner);
      await AudioUtil.reserveExternalCapture(thirdOwner);
      AudioUtil.releaseExternalCapture(thirdOwner);
    },
  );
}
