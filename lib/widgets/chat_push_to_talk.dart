import 'package:flutter/material.dart';

enum ChatPushToTalkPhase { idle, starting, recording, cancelling, finishing }

/// Presents pointer hold-to-talk and an independent, accessible tap workflow.
/// The screen owns recording state, permissions and async cancellation.
class ChatPushToTalk extends StatefulWidget {
  const ChatPushToTalk({
    super.key,
    required this.phase,
    required this.enabled,
    required this.signalPalette,
    required this.onHoldStart,
    required this.onHoldRelease,
    required this.onAbort,
    required this.onTapStart,
    required this.onSwitchKeyboard,
    required this.onSwipeCancelChanged,
  });

  final ChatPushToTalkPhase phase;
  final bool enabled;
  final bool signalPalette;
  final VoidCallback onHoldStart;
  final VoidCallback onHoldRelease;
  final VoidCallback onAbort;
  final VoidCallback onTapStart;
  final VoidCallback onSwitchKeyboard;
  final ValueChanged<bool> onSwipeCancelChanged;

  @override
  State<ChatPushToTalk> createState() => _ChatPushToTalkState();
}

class _ChatPushToTalkState extends State<ChatPushToTalk> {
  static const _cancelThreshold = 56.0;

  int? _pointer;
  bool _pointerCanStart = false;
  bool _holding = false;
  bool _tapStarting = false;
  bool _swipeCancel = false;

  bool get _canStart =>
      widget.enabled && widget.phase == ChatPushToTalkPhase.idle;

  void _startTap() {
    if (!_canStart || _holding || _tapStarting) return;
    _tapStarting = true;
    widget.onTapStart();
    // Resolve ownership before another pointer can interpret this start as
    // its own. The parent then gates starts with its real recording phase.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _tapStarting = false;
    });
  }

  void _setSwipeCancel(bool next) {
    if (_swipeCancel == next) return;
    setState(() => _swipeCancel = next);
    widget.onSwipeCancelChanged(next);
  }

  void _finishAction(VoidCallback action) {
    _holding = false;
    _setSwipeCancel(false);
    action();
  }

  void _abortHold() {
    if (_holding) _finishAction(widget.onAbort);
  }

  Widget _action(
    String id,
    String label,
    ButtonStyle style,
    VoidCallback? activate,
  ) => Semantics(
    key: Key(id),
    container: true,
    button: true,
    enabled: activate != null,
    label: label,
    onTap: activate,
    excludeSemantics: true,
    child: TextButton(
      onPressed: activate,
      style: style,
      child: Text(label, textAlign: TextAlign.center),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final phase = widget.phase;
    final recording = phase == ChatPushToTalkPhase.recording;
    final opening = phase == ChatPushToTalkPhase.starting;
    final mayAbort =
        opening || recording || phase == ChatPushToTalkPhase.cancelling;
    final wantsCancel = mayAbort && _swipeCancel;
    final colors = Theme.of(context).colorScheme;
    final signal = widget.signalPalette;
    final ink = signal ? const Color(0xfff4f7ff) : colors.onSurface;
    final quietInk = signal ? const Color(0xffaebad1) : colors.onSurfaceVariant;
    final accent = signal ? const Color(0xff90f6e7) : colors.primary;
    final danger = signal ? const Color(0xffffada9) : colors.error;
    final surface = signal ? const Color(0xff11182a) : colors.surfaceContainer;
    final liveSurface =
        signal ? const Color(0xff172b34) : colors.primaryContainer;
    final liveInk = signal ? accent : colors.onPrimaryContainer;
    final cancelSurface =
        signal ? const Color(0xff2b1e2d) : colors.errorContainer;
    final cancelInk = signal ? danger : colors.onErrorContainer;
    final border = signal ? const Color(0xff35425d) : colors.outlineVariant;
    final status = switch (phase) {
      _ when wantsCancel => 'Thả tay để hủy',
      ChatPushToTalkPhase.idle =>
        _canStart ? 'Giữ để nói' : 'Chưa thể nói lúc này',
      ChatPushToTalkPhase.starting => 'Đang mở mic…',
      ChatPushToTalkPhase.recording => 'Đang thu âm',
      ChatPushToTalkPhase.cancelling => 'Đang hủy…',
      ChatPushToTalkPhase.finishing => 'Đang kết thúc…',
    };
    final statusInk =
        wantsCancel
            ? cancelInk
            : recording
            ? liveInk
            : phase == ChatPushToTalkPhase.idle && !_canStart
            ? quietInk
            : ink;
    final holdSurface =
        wantsCancel
            ? cancelSurface
            : recording
            ? liveSurface
            : surface;
    final actionStyle = TextButton.styleFrom(
      minimumSize: const Size(48, 48),
      foregroundColor: accent,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    );

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Listener(
            key: const Key('chat-ptt-hold'),
            onPointerDown: (event) {
              if (_pointer != null) return;
              _pointer = event.pointer;
              _pointerCanStart = _canStart;
            },
            onPointerUp: (event) {
              if (_pointer != event.pointer) return;
              _pointer = null;
              _pointerCanStart = false;
            },
            onPointerCancel: (event) {
              if (_pointer != event.pointer) return;
              _pointer = null;
              _pointerCanStart = false;
              _abortHold();
            },
            child: GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              // Keep the recognizer alive across starting/recording rebuilds.
              onLongPressStart: (_) {
                if (!_pointerCanStart || !_canStart || _holding || _tapStarting)
                  return;
                _holding = true;
                widget.onHoldStart();
              },
              onLongPressMoveUpdate: (event) {
                if (!_holding) return;
                _setSwipeCancel(-event.offsetFromOrigin.dy > _cancelThreshold);
              },
              onLongPressEnd: (_) {
                if (!_holding) return;
                _finishAction(
                  _swipeCancel ? widget.onAbort : widget.onHoldRelease,
                );
              },
              onLongPressCancel: _abortHold,
              child: Semantics(
                liveRegion: true,
                child: Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 52),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: holdSurface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color:
                          wantsCancel
                              ? cancelInk
                              : recording
                              ? liveInk
                              : border,
                    ),
                  ),
                  child: Text(
                    status,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: statusInk,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_holding && recording && !wantsCancel)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Thả để kết thúc · Vuốt lên để hủy',
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: quietInk),
              ),
            ),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              if (phase == ChatPushToTalkPhase.idle)
                _action(
                  'chat-ptt-start',
                  'Chạm để nói',
                  actionStyle,
                  _canStart ? _startTap : null,
                ),
              if (recording)
                _action(
                  'chat-ptt-finish',
                  'Kết thúc lượt nói',
                  actionStyle,
                  () => _finishAction(widget.onHoldRelease),
                ),
              if (mayAbort)
                _action(
                  'chat-ptt-cancel',
                  'Hủy',
                  actionStyle.copyWith(
                    foregroundColor: WidgetStatePropertyAll(danger),
                  ),
                  () => _finishAction(widget.onAbort),
                ),
              IconButton(
                key: const Key('chat-ptt-keyboard'),
                onPressed: () => _finishAction(widget.onSwitchKeyboard),
                tooltip: 'Chuyển sang bàn phím',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                color: quietInk,
                icon: const Icon(Icons.keyboard_alt_outlined),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
