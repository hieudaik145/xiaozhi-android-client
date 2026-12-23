import 'dart:async';
import 'dart:typed_data';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_pcm_player/flutter_pcm_player.dart';
import 'package:flutter/widgets.dart';
import 'package:opus_dart/opus_dart.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'pcm_frame_buffer.dart';
import 'voice_diagnostics.dart';

class AudioUtil {
  static const int sampleRate = 16000;
  static const int channels = 1;
  static final _recorder = AudioRecorder();
  static final _buffer = PcmFrameBuffer();
  static final _frames = StreamController<Uint8List>.broadcast(sync: true);
  static StreamSubscription<Uint8List>? _recording;
  static FlutterPcmPlayer? _player;
  static bool _isRecording = false;
  static bool _openingRecorder = false;
  static Future<void>? _legacyStop;
  static bool _releasingRecorder = false;
  static bool _wakeAttemptedNative = false;
  static Object? _wakeOwner;
  static Object? _externalMicOwner;

  /// Reserve synchronously before probing the legacy native recorder. A failed
  /// platform stop can leave it active after the Dart flags have been cleared.
  /// An asynchronous cancellation may release this lease; never adopt or clear
  /// a newer owner's reservation when the stale probe returns.
  static Future<void> reserveExternalCapture(Object owner) async {
    if (_externalMicOwner != null ||
        _wakeOwner != null ||
        _isRecording ||
        _openingRecorder ||
        _legacyStop != null ||
        _releasingRecorder) {
      throw StateError('Mic đang được sử dụng.');
    }
    _externalMicOwner = owner;
    try {
      final nativeActive = await _recorder.isRecording();
      if (!identical(_externalMicOwner, owner) || nativeActive) {
        throw StateError('Mic chưa sẵn sàng.');
      }
    } catch (_) {
      releaseExternalCapture(owner);
      rethrow;
    }
  }

  static void releaseExternalCapture(Object owner) {
    if (identical(owner, _externalMicOwner)) _externalMicOwner = null;
  }

  static Future<void>? _wakeOpening;
  static bool _muted = false;
  static int _playEpoch = 0;
  static Future<void> _playback = Future.value();
  static final _encoder = SimpleOpusEncoder(
    sampleRate: sampleRate,
    channels: channels,
    application: Application.voip,
  );
  static final _decoder = SimpleOpusDecoder(
    sampleRate: sampleRate,
    channels: channels,
  );

  static Stream<Uint8List> get audioStream => _frames.stream;
  static bool get isRecording => _isRecording;

  static Future<void> initRecorder({
    VoiceDiagnostics? diagnostics,
    bool requestPermission = true,
    bool Function()? mayStart,
    bool activateSession = true,
  }) async {
    diagnostics?.count(VoiceMetric.micPermissionCheck);
    final bool granted;
    try {
      granted =
          (await (requestPermission
                  ? Permission.microphone.request()
                  : Permission.microphone.status))
              .isGranted;
    } catch (_) {
      diagnostics?.count(VoiceMetric.micPermissionError);
      rethrow;
    }
    diagnostics?.count(
      granted ? VoiceMetric.micAllowed : VoiceMetric.micDenied,
    );
    if (!granted) {
      throw StateError('Cần cấp quyền dùng mic.');
    }
    _requireStart(mayStart);
    if (!await _recorder.isEncoderSupported(AudioEncoder.pcm16bits)) {
      diagnostics?.count(VoiceMetric.pcmUnsupported);
      throw StateError('Thiết bị này không hỗ trợ ghi âm PCM.');
    }
    final session = await AudioSession.instance;
    await session.configure(
      const AudioSessionConfiguration(
        avAudioSessionCategory: AVAudioSessionCategory.playAndRecord,
        avAudioSessionCategoryOptions:
            AVAudioSessionCategoryOptions.allowBluetooth,
        avAudioSessionMode: AVAudioSessionMode.voiceChat,
        androidAudioAttributes: AndroidAudioAttributes(
          contentType: AndroidAudioContentType.speech,
          usage: AndroidAudioUsage.voiceCommunication,
        ),
      ),
    );
    _requireStart(mayStart);
    if (activateSession && !await session.setActive(true)) {
      diagnostics?.count(VoiceMetric.audioFocusDenied);
      throw StateError('Phiên âm thanh hiện không khả dụng.');
    }
  }

