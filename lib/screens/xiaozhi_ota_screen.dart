import '../models/xiaozhi_config.dart';
import '../design/robot_ui.dart';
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
  XiaozhiConfig? _savedProfile;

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
      setState(() {
        _saved = true;
        _savedProfile =
            profiles.xiaozhiConfigs
                .where((p) => p.otaEndpoint == result.otaEndpoint.toString())
                .firstOrNull;
      });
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

  Future<void> _useOnHome() async {
    final profile = _savedProfile;
    if (profile == null || _saving) return;
    setState(() => _saving = true);
    try {
      await context.read<ConfigProvider>().selectVoiceHomeProfile(profile);
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (_) {
      if (mounted)
        setState(
          () =>
              _error =
                  'Không chọn được hồ sơ. Hãy mở danh sách hồ sơ và thử lại.',
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: RobotPage(
      title: 'Kích hoạt qua OTA',
      children: [
        if (_saved) ...[
          const RobotEmpty(
            title: 'Đã thêm trợ lý',
            message: 'Hồ sơ đã được lưu an toàn.',
            icon: Icons.check_circle_outline,
          ),
          if (_savedProfile != null)
            RobotNotice(
              _savedProfile!.name,
              'Chọn cho màn robot. Thao tác này không tự bật mic.',
            ),
          if (_error != null)
            RobotNotice('Chưa thể tiếp tục', _error!, error: true),
        ] else ...[
          const RobotNotice(
            'Kết nối trợ lý của bạn',
            'Ứng dụng tạo định danh riêng. Bạn tự nhập mã trên trang quản trị.',
          ),
          TextField(
            key: const Key('ota-endpoint'),
            controller: _endpoint,
            enabled: _attempt == null,
            autocorrect: false,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: 'Địa chỉ OTA (HTTPS)'),
          ),
          const SizedBox(height: 16),
          if (_code case final code?)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('MÃ KÍCH HOẠT'),
                    SelectableText(
                      code,
                      key: const Key('ota-activation-code'),
                      style: Theme.of(context).textTheme.headlineLarge,
                    ),
                    const Text(
                      'Xiaozhi → Thêm thiết bị → nhập mã. Giữ trang này để tự kiểm tra.',
                    ),
                  ],
                ),
              ),
            ),
          if (_attempt != null) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              _saving
                  ? 'Đang lưu hồ sơ an toàn…'
                  : _code == null
                  ? 'Đang kiểm tra máy chủ OTA…'
                  : 'Đang chờ bạn kích hoạt (tối đa 10 phút)…',
            ),
          ],
          if (_error != null)
            RobotNotice('Chưa hoàn tất', _error!, error: true),
        ],
      ],
      footer:
          _saved
              ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const Key('ota-use-home'),
                      onPressed:
                          _saving || _savedProfile == null ? null : _useOnHome,
                      child: Text(
                        _saving ? 'Đang chọn…' : 'Dùng trên màn robot',
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(),
                    child: const Text('Xong'),
                  ),
                ],
              )
              : _attempt == null
              ? FilledButton(
                key: const Key('ota-enroll'),
                onPressed: _start,
                child: Text(_error == null ? 'Bắt đầu kích hoạt' : 'Thử lại'),
              )
              : OutlinedButton(
                onPressed: _saving ? null : _cancel,
                child: const Text('Dừng chờ'),
              ),
    ),
  );
}
