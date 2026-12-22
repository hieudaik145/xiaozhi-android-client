import 'dart:typed_data';

class NativeVoiceWakeVad {
  NativeVoiceWakeVad() {
    throw UnsupportedError('Chờ nghe chỉ khả dụng trên Android.');
  }

  bool accepts(Uint8List pcm) => throw UnsupportedError('Chưa hỗ trợ VAD.');
  void reset() {}
  void close() {}
}
