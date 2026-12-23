import '../design/robot_ui.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../models/xiaozhi_config.dart';
import '../providers/config_provider.dart';
import '../services/xiaozhi_connection_check.dart';

/// Shows connection status only; does not display addresses or profile secrets.
class XiaozhiConnectionCheckDialog extends StatefulWidget {
  const XiaozhiConnectionCheckDialog({
    super.key,
    required this.profile,
    required this.profiles,
    required this.check,
  });

  final XiaozhiConfig profile;
  final ConfigProvider profiles;
  final XiaozhiConnectionCheck check;

  @override
  State<XiaozhiConnectionCheckDialog> createState() =>
      _XiaozhiConnectionCheckDialogState();
}

class _XiaozhiConnectionCheckDialogState
    extends State<XiaozhiConnectionCheckDialog>
    with WidgetsBindingObserver {
  XiaozhiCheckOutcome? _outcome;
  bool _running = false;

  bool get _isCurrent =>
      !widget.profiles.loadFailed &&
      widget.profiles.xiaozhiConfigs.any(
        (item) => identical(item, widget.profile),
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.profiles.addListener(_profileChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _outcome == null &&
          ModalRoute.of(context)?.isCurrent == true) {
        unawaited(_run());
      }
    });
  }

  void _profileChanged() {
    if (!_isCurrent && _outcome != XiaozhiCheckOutcome.stale) {
      _stop(XiaozhiCheckOutcome.stale);
    }
  }

  Future<void> _run() async {
    if (!_isCurrent) {
      _stop(XiaozhiCheckOutcome.stale);
      return;
    }
    _running = true;
    final XiaozhiCheckOutcome result;
    try {
      result = await widget.check.run(widget.profile);
    } catch (_) {
      // The transport only reports typed outcomes; never show exceptions.
      _finish(XiaozhiCheckOutcome.unavailable);
      return;
    }
    _finish(result);
  }

  void _finish(XiaozhiCheckOutcome result) {
    if (!mounted || !_running || _outcome != null) return;
    _running = false;
    setState(() {
      _outcome = _isCurrent ? result : XiaozhiCheckOutcome.stale;
    });
  }

  void _stop(XiaozhiCheckOutcome result) {
    _cancelRunning();
    setState(() => _outcome = result);
  }

  void _cancelRunning() {
    if (!_running) return;
    _running = false;
    unawaited(_cancelSafely());
  }

  Future<void> _cancelSafely() async {
    try {
      await widget.check.cancel();
    } catch (_) {
      // No transport detail belongs in UI or app logs.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_outcome == null &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached)) {
      _stop(XiaozhiCheckOutcome.cancelled);
    }
  }

  @override
  void dispose() {
    widget.profiles.removeListener(_profileChanged);
    WidgetsBinding.instance.removeObserver(this);
    _cancelRunning();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final outcome = _outcome;
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancelRunning();
      },
      child: RobotPage(
        title: 'Kiểm tra kết nối',
        children: [
          const RobotNotice(
            'Chỉ kiểm tra kết nối',
            'Không bật mic hoặc gửi hội thoại.',
          ),
          Text(
            widget.profile.name,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 24),
          if (outcome == null) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 16),
            const Text('Đang kiểm tra kết nối…'),
          ] else
            Semantics(
              liveRegion: true,
              child: RobotNotice(
                outcome == XiaozhiCheckOutcome.verified
                    ? 'Kết nối thành công'
                    : 'Kết quả kiểm tra',
                _message(outcome),
                icon:
                    outcome == XiaozhiCheckOutcome.verified
                        ? Icons.check_circle_outline
                        : Icons.info_outline,
                error: outcome != XiaozhiCheckOutcome.verified,
              ),
            ),
        ],
        footer:
            outcome == null
                ? OutlinedButton(
                  onPressed: () => _stop(XiaozhiCheckOutcome.cancelled),
                  child: const Text('Dừng kiểm tra'),
                )
                : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (outcome != XiaozhiCheckOutcome.stale)
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () {
                            setState(() => _outcome = null);
                            unawaited(_run());
                          },
                          child: const Text('Kiểm tra lại'),
                        ),
                      ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Đóng'),
                    ),
                  ],
                ),
      ),
    );
  }

  static String _message(XiaozhiCheckOutcome outcome) => switch (outcome) {
    XiaozhiCheckOutcome.verified =>
      'Đã kết nối tới máy chủ Xiaozhi. Chưa kiểm tra ghép thiết bị hoặc phản hồi chat/thoại.',
    XiaozhiCheckOutcome.busy =>
      'Chưa thể kiểm tra vì app đang có kết nối Xiaozhi khác. Thoát cuộc trò chuyện, cuộc gọi hoặc lần kiểm tra đang mở rồi thử lại.',
    XiaozhiCheckOutcome.invalidAddress =>
      'Địa chỉ WebSocket không hợp lệ. Kiểm tra lại địa chỉ đã lưu; dùng WSS nếu hồ sơ có token.',
    XiaozhiCheckOutcome.rejected =>
      'Máy chủ từ chối mở kết nối. Kiểm tra địa chỉ và quyền kết nối với quản trị viên máy chủ.',
    XiaozhiCheckOutcome.closedBeforeHello =>
      'WebSocket đã mở, nhưng máy chủ đóng kết nối trước khi gửi gói chào Xiaozhi. Kiểm tra cấu hình và chính sách kết nối của máy chủ.',
    XiaozhiCheckOutcome.tlsError =>
      'Không thiết lập được kết nối bảo mật. Kiểm tra chứng chỉ máy chủ và ngày giờ trên thiết bị.',
    XiaozhiCheckOutcome.noHello =>
      'Máy chủ đã mở WebSocket nhưng không gửi gói chào Xiaozhi. Kiểm tra đường dẫn WebSocket và cấu hình máy chủ.',
    XiaozhiCheckOutcome.invalidHello =>
      'Gói chào Xiaozhi không hợp lệ hoặc không tương thích. Kiểm tra phiên bản giao thức trên máy chủ.',
    XiaozhiCheckOutcome.timedOut =>
      'Hết thời gian chờ kết nối. Kiểm tra mạng và thử lại sau.',
    XiaozhiCheckOutcome.unavailable =>
      'Chưa thể kết nối. Kiểm tra mạng, địa chỉ máy chủ rồi thử lại.',
    XiaozhiCheckOutcome.cancelled => 'Đã dừng kiểm tra.',
    XiaozhiCheckOutcome.stale =>
      'Hồ sơ đã thay đổi. Quay lại và kiểm tra lại hồ sơ hiện tại.',
  };
}
