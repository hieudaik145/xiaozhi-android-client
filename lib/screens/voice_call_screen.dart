import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/conversation.dart';
import '../services/xiaozhi_service.dart';
import '../widgets/signal_face.dart';

enum _CallState { connecting, listening, speaking, interrupted, paused, error }

class VoiceCallScreen extends StatefulWidget {
  const VoiceCallScreen({
    super.key,
    required this.conversation,
    required this.service,
  });

  final Conversation conversation;
  final XiaozhiService service;

  @override
  State<VoiceCallScreen> createState() => _VoiceCallScreenState();
}

class _VoiceCallScreenState extends State<VoiceCallScreen>
    with WidgetsBindingObserver {
  static const _background = Color(0xff0a0e1a);
  static const _foreground = Color(0xfff5f7ff);
  static const _secondary = Color(0xffaebad1);
  static const _line = Color(0xff35425d);
  static const _teal = Color(0xff90f6e7);
  static const _violet = Color(0xffd2bbff);
  static const _amber = Color(0xffffda9f);
  static const _red = Color(0xffffad9f);

  XiaozhiService get _service => widget.service;
  _CallState _state = _CallState.connecting;
  int _epoch = 0;
  bool _starting = false;
  bool _ending = false;
  bool _interrupting = false;
  bool _foregroundApp = true;
  bool _muted = false;
  bool _cc = true;
  XiaozhiVoiceCaption? _currentCaption;
  Future<void>? _lastStop;

  bool get _active =>
      _state == _CallState.listening ||
      _state == _CallState.speaking ||
      _state == _CallState.interrupted;
  bool get _canRetry =>
      _state == _CallState.paused || _state == _CallState.error;

  @override
  void initState() {
    super.initState();
    _muted = _service.isMuted;
    WidgetsBinding.instance.addObserver(this);
    _service.addListener(_onServiceEvent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _state == _CallState.connecting) unawaited(_start());
    });
  }

  void _clearCaptions() {
    _currentCaption = null;
  }

  void _onServiceEvent(XiaozhiServiceEvent event) {
    if (!mounted || _ending || !_foregroundApp || !(_active || _starting)) {
      return;
    }
    if (event.type == XiaozhiServiceEventType.error ||
        event.type == XiaozhiServiceEventType.disconnected) {
      _epoch++;
      setState(() {
        _clearCaptions();
        _interrupting = false;
        _state = _CallState.error;
      });
      return;
    }
    if (event.type == XiaozhiServiceEventType.autoVoicePhase) {
      final phase = event.data;
      if (phase is! XiaozhiAutoVoicePhase) return;
      setState(() {
        _state = switch (phase) {
          XiaozhiAutoVoicePhase.listening => _CallState.listening,
          XiaozhiAutoVoicePhase.playing => _CallState.speaking,
          XiaozhiAutoVoicePhase.interrupted => _CallState.interrupted,
        };
      });
      return;
    }
    if (event.type != XiaozhiServiceEventType.voiceCaption ||
        !_cc ||
        _interrupting ||
        !_active) {
      return;
    }
    final caption = event.data;
    if (caption is! XiaozhiVoiceCaption) return;
    setState(() => _currentCaption = caption);
  }

  Future<void> _start() async {
    if (_ending || _starting || !_foregroundApp || _active) return;
    final recovering = _state == _CallState.error;
    final epoch = ++_epoch;
    setState(() {
      _starting = true;
      _clearCaptions();
      _state = _CallState.connecting;
    });
    try {
      if (recovering) {
        await _stop();
      } else {
        await _lastStop;
      }
      if (!_isCurrent(epoch)) return;
      _lastStop = null;
      await _service.switchToVoiceCallMode();
      if (!_isCurrent(epoch)) return;
      if (_service.isMuted != _muted) _service.toggleMute();
      await _service.startListeningCall();
      if (!_isCurrent(epoch)) return;
      if (_state == _CallState.connecting) {
        setState(() => _state = _CallState.listening);
      }
    } catch (_) {
      if (!_isCurrent(epoch)) return;
      setState(() {
        _clearCaptions();
        _state = _CallState.error;
      });
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  bool _isCurrent(int epoch) =>
      mounted && _epoch == epoch && !_ending && _foregroundApp;

  Future<void> _stop() => _lastStop ??= _stopSafely();

  Future<void> _stopSafely() async {
    try {
      await _service.switchToChatMode();
    } catch (_) {
      // Checkpoint only the UI. The shared service owns audio/connection cleanup.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!mounted || _ending || _foregroundApp) return;
      setState(() => _foregroundApp = true);
      return;
    }
    if (_ending ||
        !_foregroundApp ||
        (state != AppLifecycleState.hidden &&
            state != AppLifecycleState.paused &&
            state != AppLifecycleState.detached)) {
      return;
    }
    _epoch++;
    setState(() {
      _foregroundApp = false;
      _interrupting = false;
      _clearCaptions();
      _state = _CallState.paused;
    });
    unawaited(_stop());
  }

  @override
  void dispose() {
    _epoch++;
    _clearCaptions();
    WidgetsBinding.instance.removeObserver(this);
    _service.removeListener(_onServiceEvent);
    unawaited(_stop());
    super.dispose();
  }

  void _toggleMute() {
    if (!_active || _ending) return;
    _service.toggleMute();
    setState(() => _muted = _service.isMuted);
  }

  void _toggleCc() {
    if (_ending) return;
    setState(() {
      _clearCaptions();
      _cc = !_cc;
    });
  }

  Future<void> _interrupt() async {
    if (_ending ||
        _interrupting ||
        (_state != _CallState.speaking && _state != _CallState.interrupted)) {
      return;
    }
    final epoch = _epoch;
    setState(() {
      _clearCaptions();
      _interrupting = true;
    });
    try {
      await _service.sendAbortMessage();
    } catch (_) {
      if (_isCurrent(epoch)) {
        setState(() => _state = _CallState.interrupted);
      }
    } finally {
      if (_isCurrent(epoch)) setState(() => _interrupting = false);
    }
  }

  Future<void> _end() async {
    if (_ending) return;
    _epoch++;
    setState(() {
      _ending = true;
      _interrupting = false;
      _clearCaptions();
    });
    await _stop();
    if (mounted) Navigator.of(context).pop();
  }

  ({SignalFaceMood mood, String label, Color color}) get _appearance {
    if (_ending) {
      return (
        mood: SignalFaceMood.resting,
        label: 'Đang kết thúc',
        color: _amber,
      );
    }
    if (_interrupting) {
      return (
        mood: SignalFaceMood.resting,
        label: 'Đang ngắt phản hồi',
        color: _amber,
      );
    }
    return switch (_state) {
      _CallState.connecting => (
        mood: SignalFaceMood.connecting,
        label: 'Đang kết nối',
        color: _secondary,
      ),
      _CallState.listening when _muted => (
        mood: SignalFaceMood.resting,
        label: 'Không gửi tiếng',
        color: _amber,
      ),
      _CallState.listening => (
        mood: SignalFaceMood.listening,
        label: 'Đang nghe',
        color: _teal,
      ),
      _CallState.speaking => (
        mood: SignalFaceMood.speaking,
        label: 'AI đang trả lời',
        color: _violet,
      ),
      _CallState.interrupted || _CallState.paused => (
        mood: SignalFaceMood.resting,
        label: 'Tạm dừng',
        color: _amber,
      ),
      _CallState.error => (
        mood: SignalFaceMood.error,
        label: 'Không thể tiếp tục cuộc gọi',
        color: _red,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (mood: mood, label: status, color: color) = _appearance;
    final middleLabel = switch (_state) {
      _CallState.paused || _CallState.interrupted => 'Tiếp tục',
      _CallState.error => 'Thử lại',
      _ => 'Ngắt phản hồi',
    };

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_end());
      },
      child: Scaffold(
        backgroundColor: _background,
        appBar: AppBar(
          backgroundColor: _background,
          foregroundColor: _foreground,
          systemOverlayStyle: SystemUiOverlayStyle.light,
          elevation: 0,
          scrolledUnderElevation: 0,
          automaticallyImplyLeading: false,
          leading: IconButton(
            tooltip: 'Quay lại và kết thúc cuộc gọi',
            onPressed: _ending ? null : _end,
            icon: const Icon(Icons.arrow_back),
          ),
          title: const Row(
            children: [
              Icon(Icons.multiline_chart, size: 20),
              SizedBox(width: 7),
              Flexible(
                child: Text(
                  'RobotAI',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          actions: [
            Semantics(
              toggled: _cc,
              child: IconButton(
                key: const Key('voice-call-cc'),
                tooltip: _cc ? 'Tắt phụ đề' : 'Bật phụ đề',
                onPressed: _ending ? null : _toggleCc,
                icon: Icon(
                  _cc ? Icons.closed_caption : Icons.closed_caption_off,
                ),
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder:
                (context, bounds) => SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight:
                            (bounds.maxHeight - 36)
                                .clamp(0.0, double.infinity)
                                .toDouble(),
                        maxWidth: 460,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Column(
                            children: [
                              Text(
                                widget.conversation.title,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: _foreground,
                                  fontSize: 21,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 5),
                              const Text(
                                'Gọi rảnh tay',
                                style: TextStyle(color: _secondary),
                              ),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 350,
                                ),
                                child: AspectRatio(
                                  aspectRatio: 1.18,
                                  child: ExcludeSemantics(
                                    child: SignalFace(mood: mood),
                                  ),
                                ),
                              ),
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  status,
                                  key: const Key('voice-call-status'),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: color,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (_cc && _currentCaption != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 16),
                                  child: SizedBox(
                                    width: double.infinity,
                                    child: _caption(_currentCaption!),
                                  ),
                                ),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 20),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: _control(
                                    key: const Key('voice-call-mute'),
                                    label: _muted ? 'Bật tiếng' : 'Tắt tiếng',
                                    icon:
                                        _muted
                                            ? Icons.mic_off_outlined
                                            : Icons.mic_none,
                                    onPressed:
                                        _active && !_ending
                                            ? _toggleMute
                                            : null,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: _control(
                                    key: const Key('voice-call-action'),
                                    label: middleLabel,
                                    icon:
                                        _canRetry ||
                                                _state == _CallState.interrupted
                                            ? Icons.refresh
                                            : Icons.pan_tool_outlined,
                                    onPressed:
                                        _ending || _interrupting
                                            ? null
                                            : _canRetry
                                            ? (_starting || !_foregroundApp
                                                ? null
                                                : _start)
                                            : (_state == _CallState.speaking ||
                                                    _state ==
                                                        _CallState.interrupted
                                                ? _interrupt
                                                : null),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: _control(
                                    key: const Key('voice-call-end'),
                                    label: 'Kết thúc',
                                    icon: Icons.call_end,
                                    color: const Color(0xffff6f86),
                                    filled: true,
                                    onPressed: _ending ? null : _end,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          ),
        ),
      ),
    );
  }

  Widget _caption(XiaozhiVoiceCaption caption) {
    final isUser = caption.speaker == XiaozhiCaptionSpeaker.user;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xff11182a),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isUser ? 'Bạn' : 'Xiaozhi',
              style: TextStyle(
                color: isUser ? _teal : _violet,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              caption.text,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _foreground, fontSize: 16),
            ),
          ],
        ),
      ),
    );
  }

  Widget _control({
    required Key key,
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
    Color color = _foreground,
    bool filled = false,
  }) => TextButton(
    key: key,
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: color,
      disabledForegroundColor: _secondary,
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
            color:
                filled && onPressed != null ? color : const Color(0xff11182a),
            border: Border.all(color: _line),
          ),
          child: Icon(
            icon,
            color: filled && onPressed != null ? const Color(0xff1b0a16) : null,
          ),
        ),
        const SizedBox(height: 6),
        Text(label, textAlign: TextAlign.center),
      ],
    ),
  );
}
