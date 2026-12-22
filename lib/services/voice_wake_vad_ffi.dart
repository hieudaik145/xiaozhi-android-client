import 'dart:ffi';
import 'dart:typed_data';

/// One instance for one armed foreground capture, entirely local.
class NativeVoiceWakeVad {
  factory NativeVoiceWakeVad() {
    final lib = DynamicLibrary.open('librobotai_vad.so');
    final create = lib
        .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
          'robotai_vad_create',
        );
    final free = lib.lookupFunction<
      Void Function(Pointer<Void>),
      void Function(Pointer<Void>)
    >('robotai_vad_free');
    final frame = lib.lookupFunction<
      Pointer<Int16> Function(Pointer<Void>),
      Pointer<Int16> Function(Pointer<Void>)
    >('robotai_vad_frame');
    final process = lib.lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Int16>, Int32),
      int Function(Pointer<Void>, Pointer<Int16>, int)
    >('robotai_vad_process');
    final reset = lib.lookupFunction<
      Int32 Function(Pointer<Void>),
      int Function(Pointer<Void>)
    >('robotai_vad_reset');
    final handle = create();
    if (handle == nullptr) throw StateError('Không mở được bộ nhận tiếng nói.');
    final scratch = frame(handle);
    if (scratch == nullptr) {
      free(handle);
      throw StateError('Không mở được bộ đệm tiếng nói.');
    }
    return NativeVoiceWakeVad._(handle, scratch, process, reset, free);
  }

  NativeVoiceWakeVad._(
    this._handle,
    this._scratch,
    this._process,
    this._reset,
    this._free,
  );

  Pointer<Void> _handle;
  final Pointer<Int16> _scratch;
  final int Function(Pointer<Void>, Pointer<Int16>, int) _process;
  final int Function(Pointer<Void>) _reset;
  final void Function(Pointer<Void>) _free;

  // 0 quiet; 1 direct speech; 2 hangover from the pinned WebRTC core.
  int classify(Uint8List pcm) {
    if (_handle == nullptr || pcm.length != 640) {
      throw StateError('Khung tiếng nói không hợp lệ.');
    }
    final value = ByteData.sublistView(pcm);
    final samples = _scratch.asTypedList(320);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = value.getInt16(i * 2, Endian.little);
    }
    try {
      final result = _process(_handle, _scratch, samples.length);
      if (result < 0) throw StateError('Không nhận được tiếng nói.');
      return result;
    } finally {
      samples.fillRange(0, samples.length, 0);
    }
  }

  void reset() {
    if (_handle != nullptr && _reset(_handle) != 0) {
      throw StateError('Không đặt lại được bộ nhận tiếng nói.');
    }
  }

  void close() {
    if (_handle == nullptr) return;
    _free(_handle);
    _handle = nullptr;
  }
}
