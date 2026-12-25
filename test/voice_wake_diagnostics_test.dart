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

  test('same-clock first reply packet and PCM once per measured user turn', () {
    final records = <VoiceWakeDiagRecord>[];
    final d = VoiceWakeDiagnostics(VoiceWakeDiagScope.lockTurn, records.add)
      ..begin();
    final queue = VoiceWakePlayerQueueDiagnostics(d);
    d.noteReplyPacket(9); // No accepted user turn.
    for (var turn = 1; turn <= 3; turn++) {
      d.beginVoiceTurn();
      d.noteDirectSpeech();
      d.mark(VoiceWakeDiagEvent.sttAccepted);
      d.noteReplyPacket(0);
      d.noteReplyPacket(8);
      d.noteReplyPacket(7);
      queue.accepted(640);
      queue.accepted(640);
      d.mark(VoiceWakeDiagEvent.replyDrained);
      d.endVoiceTurn();
      d.noteReplyPacket(9); // A delayed packet cannot open a new turn.
      queue.accepted(640);
      final measured = records.where((r) => r.turn == turn).toList();
      expect(
        measured.map((r) => r.event),
        containsAllInOrder([
          VoiceWakeDiagEvent.sttAccepted,
          VoiceWakeDiagEvent.firstReplyPacket,
          VoiceWakeDiagEvent.firstPcmAccepted,
          VoiceWakeDiagEvent.replyDrained,
        ]),
      );
      final stt = measured.singleWhere(
        (r) => r.event == VoiceWakeDiagEvent.sttAccepted,
      );
      expect(stt.lastDirectSpeechMs, isNotNull);
      expect(stt.lastDirectSpeechMs!, lessThanOrEqualTo(stt.elapsedMs));
      final packet = measured.singleWhere(
        (r) => r.event == VoiceWakeDiagEvent.firstReplyPacket,
      );
      final pcm = measured.singleWhere(
        (r) => r.event == VoiceWakeDiagEvent.firstPcmAccepted,
      );
      expect(pcm.elapsedMs, greaterThanOrEqualTo(packet.elapsedMs));
      expect(pcm.scope, packet.scope);
      expect(pcm.toLogLine(), contains('turn=$turn'));
    }
    expect(
      records.where((r) => r.event == VoiceWakeDiagEvent.firstReplyPacket),
      hasLength(3),
    );
    expect(
      records.where((r) => r.event == VoiceWakeDiagEvent.firstPcmAccepted),
      hasLength(3),
    );
    queue.finish();
    d.end(VoiceWakeDiagReason.completed);
    d.noteReplyPacket(8);
    expect(
      records.where((r) => r.event == VoiceWakeDiagEvent.firstReplyPacket),
      hasLength(3),
    );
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
