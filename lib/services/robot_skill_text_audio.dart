import 'dart:async';
import 'dart:typed_data';
import 'xiaozhi_service.dart';

/// Explicit text-only cloud fallback for Skills. Never opens capture or plays
/// server audio. A response is display text, not a device command.
class RobotSkillTextOnlyAudio implements XiaozhiAudio {
  const RobotSkillTextOnlyAudio();
  @override
  Stream<Uint8List> get frames => const Stream.empty();
  @override
  Future<void> start() async {
    throw StateError('No microphone in skill text fallback');
  }

  @override
  Future<void> stop({required bool flush}) async {}
  @override
  Future<void> play(Uint8List bytes) async {}
  @override
  Future<void> stopPlaying() async {}
  @override
  void setMuted(bool muted) {}
}
