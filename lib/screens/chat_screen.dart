import 'xiaozhi_config_selector_screen.dart';
import 'archived_conversation_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:math' as math;
import 'dart:math';
import 'package:provider/provider.dart';
import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/services/xiaozhi_ota_service.dart';
import 'package:ai_assistant/widgets/message_bubble.dart';
import 'package:ai_assistant/screens/voice_call_screen.dart';
import 'dart:async';

/// Enforce the active/archived boundary for every chat entry point.
class ChatScreen extends StatelessWidget {
  const ChatScreen({
    super.key,
    required this.conversation,
    this.xiaozhiServiceFactory,
  });

  final Conversation conversation;
  final XiaozhiService Function(XiaozhiConfig)? xiaozhiServiceFactory;

  @override
  Widget build(BuildContext context) {
    if (conversation.isArchived) {
      return ArchivedConversationScreen(conversation: conversation);
    }
    return _ActiveChatScreen(
      conversation: conversation,
      xiaozhiServiceFactory: xiaozhiServiceFactory,
    );
  }
}

class _ActiveChatScreen extends StatefulWidget {
  const _ActiveChatScreen({
    required this.conversation,
    this.xiaozhiServiceFactory,
  });

  final Conversation conversation;
  final XiaozhiService Function(XiaozhiConfig)? xiaozhiServiceFactory;

  @override
  State<_ActiveChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<_ActiveChatScreen>
    with WidgetsBindingObserver {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _isLoading = false;
  XiaozhiService? _xiaozhiService; // 保持XiaozhiService实例
  ConfigProvider? _profiles;
  Future<void> _profileWork = Future.value();
  String? _profileError;
  bool _isForeground = true;

  // 语音输入相关
  bool _isVoiceInputMode = false;
  bool _isRecording = false;
  bool _holdActive = false;
  int _holdId = 0;
  Future<void>? _recordingStart;
  bool _isCancelling = false;
  double _startDragY = 0.0;
  final double _cancelThreshold = 50.0; // 上滑超过这个距离认为是取消
  Timer? _waveAnimationTimer;
  final List<double> _waveHeights = List.filled(20, 0.0);
  double _minWaveHeight = 5.0;
  double _maxWaveHeight = 30.0;
  final Random _random = Random();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // 设置状态栏为透明并使图标为黑色
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.dark,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
    );

