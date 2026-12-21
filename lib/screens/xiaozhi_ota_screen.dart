import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/config_provider.dart';
import '../services/xiaozhi_ota_service.dart';

class XiaozhiOtaScreen extends StatefulWidget {
  const XiaozhiOtaScreen({
    super.key,
    this.createSession,
    this.initialEndpoint = defaultXiaozhiOtaUrl,
  });

  final XiaozhiOtaSession Function()? createSession;
  final String initialEndpoint;

  @override
  State<XiaozhiOtaScreen> createState() => _XiaozhiOtaScreenState();
}

class _XiaozhiOtaScreenState extends State<XiaozhiOtaScreen> {
  late final _endpoint = TextEditingController(text: widget.initialEndpoint);
  XiaozhiOtaSession? _attempt;
  String? _code;
  String? _error;
  bool _saving = false;
  bool _saved = false;

  bool _active(XiaozhiOtaSession session) =>
      mounted && identical(_attempt, session);

  Future<void> _start() async {
    if (_attempt != null || _saved) return;
    FocusScope.of(context).unfocus();
    final session = widget.createSession?.call() ?? XiaozhiOtaSession();
    setState(() {
      _attempt = session;
      _code = null;
      _error = null;
    });
    final profiles = context.read<ConfigProvider>();
    try {
      final endpoint = XiaozhiOtaSession.parseEndpoint(_endpoint.text);
      await profiles.initialized;
      if (!_active(session)) return;
      if (profiles.loadFailed) {
        throw const XiaozhiOtaException(
          'Không thể mở kho hồ sơ an toàn. Chưa gửi yêu cầu OTA.',
        );
      }
      final identity = await XiaozhiOtaIdentity.load();
      if (!_active(session)) return;
      final result = await session.enroll(
        endpoint,
        identity,
        onCode: (code) {
          if (_active(session)) setState(() => _code = code);
        },
      );
      if (!_active(session)) return;
      setState(() {
        _code = null;
        _saving = true;
      });
      await profiles.saveXiaozhiEnrollment(result);
      if (!_active(session)) return;
      setState(() => _saved = true);
    } on XiaozhiOtaException catch (error) {
      if (_active(session)) setState(() => _error = error.message);
    } catch (_) {
      if (_active(session)) {
        setState(
          () => _error = 'Không thể hoàn tất OTA hoặc lưu hồ sơ an toàn.',
        );
      }
    } finally {
      session.cancel();
      if (_active(session)) {
        setState(() {
          _attempt = null;
          _saving = false;
          _code = null;
        });
      }
    }
  }

  void _cancel() {
    if (_saving) return;
    _attempt?.cancel();
    setState(() {
      _attempt = null;
      _code = null;
      _error = 'Đã dừng chờ. Thử lại sẽ dùng cùng định danh thiết bị.';
    });
  }

  @override
  void dispose() {
    _attempt?.cancel();
    _endpoint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Kích hoạt Xiaozhi qua OTA')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'RobotAI tạo mã thiết bị riêng cho bản cài này. Bạn tự nhập mã '
              'trên trang quản trị; ứng dụng không đăng nhập thay bạn.',
            ),
            const SizedBox(height: 18),
            TextField(
              key: const Key('ota-endpoint'),
              controller: _endpoint,
              enabled: _attempt == null && !_saved,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'Địa chỉ OTA (HTTPS)',
              ),
            ),
            const SizedBox(height: 16),
            if (_code case final code?)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Mã kích hoạt'),
                      SelectableText(
                        code,
                        key: const Key('ota-activation-code'),
                        style: Theme.of(context).textTheme.headlineLarge,
                      ),
                      const Text(
                        'Xiaozhi → Thêm thiết bị → nhập mã. '
                        'Giữ trang này để RobotAI tự kiểm tra sau khi bạn nhập.',
                      ),
                    ],
                  ),
                ),
              ),
            if (_attempt != null) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 10),
              Text(
                _saving
                    ? 'Đang lưu hồ sơ an toàn…'
                    : _code == null
                    ? 'Đang kiểm tra máy chủ OTA…'
                    : 'Đang chờ bạn kích hoạt (tối đa 10 phút)…',
              ),
              if (!_saving)
                TextButton(onPressed: _cancel, child: const Text('Dừng chờ')),
            ],
            if (_error case final error?) ...[
              const SizedBox(height: 12),
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (_saved) ...[
              const Text(
                'Đã lưu hồ sơ Xiaozhi. Chọn hồ sơ vừa thêm trên màn hình '
                'tạo trò chuyện, rồi gửi thử một tin nhắn.',
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Xong'),
              ),
            ] else if (_attempt == null)
              FilledButton(
                key: const Key('ota-enroll'),
                onPressed: _start,
                child: Text(_error == null ? 'Bắt đầu kích hoạt' : 'Thử lại'),
              ),
          ],
        ),
      ),
    );
  }
}
