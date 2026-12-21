import 'dart:typed_data';

/// Keeps PCM16 little-endian samples across arbitrary native stream boundaries.
class PcmFrameBuffer {
  PcmFrameBuffer({this.bytesPerFrame = 1920})
    : assert(bytesPerFrame > 0 && bytesPerFrame.isEven);

  final int bytesPerFrame;
  Uint8List _remainder = Uint8List(0);

  List<Uint8List> add(Uint8List bytes) {
    final data =
        Uint8List(_remainder.length + bytes.length)
          ..setAll(0, _remainder)
          ..setAll(_remainder.length, bytes);
    final full = data.length ~/ bytesPerFrame;
    final frames = [
      for (var i = 0; i < full; i++)
        Uint8List.sublistView(data, i * bytesPerFrame, (i + 1) * bytesPerFrame),
    ];
    _remainder = Uint8List.fromList(data.sublist(full * bytesPerFrame));
    return frames;
  }

  /// Only a normal end-of-turn pads the final partial frame. Cancel discards it.
  Uint8List? finish({required bool flush}) {
    final size = _remainder.length & ~1;
    final result =
        flush && size > 0
            ? (Uint8List(bytesPerFrame)..setRange(0, size, _remainder))
            : null;
    _remainder = Uint8List(0);
    return result;
  }
}
