import 'dart:typed_data';
import 'package:ai_assistant/utils/pcm_frame_buffer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'fragmented PCM produces exact full frames without dropping future samples',
    () {
      final reblock = PcmFrameBuffer(bytesPerFrame: 8);
      expect(reblock.add(Uint8List.fromList([1, 2, 3])), isEmpty);
      final frames = reblock.add(
        Uint8List.fromList(List.generate(18, (i) => i + 4)),
      );
      expect(frames, [
        [1, 2, 3, 4, 5, 6, 7, 8],
        [9, 10, 11, 12, 13, 14, 15, 16],
      ]);
      expect(reblock.finish(flush: true), [17, 18, 19, 20, 0, 0, 0, 0]);
      expect(reblock.finish(flush: true), isNull);
    },
  );

  test('abort discards any partial final frame; next capture starts clean', () {
    final reblock = PcmFrameBuffer(bytesPerFrame: 4);
    reblock.add(Uint8List.fromList([1, 2]));
    expect(reblock.finish(flush: false), isNull);
    expect(reblock.add(Uint8List.fromList([3, 4, 5, 6])), [
      [3, 4, 5, 6],
    ]);
  });
}