  static Future<void> initPlayer({VoiceDiagnostics? diagnostics}) async {
    if (_player != null) return;
    final player = FlutterPcmPlayer();
    try {
      await player.initialize();
      await player.play();
      _player = player;
      diagnostics?.count(VoiceMetric.playerInitOk);
    } catch (_) {
      diagnostics?.count(VoiceMetric.playerInitError);
      rethrow;
    }
  }

  static void setMuted(bool muted) {
    _muted = muted;
    _buffer.finish(flush: false);
  }

  static void _requireStart(bool Function()? mayStart) {
    if (mayStart?.call() == false) {
      throw StateError('Lượt ghi âm đã hủy.');
    }
  }

  static Future<void> startRecording({
    VoiceDiagnostics? diagnostics,
    bool requestPermission = true,
    bool Function()? mayStart,
  }) async {
    if (_externalMicOwner != null ||
        _wakeOwner != null ||
        _openingRecorder ||
        _legacyStop != null ||
        _releasingRecorder) {
      throw StateError('Mic đang được sử dụng.');
    }
    if (_isRecording) {
      diagnostics?.count(VoiceMetric.recorderAlreadyRunning);
      return;
    }
    _openingRecorder = true;
    try {
      await _openRecording(
        diagnostics: diagnostics,
        requestPermission: requestPermission,
        mayStart: mayStart,
      );
    } finally {
      _openingRecorder = false;
    }
  }

  /// Local wake and legacy push/call cannot drive the native recorder together.
  /// Reserve synchronously before permission/plugin work; the same owner keeps
  /// the recorder across wake, cold hello, playback, and return to standby.
  static Future<void> startWakeCapture(
    Object owner, {
    required bool Function() mayStart,
    required void Function(Uint8List) onPcm,
    required void Function() onInputLost,
  }) {
    if (_externalMicOwner != null ||
        _wakeOwner != null ||
        _openingRecorder ||
        _isRecording ||
        _legacyStop != null ||
        _releasingRecorder) {
      throw StateError('Mic đang được sử dụng.');
    }
    _wakeOwner = owner;
    return _wakeOpening = _openWakeRecording(
      mayStart:
          () =>
              identical(_wakeOwner, owner) &&
              WidgetsBinding.instance.lifecycleState ==
                  AppLifecycleState.resumed &&
              mayStart(),
      onPcm: onPcm,
      onInputLost: onInputLost,
    );
  }

  static Future<void> _openWakeRecording({
    required bool Function() mayStart,
    required void Function(Uint8List) onPcm,
    required void Function() onInputLost,
  }) async {
    // A failed legacy platform stop can clear the Dart flag but leave native
    // capture alive. Do not adopt or stop native capture owned by another path.
    if (await _recorder.isRecording()) {
      throw StateError('Mic đang được sử dụng.');
    }
    _requireStart(mayStart);
    _wakeAttemptedNative = true;
    await _openRecording(
      requestPermission: false,
      mayStart: mayStart,
      onPcm: onPcm,
      onInputLost: onInputLost,
    );
  }

  static Future<void> stopWakeCapture(Object owner) async {
    if (!identical(_wakeOwner, owner)) return;
    try {
      await _wakeOpening;
    } catch (_) {
      // A failed native open can still require stop or session cleanup.
    }
    if (_wakeAttemptedNative) {
      await _stopRecording();
      await _releaseRecorder();
      _wakeAttemptedNative = false;
    }
    _wakeOpening = null;
    _wakeOwner = null;
  }

