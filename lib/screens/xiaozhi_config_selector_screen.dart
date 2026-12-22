import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/screens/chat_screen.dart';
import 'package:ai_assistant/screens/settings_screen.dart';
import 'package:ai_assistant/screens/xiaozhi_ota_screen.dart';
import '../widgets/signal_message_route.dart';

class XiaozhiConfigSelectorScreen extends StatefulWidget {
  const XiaozhiConfigSelectorScreen({super.key, this.voiceHomeEntry = false});

  final bool voiceHomeEntry;

  @override
  State<XiaozhiConfigSelectorScreen> createState() =>
      _XiaozhiConfigSelectorScreenState();
}

class _XiaozhiConfigSelectorScreenState
    extends State<XiaozhiConfigSelectorScreen> {
  bool _creating = false;

  @override
  Widget build(BuildContext context) {
    final profiles = context.watch<ConfigProvider>();
    final configs = profiles.xiaozhiConfigs;

    return Scaffold(
      appBar: AppBar(title: const Text('Chọn hồ sơ Xiaozhi')),
      body:
          !profiles.isLoaded
              ? const Center(child: CircularProgressIndicator())
              : profiles.loadFailed
              ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Không mở được kho hồ sơ an toàn. Mở khóa thiết bị rồi thử lại.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
              : configs.isEmpty
              ? _buildSetup(context)
              : ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: configs.length,
                itemBuilder: (context, index) {
                  final config = configs[index];
                  return Card(
                    key: ValueKey('xiaozhi-profile-${config.id}'),
                    margin: const EdgeInsets.only(bottom: 12),
                    child: ListTile(
                      leading: const Icon(Icons.mic_none),
                      title: Text(config.name),
                      subtitle: Text(
                        config.otaEndpoint != null
                            ? 'Đã kích hoạt qua OTA'
                            : 'WebSocket thủ công',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap:
                          _creating ? null : () => _createConversation(config),
                    ),
                  );
                },
              ),
    );
  }

  Widget _buildSetup(BuildContext context) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text(
        'Chưa có hồ sơ Xiaozhi',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 8),
      const Text(
        'Kích hoạt qua OTA để kết nối Xiaozhi. Nếu đã có địa chỉ '
        'WebSocket, bạn có thể thêm hồ sơ thủ công trong Cài đặt.',
      ),
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed:
            () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const XiaozhiOtaScreen()),
            ),
        icon: const Icon(Icons.link),
        label: const Text('Kích hoạt qua OTA'),
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        onPressed:
            () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => const SettingsScreen(openXiaozhi: true),
              ),
            ),
        child: const Text('Cài đặt WebSocket thủ công'),
      ),
    ],
  );

  Future<void> _createConversation(XiaozhiConfig config) async {
    if (_creating) return;
    final profiles = context.read<ConfigProvider>();
    if (!profiles.xiaozhiConfigs.any((profile) => profile.id == config.id)) {
      return;
    }
    setState(() => _creating = true);
    try {
      final conversation = await context
          .read<ConversationProvider>()
          .createConversation(
            title: 'Trò chuyện với ${config.name}',
            type: ConversationType.xiaozhi,
            configId: config.id,
          );
      if (!mounted) return;
      Navigator.of(context).pushReplacement<void, void>(
        MaterialPageRoute<void>(
          builder:
              (_) => SignalMessageRoute.wrap(
                widget.voiceHomeEntry,
                ChatScreen(
                  conversation: conversation,
                  voiceHomeEntry: widget.voiceHomeEntry,
                ),
              ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _creating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không thể tạo cuộc trò chuyện.')),
      );
    }
  }
}
