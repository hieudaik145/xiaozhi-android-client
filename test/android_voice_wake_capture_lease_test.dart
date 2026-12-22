import 'dart:async';

import 'package:ai_assistant/utils/audio_util.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.llfbandit.record/messages');
  const permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test(
    'wake cannot adopt a legacy recorder until native stop has settled',
    () async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var nativeActive = false;
      var starts = 0;
      var stops = 0;
      var failStop = false;
      final stopEntered = Completer<void>();
      final pendingStop = Completer<void>();
      messenger.setMockMethodCallHandler(permissions, (_) async => 1);
      messenger.setMockMethodCallHandler(channel, (call) async {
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
            return nativeActive;
          case 'startStream':
            expect(
              nativeActive,
              false,
              reason: 'native recorder cannot overlap',
            );
            starts++;
            nativeActive = true;
            return null;
          case 'stop':
            stops++;
            if (stops == 1) {
              stopEntered.complete();
              await pendingStop.future;
            }
            if (failStop) {
              throw PlatformException(code: 'SYNTHETIC_STOP_FAILURE');
            }
            nativeActive = false;
            return null;
          default:
            throw MissingPluginException(call.method);
        }
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(permissions, null);
      });

      final owner = Object();
      Future<void> arm(Object token) => AudioUtil.startWakeCapture(
        token,
        mayStart: () => true,
        onPcm: (_) {},
        onInputLost: () {},
      );

      await AudioUtil.startRecording(requestPermission: false);
      final stop = AudioUtil.stopRecording();
      await stopEntered.future.timeout(const Duration(seconds: 2));
      expect(AudioUtil.isRecording, false); // legacy flag already cleared
      expect(nativeActive, true); // platform stop still outstanding
      expect(() => arm(owner), throwsStateError);
      await expectLater(
        AudioUtil.startRecording(requestPermission: false),
        throwsStateError,
      );
      expect(starts, 1);

      pendingStop.complete();
      await stop;
      await arm(owner);
      expect(starts, 2);
      expect(nativeActive, true);
      await expectLater(AudioUtil.stopRecording(), throwsStateError);
      await AudioUtil.stopWakeCapture(Object()); // wrong owner
      expect(nativeActive, true);
      expect(stops, 1);
      // The manual chat/PTT recorder must not take over a live wake capture.
      await expectLater(
        AudioUtil.startRecording(requestPermission: false),
        throwsStateError,
      );
      expect(starts, 2);
      expect(nativeActive, true);
      await AudioUtil.stopWakeCapture(owner);
      expect(nativeActive, false);

      await AudioUtil.startRecording(requestPermission: false);
      expect(starts, 3, reason: 'manual recording works after wake stops');
      expect(nativeActive, true);
      failStop = true;
      await expectLater(
        AudioUtil.stopRecording(),
        throwsA(isA<PlatformException>()),
      );
      expect(nativeActive, true);
      final other = Object();
      await expectLater(arm(other), throwsStateError);
      final attempts = stops;
      await AudioUtil.stopWakeCapture(other);
      expect(stops, attempts, reason: 'wake must not stop legacy-owned input');
      expect(nativeActive, true);
      failStop = false;
      await AudioUtil.releaseHomeRecorder();
      expect(nativeActive, false);
    },
  );
}