    // 在帧绘制后再次设置系统UI样式，避免被覆盖
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.dark,
          systemNavigationBarDividerColor: Colors.transparent,
        ),
      );

      Provider.of<ConversationProvider>(
        context,
        listen: false,
      ).markConversationAsRead(widget.conversation.id);

      _profiles = context.read<ConfigProvider>();
      _profiles!.addListener(_onProfilesChanged);
      setState(() => _isVoiceInputMode = true);
      _onProfilesChanged();
    });
  }

  static const _missingProfile =
      'Hồ sơ kết nối không còn khả dụng. Hãy chọn lại hoặc tạo hội thoại mới.';

  void _onProfilesChanged() {
    if (!mounted) return;
    final current = _xiaozhiService;
    final latest =
        _profiles?.xiaozhiConfigs
            .where((p) => p.id == widget.conversation.configId)
            .firstOrNull;
    if (current != null &&
        (latest == null ||
            latest.websocketUrl != current.websocketUrl ||
            latest.macAddress != current.macAddress ||
            latest.token != current.token)) {
      current.removeListener(_handleXiaozhiMessage);
      _xiaozhiService = null;
      _profileWork = Future.wait([
        _profileWork,
        current.dispose(),
      ]).then<void>((_) {}).catchError((Object _) {});
    }
    _profileWork = _profileWork
        .then((_) async {
          if (mounted && _isForeground) await _initXiaozhiService();
        })
        .catchError((Object _) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isForeground = false;
      _holdActive = false;
      _holdId++;
      final service = _xiaozhiService;
      if (service != null)
        unawaited(service.disconnect().catchError((Object _) {}));
      if (mounted && _isRecording) setState(() => _isRecording = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _profiles?.removeListener(_onProfilesChanged);
    _textController.dispose();
    _scrollController.dispose();
    _waveAnimationTimer?.cancel();
    final service = _xiaozhiService;
    _xiaozhiService = null;
    if (service != null) unawaited(service.dispose().catchError((Object _) {}));
    super.dispose();
  }

  Future<void> _initXiaozhiService() async {
    final configProvider = _profiles ?? context.read<ConfigProvider>();
    await configProvider.initialized;
    if (!mounted || !_isForeground) return;
    final config =
        configProvider.xiaozhiConfigs
            .where((p) => p.id == widget.conversation.configId)
            .firstOrNull;
    final current = _xiaozhiService;
    if (config == null ||
        current?.websocketUrl != config.websocketUrl ||
        current?.macAddress != config.macAddress ||
        current?.clientId != config.clientId ||
        current?.token != config.token) {
      _xiaozhiService = null;
      if (current != null) await current.dispose();
    }
    if (!mounted || !_isForeground) return;
    if (config == null) {
      setState(() => _profileError = _missingProfile);
      throw StateError(_missingProfile);
    }
    final latest =
        configProvider.xiaozhiConfigs
            .where((p) => p.id == widget.conversation.configId)
            .firstOrNull;
    if (!identical(latest, config)) return;
    if (config.otaEndpoint case final ota?) {
      try {
        if (config.clientId == null || config.clientId!.isEmpty) {
          throw const XiaozhiOtaException(
            'Hồ sơ OTA thiếu định danh thiết bị.',
          );
        }
        XiaozhiOtaSession.trustedWebsocket(
          XiaozhiOtaSession.parseEndpoint(ota),
          config.websocketUrl,
          config.token,
        );
      } on XiaozhiOtaException catch (error) {
        setState(() => _profileError = error.message);
        rethrow;
      }
    }
    final service =
        _xiaozhiService ??=
            (widget.xiaozhiServiceFactory?.call(config) ??
                  XiaozhiService(
                    websocketUrl: config.websocketUrl,
                    macAddress: config.macAddress,
                    clientId: config.clientId,
                    token: config.token,
                  ))
              ..addListener(_handleXiaozhiMessage);
    setState(() => _profileError = null);
    await service.connect();
  }

  Future<XiaozhiService> _readyXiaozhi() async {
    await _profileWork;
    if (!mounted || !_isForeground)
      throw StateError('Hội thoại không hoạt động.');
    await _initXiaozhiService();
    final service = _xiaozhiService;
    if (!mounted || service == null || !service.isConnected) {
      throw StateError('Chưa kết nối được với Xiaozhi.');
    }
    return service;
  }

  // 处理小智消息
  void _handleXiaozhiMessage(XiaozhiServiceEvent event) {
    if (!mounted) return;

    final conversationProvider = Provider.of<ConversationProvider>(
      context,
      listen: false,
    );

    if (event.type == XiaozhiServiceEventType.textMessage) {
      // 直接使用文本内容
      String content = event.data as String;

      // 忽略空消息
      if (content.isNotEmpty) {
        conversationProvider.addMessage(
          conversationId: widget.conversation.id,
          role: MessageRole.assistant,
          content: content,
        );
      }
    } else if (event.type == XiaozhiServiceEventType.userMessage) {
      // 处理用户的语音识别文本
      String content = event.data as String;

      // 只有在语音输入模式下才添加用户消息
      if (content.isNotEmpty && _isVoiceInputMode) {
        // 语音消息可能有延迟，使用Future.microtask确保UI已更新
        Future.microtask(() {
          conversationProvider.addMessage(
            conversationId: widget.conversation.id,
            role: MessageRole.user,
            content: content,
          );
        });
      }
    } else if (event.type == XiaozhiServiceEventType.connected) {
      setState(() => _profileError = null);
    } else if (event.type == XiaozhiServiceEventType.disconnected) {
      setState(() => _isRecording = false);
    } else if (event.type == XiaozhiServiceEventType.error) {
      setState(() => _profileError = event.data?.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    // 确保状态栏设置正确
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.dark,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
    );

    final profiles = context.watch<ConfigProvider>();
    final id = widget.conversation.configId;
    final available =
        profiles.isLoaded &&
        !profiles.loadFailed &&
        profiles.xiaozhiConfigs.any((profile) => profile.id == id);

    final textScaler = MediaQuery.textScalerOf(context);
    // The title and badge each occupy one line; retain the system text size.
    final titleHeight =
        (textScaler.scale(18) + textScaler.scale(12)) * 1.3 + 12;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 1,
        toolbarHeight: math.max(70.0, titleHeight),
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
        ),
        actions: [
          if (available)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: SizedBox.square(
                dimension: 48,
                child: IconButton(
                  tooltip: 'Gọi thoại Xiaozhi',
                  icon: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.phone,
                      color: Colors.black,
                      size: 16,
                    ),
                  ),
                  onPressed:
                      _isLoading || _isRecording ? null : _navigateToVoiceCall,
                ),
              ),
            ),
        ],
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black, size: 26),
          onPressed: () {
            unawaited(_xiaozhiService?.stopPlayback());
            Navigator.of(context).pop();
          },
        ),
        title: Row(
          children: [
            Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.grey.withOpacity(0.3),
                    blurRadius: 8,
                    spreadRadius: 0,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: CircleAvatar(
                radius: 20,
                backgroundColor: Colors.grey.shade700,
                child: const Icon(Icons.mic, color: Colors.white, size: 22),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildToolbarLabel(
                widget.conversation.title,
                'Giọng nói',
                Colors.grey,
                Colors.grey.shade200,
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          _buildXiaozhiInfo(),
          Expanded(child: _buildMessageList()),
          if (available)
            _buildInputArea()
          else if (profiles.isLoaded)
            MaterialBanner(
              content: const Text(_missingProfile),
              actions: [
                TextButton(
                  onPressed:
                      () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const XiaozhiConfigSelectorScreen(),
                        ),
                      ),
                  child: const Text('Tạo trò chuyện Xiaozhi'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildToolbarLabel(
    String title,
    String kind,
    Color kindColor,
    Color badgeColor, {
    List<BoxShadow>? badgeShadows,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          semanticsLabel: title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: badgeColor,
            borderRadius: BorderRadius.circular(10),
            boxShadow: badgeShadows,
          ),
          child: Text(
            kind,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: kindColor, fontSize: 12),
          ),
        ),
      ],
    );
  }

  Widget _buildXiaozhiInfo() {
    final configProvider = Provider.of<ConfigProvider>(context);
    final xiaozhiConfig = configProvider.xiaozhiConfigs.firstWhere(
      (config) => config.id == widget.conversation.configId,
      orElse:
          () => XiaozhiConfig(
            id: '',
            name: 'Dịch vụ không xác định',
            websocketUrl: '',
            macAddress: '',
            token: '',
          ),
    );

    final bool isConnected = _xiaozhiService?.isConnected ?? false;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 6,
            spreadRadius: 0,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isConnected ? Colors.green : Colors.red,
                  boxShadow: [
                    BoxShadow(
                      color: (isConnected ? Colors.green : Colors.red)
                          .withOpacity(0.4),
                      blurRadius: 4,
                      spreadRadius: 1,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  isConnected
                      ? 'Đã kết nối'
                      : (_profileError == null
                          ? 'Chưa kết nối'
                          : 'Lỗi kết nối'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: isConnected ? Colors.green : Colors.red,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          Text(
            _profileError ?? xiaozhiConfig.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.black54, fontSize: 12),
          ),
          if (xiaozhiConfig.macAddress.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade200),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.04),
                    blurRadius: 3,
                    spreadRadius: 0,
                    offset: const Offset(0, 1),
                  ),
                  BoxShadow(
                    color: Colors.white.withOpacity(0.9),
                    blurRadius: 3,
                    spreadRadius: 0,
                    offset: const Offset(0, -1),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.devices, size: 12, color: Colors.grey.shade500),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      xiaozhiConfig.macAddress,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.grey.shade700,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMessageList() {
    return Consumer<ConversationProvider>(
      builder: (context, provider, child) {
        final messages = provider.getMessages(widget.conversation.id);

        if (messages.isEmpty) {
          return Center(
            child: Text(
              'Bắt đầu trò chuyện mới',
              style: TextStyle(color: Colors.grey.shade400, fontSize: 16),
            ),
          );
        }

        return ListView.builder(
          controller: _scrollController,
          padding: const EdgeInsets.all(16),
          reverse: true,
          itemCount: messages.length + (_isLoading ? 1 : 0),
          cacheExtent: 1000.0,
          addRepaintBoundaries: true,
          addAutomaticKeepAlives: true,
          physics: const ClampingScrollPhysics(),
          itemBuilder: (context, index) {
            if (_isLoading && index == 0) {
              return MessageBubble(
                message: Message(
                  id: 'loading',
                  conversationId: '',
                  role: MessageRole.assistant,
                  content: 'Đang suy nghĩ...',
                  timestamp: DateTime.now(),
                ),
                isThinking: true,
                conversationType: widget.conversation.type,
              );
            }

            final adjustedIndex = _isLoading ? index - 1 : index;
            final message = messages[messages.length - 1 - adjustedIndex];

            return RepaintBoundary(
              child: MessageBubble(
                key: ValueKey(message.id),
                message: message,
                conversationType: widget.conversation.type,
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildInputArea() {
    final bool hasText = _textController.text.trim().isNotEmpty;

    // 根据状态决定显示文本输入还是语音输入
    if (_isVoiceInputMode) {
      return _buildVoiceInputArea();
    } else {
      return _buildTextInputArea(hasText);
    }
  }

  // 文本输入区域
  Widget _buildTextInputArea(bool hasText) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 10,
            spreadRadius: 0,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      padding: EdgeInsets.only(
        left: 16,
        top: 16,
        right: 16,
        bottom: 16 + MediaQuery.of(context).padding.bottom,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.85,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFFF5F7F9),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.07),
                  blurRadius: 8,
                  spreadRadius: 0,
                  offset: const Offset(0, 3),
                ),
                BoxShadow(
                  color: Colors.white.withOpacity(0.8),
                  blurRadius: 5,
                  spreadRadius: 0,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _textController,
                    decoration: const InputDecoration(
                      hintText: 'Nhập tin nhắn...',
                      hintStyle: TextStyle(
                        color: Color(0xFF9CA3AF),
                        fontSize: 16,
                      ),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 14,
                      ),
                    ),
                    style: const TextStyle(
                      color: Color(0xFF1F2937),
                      fontSize: 16,
                    ),
                    maxLines: 1,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendMessage(),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                _buildSendButton(hasText),
                if (!hasText)
                  IconButton(
                    icon: const Icon(
                      Icons.mic,
                      color: Color.fromARGB(255, 108, 108, 112),
                      size: 24,
                    ),
                    onPressed: () {
                      setState(() {
                        _isVoiceInputMode = true;
                      });
                    },
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    constraints: const BoxConstraints(),
                    splashRadius: 22,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 语音输入区域
  Widget _buildVoiceInputArea() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 10,
            spreadRadius: 0,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      padding: EdgeInsets.only(
        left: 16,
        top: 16,
        right: 16,
        bottom: 16 + MediaQuery.of(context).padding.bottom,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Expanded(
            child: GestureDetector(
              onLongPressStart: (details) {
                if (_isLoading) return;
                _holdActive = true;
                final hold = ++_holdId;
                _isCancelling = false;
                _startDragY = details.globalPosition.dy;
                _recordingStart = _startRecording(hold);
              },
              onLongPressCancel: () {
                if (!_holdActive) return;
                _holdActive = false;
                _cancelRecording();
              },
              onLongPressMoveUpdate: (details) {
                // 计算垂直移动距离
                final double dragDistance =
                    _startDragY - details.globalPosition.dy;

                // 如果上滑超过阈值，标记为取消状态
                if (dragDistance > _cancelThreshold && !_isCancelling) {
                  setState(() {
                    _isCancelling = true;
                  });
                  // 震动反馈
                  HapticFeedback.mediumImpact();
                } else if (dragDistance <= _cancelThreshold && _isCancelling) {
                  setState(() {
                    _isCancelling = false;
                  });
                  // 震动反馈
                  HapticFeedback.lightImpact();
                }
              },
              onLongPressEnd: (details) {
                final wasRecording = _holdActive;
                _holdActive = false;
                final wasCancelling = _isCancelling;

                setState(() {
                  _isRecording = false;
                });

                _stopWaveAnimation();

                if (wasRecording) {
                  if (wasCancelling) {
                    _cancelRecording();
                  } else {
                    _stopRecording();
                  }
                }
              },
              child: Container(
                height: 54,
                decoration: BoxDecoration(
                  color:
                      _isRecording
                          ? _isCancelling
                              ? Colors.red.shade50
                              : Colors.blue.shade50
                          : const Color(0xFFF5F7F9),
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.07),
                      blurRadius: 8,
                      spreadRadius: 0,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // 波纹动画效果
                    if (_isRecording && !_isCancelling)
                      _buildWaveAnimationIndicator(),

                    // 文字提示
                    Center(
                      child: Text(
                        _isRecording
                            ? _isCancelling
                                ? "Thả tay để hủy gửi"
                                : "Thả để gửi, vuốt lên để hủy"
                            : "Giữ để nói",
                        style: TextStyle(
                          color:
                              _isRecording
                                  ? _isCancelling
                                      ? Colors.red
                                      : Colors.blue.shade700
                                  : const Color.fromARGB(255, 9, 9, 9),
                          fontSize: 16,
                          fontWeight:
                              _isRecording
                                  ? FontWeight.w500
                                  : FontWeight.normal,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          // 键盘按钮 (切换回文本模式)
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 8,
                  spreadRadius: 0,
                  offset: const Offset(0, 2),
                ),
                BoxShadow(
                  color: Colors.white.withOpacity(0.8),
                  blurRadius: 4,
                  spreadRadius: 0,
                  offset: const Offset(0, -1),
                ),
              ],
            ),
            child: Material(
              color: Colors.transparent,
              shape: CircleBorder(),
              child: InkWell(
                borderRadius: BorderRadius.circular(25),
                onTap: () {
                  // 如果正在录音，先取消录音
                  if (_isRecording) {
                    _cancelRecording();
                    _stopWaveAnimation();
                  }
                  // 切换回文本输入模式
                  setState(() {
                    _isVoiceInputMode = false;
                    _isRecording = false;
                    _isCancelling = false;
                  });
                },
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Icon(
                    Icons.keyboard,
                    color: Colors.grey.shade700,
                    size: 22,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSendButton(bool hasText) {
    return IconButton(
      key: const ValueKey('send_button'),
      icon: Icon(
        Icons.send_rounded,
        color: hasText ? Colors.black : const Color(0xFFC4C9D2),
        size: 24,
      ),
      onPressed: hasText ? _sendMessage : null,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      constraints: const BoxConstraints(),
      splashRadius: 22,
    );
  }

  // 开始录音
  Future<void> _startRecording(int hold) async {
    if (widget.conversation.type != ConversationType.xiaozhi) {
      _showCustomSnackbar(
        'Tính năng giọng nói chỉ dùng cho cuộc trò chuyện Xiaozhi',
      );
      setState(() {
        _isVoiceInputMode = false;
      });
      return;
    }

    try {
      // 震动反馈
      HapticFeedback.mediumImpact();

      // 开始录音
      final service = await _readyXiaozhi();
      if (!mounted || !_holdActive || hold != _holdId) return;
      await service.startListening();
      if (!mounted || hold != _holdId) {
        await service.abortListening();
        return;
      }
      if (_holdActive) {
        setState(() => _isRecording = true);
        _startWaveAnimation();
      }
    } catch (e) {
      if (!mounted) return;
      _showCustomSnackbar('Không thể bắt đầu ghi âm: ${e.toString()}');
      setState(() {
        _isRecording = false;
        _isVoiceInputMode = false;
      });
    }
  }

  // 停止录音并发送
  void _stopRecording() async {
    try {
      setState(() {
        _isLoading = true;
        _isRecording = false;
        // 不要立即关闭语音输入模式，让用户可以看到识别结果
        // _isVoiceInputMode = false;
      });

      // 震动反馈
      HapticFeedback.mediumImpact();

      // 停止录音
      await _recordingStart;
      await _xiaozhiService?.stopListening();

      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      _showCustomSnackbar('Không thể gửi giọng nói: ${e.toString()}');

      // 出错时关闭语音输入模式
      setState(() {
        _isVoiceInputMode = false;
      });
    } finally {
      if (mounted)
        setState(() {
          _isLoading = false;
        });
    }
  }

  // 取消录音
  void _cancelRecording() async {
    try {
      setState(() {
        _isRecording = false;
      });

      // 震动反馈
      HapticFeedback.heavyImpact();

      // 取消录音
      await _recordingStart;
      await _xiaozhiService?.abortListening();

      // 使用自定义的拟物化提示，显示在顶部且带有圆角
      _showCustomSnackbar('Đã hủy gửi');
    } catch (e) {
      if (mounted) _showCustomSnackbar('Không thể dừng ghi âm.');
    }
  }

  // 显示自定义Snackbar
  void _showCustomSnackbar(String message) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();

    final snackBar = SnackBar(
      content: Text(
        message,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w500,
        ),
      ),
      behavior: SnackBarBehavior.floating,
      backgroundColor: Colors.black.withOpacity(0.7),
      duration: const Duration(seconds: 2),
      margin: EdgeInsets.only(
        bottom: MediaQuery.of(context).size.height - 120,
        left: 16,
        right: 16,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 8,
    );

    ScaffoldMessenger.of(context).showSnackBar(snackBar);
  }

  Future<void> _sendMessage() async {
    final message = _textController.text.trim();
    if (message.isEmpty || _isLoading) return;
    setState(() => _isLoading = true);
    _textController.clear();

    final conversations = context.read<ConversationProvider>();
    var saved = false;
    try {
      final service = await _readyXiaozhi();
      if (!mounted) return;
      await conversations.addMessage(
        conversationId: widget.conversation.id,
        role: MessageRole.user,
        content: message,
      );
      saved = true;
      if (!mounted) return;
      _scrollToBottom();
      if (!identical(service, _xiaozhiService)) {
        throw StateError(_missingProfile);
      }
      await service.sendTextMessage(message);
    } catch (error) {
      if (!mounted) return;
      // An unsent draft remains available; never persist a remote error body.
      if (!saved && _textController.text.isEmpty) {
        _textController.text = message;
      }
      _showCustomSnackbar(error.toString());
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
        _scrollToBottom();
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _navigateToVoiceCall() async {
    if (_isLoading || _isRecording) return;
    try {
      final service = await _readyXiaozhi();
      await service.stopPlayback();
      if (!mounted ||
          _isLoading ||
          _isRecording ||
          !identical(service, _xiaozhiService))
        return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder:
              (_) => VoiceCallScreen(
                conversation: widget.conversation,
                service: service,
              ),
        ),
      );
    } catch (_) {
      if (mounted)
        _showCustomSnackbar('Chưa thể gọi Xiaozhi. Kiểm tra kết nối và hồ sơ.');
    }
  }

  // 启动波形动画
  void _startWaveAnimation() {
    _waveAnimationTimer?.cancel();
    _waveAnimationTimer = Timer.periodic(const Duration(milliseconds: 100), (
      timer,
    ) {
      if (_isRecording && !_isCancelling) {
        setState(() {
          for (int i = 0; i < _waveHeights.length; i++) {
            _waveHeights[i] = 0.5 + _random.nextDouble() * 0.5;
          }
        });
      }
    });
  }

  // 停止波形动画
  void _stopWaveAnimation() {
    _waveAnimationTimer?.cancel();
    _waveAnimationTimer = null;
  }

  // 构建波形动画指示器
  Widget _buildWaveAnimationIndicator() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: List.generate(
          16,
          (index) => AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: 3,
            height: 20 * _waveHeights[index],
            decoration: BoxDecoration(
              color: Colors.blue.withOpacity(0.6),
              borderRadius: BorderRadius.circular(1.5),
            ),
            curve: Curves.easeInOut,
          ),
        ),
      ),
    );
  }
}
