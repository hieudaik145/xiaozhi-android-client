import 'package:ai_assistant/services/voice_wake_diagnostics.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/services/xiaozhi_websocket_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'wake diagnostics allow only typed safe labels and bounded numbers',
    () async {
      final entries = <VoiceWakeDiagRecord>[];
      final d = VoiceWakeDiagnostics(VoiceWakeDiagScope.lockTurn, entries.add);
      d.mark(VoiceWakeDiagEvent.recorderReady);
      expect(entries, isEmpty);
      d.begin();
      d.begin();
      await Future<void>.delayed(const Duration(milliseconds: 3));
      d.mark(VoiceWakeDiagEvent.inputSummary, frames: -20, bytes: 0x7fffffff);
      d.end(VoiceWakeDiagReason.commandWindow);
      d.end(VoiceWakeDiagReason.disposed);
      d.mark(VoiceWakeDiagEvent.commandExpired);
      expect(entries.map((r) => r.event), [
        VoiceWakeDiagEvent.attemptStarted,
        VoiceWakeDiagEvent.inputSummary,
        VoiceWakeDiagEvent.attemptEnded,
      ]);
      expect(entries[1].elapsedMs, greaterThanOrEqualTo(entries[0].elapsedMs));
      expect(entries[2].elapsedMs, greaterThanOrEqualTo(entries[1].elapsedMs));
      expect(entries[1].frames, 0);
      expect(entries[1].bytes, 1000000000);
      final schema = RegExp(
        r'^wake_diag scope=[a-z_]+ event=[a-z_]+ elapsed_ms=\d+( reason=[a-z_]+)?( frames=\d+)?( bytes=\d+)?$',
      );
      for (final r in entries) {
        expect(r.toLogLine(), matches(schema));
      }
      expect(entries.last.toLogLine(), contains('reason=command_window'));
    },
  );

  test('player diagnostics aggregate accepted feed; not per packet', () {
    final entries = <VoiceWakeDiagRecord>[];
    final d = VoiceWakeDiagnostics(VoiceWakeDiagScope.lock, entries.add)
      ..begin();
    final q = VoiceWakePlayerQueueDiagnostics(d);
    q.finish();
    q.accepted(0);
    q.accepted(640);
    q.accepted(120);
    q.accepted(800);
    q.finish();
    q.finish();
    expect(entries.map((r) => r.event), [
      VoiceWakeDiagEvent.attemptStarted,
      VoiceWakeDiagEvent.audioQueued,
      VoiceWakeDiagEvent.playerFeedSummary,
    ]);
    expect(entries.last.frames, 3);
    expect(entries.last.bytes, 1560);
  });

  test('classified connection errors remain distinct and exclude detail', () {
    final values = XiaozhiConnectionFailure.values;
    expect(
      values.map(voiceWakeConnectionReason).toSet(),
      hasLength(values.length),
    );
    expect(
      voiceWakeConnectionReason(XiaozhiConnectionFailure.closedBeforeHello),
      VoiceWakeDiagReason.closedBeforeHello,
    );
    expect(
      voiceWakeConnectionReason(XiaozhiConnectionFailure.tls),
      VoiceWakeDiagReason.tls,
    );
    expect(
      voiceWakeConnectionReason(XiaozhiConnectionFailure.httpRejected),
      VoiceWakeDiagReason.httpRejected,
    );
  });
}