  static Future<void> _openRecording({
    VoiceDiagnostics? diagnostics,
    required bool requestPermission,
    bool Function()? mayStart,
    void Function(Uint8List)? onPcm,
    void Function()? onInputLost,
  }) async {
    _requireStart(mayStart);
    await initRecorder(
      diagnostics: diagnostics,
      requestPermission: requestPermission,
      mayStart: mayStart,
      activateSession: onPcm == null,
    );
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      diagnostics?.count(VoiceMetric.foregroundRequired);
      throw StateError('Mở ứng dụng để ghi âm.');
    }
    _requireStart(mayStart);
    _buffer.finish(flush: false);
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: channels,
      ),
    );
    _isRecording = true;
    // A platform start already sent before cancellation may return late. Do
    // not subscribe, send frames, or leave the recorder running in this case.
    if (mayStart?.call() == false) {
      await _stopRecording(diagnostics: diagnostics);
      _requireStart(mayStart);
    }
    _recording = stream.listen(
      (data) {
        if (!_isRecording) return;
        if (onPcm != null) {
          if (mayStart?.call() != false) onPcm(data);
          return;
        }
        diagnostics?.count(VoiceMetric.pcmChunks);
        diagnostics?.count(VoiceMetric.pcmBytes, data.length);
        if (_muted) {
          diagnostics?.count(VoiceMetric.pcmMutedChunks);
          return;
        }
        try {
          for (final frame in _buffer.add(data)) {
            _emitFrame(frame, diagnostics);
          }
        } catch (_) {
          diagnostics?.count(VoiceMetric.encodeErrors);
          _frames.addError(StateError('Mã hóa âm thanh thất bại.'));
        }
      },
      onError: (Object _) {
        if (_isRecording) {
          if (onInputLost != null) {
            onInputLost();
            return;
          }
          diagnostics?.count(VoiceMetric.recorderStreamError);
          _frames.addError(StateError('Luồng ghi âm bị lỗi.'));
        }
      },
      onDone: () {
        if (_isRecording) {
          if (onInputLost != null) {
            onInputLost();
            return;
          }
          diagnostics?.count(VoiceMetric.recorderStreamEnded);
          _frames.addError(StateError('Luồng ghi âm đã kết thúc.'));
        }
      },
    );
  }

  static void _emitFrame(Uint8List bytes, VoiceDiagnostics? diagnostics) {
    final data = ByteData.sublistView(bytes);
    final pcm = Int16List(bytes.length ~/ 2);
    var checkSignal =
        diagnostics != null && diagnostics.active && !diagnostics.hasPcmSignal;
    for (var i = 0; i < pcm.length; i++) {
      final sample = data.getInt16(i * 2, Endian.little);
      pcm[i] = sample;
      if (checkSignal && sample.abs() >= 128) {
        // One coarse non-silence bit for the attempt. No amplitude, samples,
        // audio timings or audio bytes exposed to the diagnostics.
        diagnostics?.count(VoiceMetric.pcmSignalSeen);
        checkSignal = false;
      }
    }
    final encoded = _encoder.encode(input: pcm);
    diagnostics?.count(VoiceMetric.encodedFrames);
    _frames.add(Uint8List.fromList(encoded));
  }

  static Future<void> stopRecording({
    bool flush = false,
    VoiceDiagnostics? diagnostics,
  }) async {
    if (_wakeOwner != null) {
      throw StateError('Mic đang được sử dụng.');
    }
    if (_legacyStop case final pending?) {
      await pending;
      return;
    }
    if (_releasingRecorder) throw StateError('Mic đang dừng.');
    final stop =
        _legacyStop = _stopRecording(flush: flush, diagnostics: diagnostics);
    try {
      await stop;
    } finally {
      if (identical(_legacyStop, stop)) _legacyStop = null;
    }
  }

  static Future<void> _stopRecording({
    bool flush = false,
    VoiceDiagnostics? diagnostics,
  }) async {
    if (!_isRecording) return;
    if (!flush) _isRecording = false;
    try {
      await _recorder.stop();
      final tail = _buffer.finish(flush: flush);
      if (tail != null) {
        try {
          _emitFrame(tail, diagnostics);
        } catch (_) {
          diagnostics?.count(VoiceMetric.encodeErrors);
          rethrow;
        }
      }
    } finally {
      _isRecording = false;
      _buffer.finish(flush: false);
      await _recording?.cancel();
      _recording = null;
    }
  }

  /// Only the owner of the Home recorder may call this after its queued audio
  /// work settles. Confirm native state rather than trusting the Dart flag on
  /// a failed plugin stop, then release the audio session.
  static Future<void> releaseHomeRecorder() async {
    if (_externalMicOwner != null ||
        _wakeOwner != null ||
        _openingRecorder ||
        _legacyStop != null ||
        _releasingRecorder) {
      throw StateError('Mic đang được sử dụng.');
    }
    _releasingRecorder = true;
    try {
      await _releaseRecorder();
    } finally {
      _releasingRecorder = false;
    }
  }

  static Future<void> _releaseRecorder() async {
    if (await _recorder.isRecording()) {
      await _recorder.stop();
    }
    if (await _recorder.isRecording()) {
      throw StateError('Chưa dừng được mic.');
    }
    final session = await AudioSession.instance;
    await session.setActive(false);
  }

  static Future<void> playOpusData(
    Uint8List opusData, {
    VoiceDiagnostics? diagnostics,
    void Function(int)? onPlayerFeed,
  }) {
    final epoch = _playEpoch;
    final play = _playback.then((_) async {
      if (epoch != _playEpoch) {
        diagnostics?.count(VoiceMetric.playbackDiscarded);
        return;
      }
      await initPlayer(diagnostics: diagnostics);
      if (epoch != _playEpoch) {
        diagnostics?.count(VoiceMetric.playbackDiscarded);
        return;
      }
      final Int16List pcm;
      try {
        pcm = _decoder.decode(input: opusData);
        diagnostics?.count(VoiceMetric.decodedFrames);
      } catch (_) {
        diagnostics?.count(VoiceMetric.decodeErrors);
        rethrow;
      }
      final bytes = Uint8List(pcm.length * 2);
      final data = ByteData.sublistView(bytes);
      for (var i = 0; i < pcm.length; i++) {
        data.setInt16(i * 2, pcm[i], Endian.little);
      }
      final player = _player;
      if (player == null) {
        diagnostics?.count(VoiceMetric.playbackDiscarded);
        return;
      }
      try {
        await player.feed(bytes);
        // Plugin channel accepted it; native queue/speaker output is unproven.
        diagnostics?.count(VoiceMetric.playerFeedOk);
        diagnostics?.count(VoiceMetric.playerPcmBytes, bytes.length);
      } catch (_) {
        diagnostics?.count(VoiceMetric.playerFeedError);
        rethrow;
      }
      // Report only a current plugin feed acceptance and only the decoded
      // byte count. The wake adapters supply this hook in debug builds.
      if (epoch == _playEpoch) onPlayerFeed?.call(bytes.length);
    });
    _playback = play.catchError((Object _) {});
    return play;
  }

  /// Wait for the native playback cursor, not the Dart feed futures alone.
  /// A stalled or unsupported player fails closed; the call can be interrupted.
  static Future<bool> waitForPlaybackDrain() async {
    final epoch = _playEpoch;
    const limit = Duration(seconds: 4);
    const interval = Duration(milliseconds: 40);
    const acousticTail = Duration(milliseconds: 120);
    final elapsed = Stopwatch()..start();
    try {
      await _playback.timeout(limit);
      while (_playEpoch == epoch && elapsed.elapsed < limit) {
        final player = _player;
        if (player == null) return true;
        final pending = await player.pendingPcmFrames().timeout(
          limit - elapsed.elapsed,
        );
        if (pending < 0) return false;
        if (pending == 0) {
          if (elapsed.elapsed + acousticTail >= limit) return false;
          await Future<void>.delayed(acousticTail);
          if (_playEpoch != epoch) return false;
          final afterTail = await player.pendingPcmFrames().timeout(
            limit - elapsed.elapsed,
          );
          if (afterTail <= 0) return afterTail == 0;
        } else {
          await Future<void>.delayed(interval);
        }
      }
    } catch (_) {
      // Method errors/timeout are not evidence the speaker is clear.
    }
    return false;
  }

  static Future<void> stopPlaying() async {
    ++_playEpoch;
    await _playback;
    final player = _player;
    _player = null;
    await player?.release();
  }
}