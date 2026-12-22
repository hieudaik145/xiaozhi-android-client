import 'xiaozhi_config_selector_screen.dart';
import '../widgets/signal_message_route.dart';
import '../widgets/chat_push_to_talk.dart';
import 'archived_conversation_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:math' as math;
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';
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
    this.voiceHomeEntry = false,
  });

  final Conversation conversation;
  final XiaozhiService Function(XiaozhiConfig)? xiaozhiServiceFactory;
  final bool voiceHomeEntry;

  @override
  Widget build(BuildContext context) {
    if (conversation.isArchived) {
      return ArchivedConversationScreen(
        conversation: conversation,
        voiceHomeEntry: voiceHomeEntry,
      );
    }
    return _ActiveChatScreen(
      conversation: conversation,
      xiaozhiServiceFactory: xiaozhiServiceFactory,
      voiceHomeEntry: voiceHomeEntry,
    );
  }
}

class _ActiveChatScreen extends StatefulWidget {
  const _ActiveChatScreen({
    required this.conversation,
    this.xiaozhiServiceFactory,
    required this.voiceHomeEntry,
  });

  final Conversation conversation;
  final XiaozhiService Function(XiaozhiConfig)? xiaozhiServiceFactory;
  final bool voiceHomeEntry;

  @override
  State<_ActiveChatScreen> createState() => _ChatScreenState();
}

enum _SignalChatTone {
  canvas(Color(0xff0a0e1a)),
  surface(Color(0xff11182a)),
  control(Color(0xff182842)),
  line(Color(0xff3b4b67)),
  ink(Color(0xfff4f7ff)),
  secondary(Color(0xffaebedb)),
  muted(Color(0xff8395b7)),
  accent(Color(0xff90f6e7)),
  accentInk(Color(0xff102727)),
  error(Color(0xffffb0a1));

  const _SignalChatTone(this.color);
  final Color color;
}

class _ChatManualTurn {
  _ChatManualTurn(this.profile);
  final XiaozhiConfig profile;
  XiaozhiService? service;
  Future<void>? startup;
  String? transcript;
  bool submitted = false;
}

class _ChatScreenState extends State<_ActiveChatScreen>
    with WidgetsBindingObserver {
  Color _tone(_SignalChatTone tone, Color legacy) =>
      widget.voiceHomeEntry ? tone.color : legacy;

  SystemUiOverlayStyle get _bars => SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness:
        widget.voiceHomeEntry ? Brightness.light : Brightness.dark,
    statusBarBrightness:
        widget.voiceHomeEntry ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness:
        widget.voiceHomeEntry ? Brightness.light : Brightness.dark,
    systemNavigationBarDividerColor: Colors.transparent,
  );

  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _isLoading = false;
  XiaozhiService? _xiaozhiService; // 保持XiaozhiService实例
  ConfigProvider? _profiles;
  Future<void> _profileWork = Future.value();
  String? _profileError;
  bool _isForeground = true;
  PermissionStatus? _micPermission;
  bool _checkingMic = false;
  bool _openingMicSettings = false;
  int _micRevision = 0;
  int _foregroundRevision = 0;

  bool _isVoiceInputMode = false;
  bool _chatExiting = false;
  bool _openingCall = false;
  bool _disposed = false;
  bool _manualRestartBlocked = false;
  ModalRoute<dynamic>? _chatRoute;
  Animation<double>? _routeCover;
  ChatPushToTalkPhase _manualPhase = ChatPushToTalkPhase.idle;
  _ChatManualTurn? _manualActive;
  _ChatManualTurn? _manualSpeech;
  Future<void>? _manualCleanup;
  Timer? _manualSpeechExpiry;

  bool get _manualBusy => _manualActive != null || _manualCleanup != null;
  bool get _routeVisible =>
      mounted &&
      !_disposed &&
      !_chatExiting &&
      _isForeground &&
      (_chatRoute?.isCurrent ?? true);

  XiaozhiConfig? get _chatProfile =>
      _profiles?.xiaozhiConfigs
          .where((profile) => profile.id == widget.conversation.configId)
          .firstOrNull;

  bool _sameManualProfile(XiaozhiConfig expected, XiaozhiConfig? latest) =>
      latest != null &&
      latest.id == expected.id &&
      latest.websocketUrl == expected.websocketUrl &&
      latest.macAddress == expected.macAddress &&
      latest.clientId == expected.clientId &&
      latest.token == expected.token &&
      latest.otaEndpoint == expected.otaEndpoint;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // 设置状态栏为透明并使图标为黑色
    SystemChrome.setSystemUIOverlayStyle(_bars);

    // 在帧绘制后再次设置系统UI样式，避免被覆盖
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      SystemChrome.setSystemUIOverlayStyle(_bars);

      Provider.of<ConversationProvider>(
        context,
        listen: false,
      ).markConversationAsRead(widget.conversation.id);

      _profiles = context.read<ConfigProvider>();
      _profiles!.addListener(_onProfilesChanged);
      setState(() => _isVoiceInputMode = true);
      _onProfilesChanged();
      unawaited(_refreshMicPermission());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _chatRoute = ModalRoute.of(context);
    final next = _chatRoute?.secondaryAnimation;
    if (identical(_routeCover, next)) return;
    _routeCover?.removeStatusListener(_chatCovered);
    _routeCover = next;
    next?.addStatusListener(_chatCovered);
  }

  void _chatCovered(AnimationStatus status) {
    if (status == AnimationStatus.forward ||
        status == AnimationStatus.completed) {
      _invalidateManualTurn();
    }
  }

  static const _missingProfile =
      'Hồ sơ kết nối không còn khả dụng. Hãy chọn lại hoặc tạo hội thoại mới.';

  void _onProfilesChanged() {
    if (!mounted) return;
    final current = _xiaozhiService;
    final latest = _chatProfile;
    final turn = _manualActive ?? _manualSpeech;
    if (turn != null && !_sameManualProfile(turn.profile, latest)) {
      _invalidateManualTurn();
    }
    if (current != null &&
        (latest == null ||
            latest.websocketUrl != current.websocketUrl ||
            latest.macAddress != current.macAddress ||
            latest.clientId != current.clientId ||
            latest.token != current.token)) {
      _invalidateManualTurn();
      current.removeListener(_handleXiaozhiMessage);
      _xiaozhiService = null;
      _profileWork = Future.wait([
        _profileWork,
        if (_manualCleanup case final cleanup?) cleanup,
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
    if (_disposed || _chatExiting) return;
    if (state == AppLifecycleState.resumed) {
      if (!_isForeground) setState(() => _isForeground = true);
      unawaited(_refreshMicPermission());
      return;
    }
    if (_isForeground) {
      _foregroundRevision++;
      _micRevision++;
      setState(() => _isForeground = false);
      _invalidateManualTurn();
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      final service = _xiaozhiService;
      if (service != null) {
        unawaited(service.disconnect().catchError((Object _) {}));
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _routeCover?.removeStatusListener(_chatCovered);
    _invalidateManualTurn();
    WidgetsBinding.instance.removeObserver(this);
    _profiles?.removeListener(_onProfilesChanged);
    _textController.dispose();
    _scrollController.dispose();
    final service = _xiaozhiService;
    _xiaozhiService = null;
    if (service != null) {
      service.removeListener(_handleXiaozhiMessage);
      unawaited(service.dispose().catchError((Object _) {}));
    }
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
                    requestMicInAudio: false,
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
      final content = (event.data as String).trim();
      final turn = _manualSpeech;
      if (content.isNotEmpty &&
          turn != null &&
          turn.transcript == null &&
          identical(turn.service, _xiaozhiService) &&
          _routeVisible &&
          !_openingCall) {
        turn.transcript = content;
        if (turn.submitted) _saveManualSpeech(turn);
      }
    } else if (event.type == XiaozhiServiceEventType.connected) {
      setState(() => _profileError = null);
    } else if (event.type == XiaozhiServiceEventType.disconnected) {
      _invalidateManualTurn();
    } else if (event.type == XiaozhiServiceEventType.error) {
      if (_manualActive != null) _invalidateManualTurn();
      setState(() => _profileError = event.data?.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    // 确保状态栏设置正确
    SystemChrome.setSystemUIOverlayStyle(_bars);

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
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _chatExiting = true;
          _invalidateManualTurn();
        }
      },
      child: _buildChatScaffold(profiles, available, titleHeight),
    );
  }

  Widget _buildChatScaffold(
    ConfigProvider profiles,
    bool available,
    double titleHeight,
  ) {
    return Scaffold(
      backgroundColor: _tone(_SignalChatTone.canvas, Colors.white),
      appBar: AppBar(
        backgroundColor: _tone(_SignalChatTone.canvas, Colors.white),
        elevation: 1,
        toolbarHeight: math.max(70.0, titleHeight),
        systemOverlayStyle:
            widget.voiceHomeEntry
                ? _bars
                : const SystemUiOverlayStyle(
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
                      color: _tone(
                        _SignalChatTone.control,
                        Colors.grey.shade300,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.phone,
                      color: _tone(_SignalChatTone.accent, Colors.black),
                      size: 16,
                    ),
                  ),
                  onPressed:
                      _isLoading ||
                              _manualBusy ||
                              _openingCall ||
                              _manualRestartBlocked
                          ? null
                          : _navigateToVoiceCall,
                ),
              ),
            ),
        ],
        leading: IconButton(
          tooltip: 'Quay lại',
          icon: Icon(
            Icons.arrow_back,
            color: _tone(_SignalChatTone.ink, Colors.black),
            size: 26,
          ),
          onPressed: () {
            _chatExiting = true;
            _invalidateManualTurn();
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
                backgroundColor: _tone(
                  _SignalChatTone.accent,
                  Colors.grey.shade700,
                ),
                child: Icon(
                  Icons.mic,
                  color: _tone(_SignalChatTone.accentInk, Colors.white),
                  size: 22,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildToolbarLabel(
                widget.conversation.title,
                'Giọng nói',
                _tone(_SignalChatTone.secondary, Colors.grey),
                _tone(_SignalChatTone.control, Colors.grey.shade200),
              ),
            ),
          ],
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final mustChooseProfile = profiles.isLoaded && !available;
          return Column(
            children: [
              if (mustChooseProfile)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight / 3,
                  ),
                  child: SingleChildScrollView(child: _buildXiaozhiInfo()),
                )
              else
                _buildXiaozhiInfo(),
              Expanded(child: _buildMessageList()),
              if (available && _isVoiceInputMode)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * .60,
                  ),
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    child: _buildVoiceInputArea(),
                  ),
                )
              else if (available)
                _buildTextInputArea(_textController.text.trim().isNotEmpty)
              else if (mustChooseProfile)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight / 2,
                  ),
                  child: SingleChildScrollView(
                    child: SafeArea(
                      top: false,
                      child: _buildMissingProfileBanner(),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildMissingProfileBanner() {
    return MaterialBanner(
      // Keep the long Vietnamese recovery action below the message so both
      // can wrap at narrow widths instead of competing for a single row.
      forceActionsBelow: true,
      backgroundColor:
          widget.voiceHomeEntry ? _SignalChatTone.surface.color : null,
      content: Text(
        _missingProfile,
        style:
            widget.voiceHomeEntry
                ? TextStyle(color: _SignalChatTone.ink.color)
                : null,
      ),
      actions: [
        TextButton(
          onPressed:
              () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder:
                      (_) => SignalMessageRoute.wrap(
                        widget.voiceHomeEntry,
                        XiaozhiConfigSelectorScreen(
                          voiceHomeEntry: widget.voiceHomeEntry,
                        ),
                      ),
                ),
              ),
          style:
              widget.voiceHomeEntry
                  ? TextButton.styleFrom(
                    foregroundColor: _SignalChatTone.accent.color,
                  )
                  : null,
          child: const Text(
            'Tạo trò chuyện Xiaozhi',
            textAlign: TextAlign.center,
          ),
        ),
      ],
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
          style: TextStyle(
            color: _tone(_SignalChatTone.ink, Colors.black),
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
    final statusColor =
        isConnected
            ? _tone(_SignalChatTone.accent, Colors.green)
            : _tone(_SignalChatTone.error, Colors.red);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      decoration: BoxDecoration(
        color: _tone(_SignalChatTone.surface, Colors.white),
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
                  color: statusColor,
                  boxShadow: [
                    BoxShadow(
                      color: statusColor.withOpacity(0.4),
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
                    color: statusColor,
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
            style: TextStyle(
              color: _tone(_SignalChatTone.secondary, Colors.black54),
              fontSize: 12,
            ),
          ),
          if (xiaozhiConfig.macAddress.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: _tone(_SignalChatTone.control, Colors.white),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _tone(_SignalChatTone.line, Colors.grey.shade200),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.04),
                    blurRadius: 3,
                    spreadRadius: 0,
                    offset: const Offset(0, 1),
                  ),
                  BoxShadow(
                    color:
                        widget.voiceHomeEntry
                            ? Colors.transparent
                            : Colors.white.withOpacity(0.9),
                    blurRadius: 3,
                    spreadRadius: 0,
                    offset: const Offset(0, -1),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.devices,
                    size: 12,
                    color: _tone(
                      _SignalChatTone.secondary,
                      Colors.grey.shade500,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      xiaozhiConfig.macAddress,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _tone(
                          _SignalChatTone.secondary,
                          Colors.grey.shade700,
                        ),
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
              style: TextStyle(
                color: _tone(_SignalChatTone.secondary, Colors.grey.shade400),
                fontSize: 16,
              ),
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
                voiceHomeEntry: widget.voiceHomeEntry,
              );
            }

            final adjustedIndex = _isLoading ? index - 1 : index;
            final message = messages[messages.length - 1 - adjustedIndex];

            return RepaintBoundary(
              child: MessageBubble(
                key: ValueKey(message.id),
                message: message,
                conversationType: widget.conversation.type,
                voiceHomeEntry: widget.voiceHomeEntry,
              ),
            );
          },
        );
      },
    );
  }

  // 文本输入区域
  Widget _buildTextInputArea(bool hasText) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: _tone(_SignalChatTone.surface, Colors.white),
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
              color: _tone(_SignalChatTone.control, const Color(0xFFF5F7F9)),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.07),
                  blurRadius: 8,
                  spreadRadius: 0,
                  offset: const Offset(0, 3),
                ),
                BoxShadow(
                  color:
                      widget.voiceHomeEntry
                          ? Colors.transparent
                          : Colors.white.withOpacity(0.8),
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
                    cursorColor:
                        widget.voiceHomeEntry
                            ? _SignalChatTone.accent.color
                            : null,
                    decoration: InputDecoration(
                      hintText: 'Nhập tin nhắn...',
                      hintStyle: TextStyle(
                        color: _tone(
                          _SignalChatTone.secondary,
                          const Color(0xFF9CA3AF),
                        ),
                        fontSize: 16,
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 14,
                      ),
                    ),
                    style: TextStyle(
                      color: _tone(
                        _SignalChatTone.ink,
                        const Color(0xFF1F2937),
                      ),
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
                    tooltip: 'Chuyển sang giọng nói',
                    icon: Icon(
                      Icons.mic,
                      color: _tone(
                        _SignalChatTone.secondary,
                        const Color.fromARGB(255, 108, 108, 112),
                      ),
                      size: 24,
                    ),
                    onPressed: () {
                      setState(() {
                        _isVoiceInputMode = true;
                      });
                    },
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    splashRadius: 22,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  bool get _micBlocked =>
      _micPermission?.isPermanentlyDenied == true ||
      _micPermission?.isRestricted == true;

  void _showMicStatus(PermissionStatus status) {
    if (mounted && !_disposed && !_chatExiting && _micPermission != status) {
      setState(() => _micPermission = status);
    }
  }

  Future<void> _refreshMicPermission() async {
    if (!_routeVisible || _checkingMic) return;
    final revision = ++_micRevision;
    try {
      final status = await Permission.microphone.status;
      if (_routeVisible && revision == _micRevision) _showMicStatus(status);
    } catch (_) {
      // Requests below still fail closed if the plugin is unavailable.
    }
  }

  Future<bool> _ensureMicPermission(bool Function() stillWanted) async {
    if (_checkingMic || !stillWanted()) return false;
    _checkingMic = true;
    _micRevision++;
    try {
      var status = await Permission.microphone.status;
      if (!stillWanted()) return false;
      if (status.isDenied) status = await Permission.microphone.request();
      _showMicStatus(status);
      if (stillWanted() && status.isDenied) {
        _showCustomSnackbar('Chưa có quyền mic. Thử lại hoặc dùng bàn phím.');
      }
      return status.isGranted && stillWanted();
    } finally {
      _checkingMic = false;
    }
  }

  Future<void> _openMicSettings() async {
    if (!_routeVisible ||
        _openingMicSettings ||
        _micPermission?.isPermanentlyDenied != true)
      return;
    _openingMicSettings = true;
    var opened = false;
    try {
      opened = await openAppSettings();
    } catch (_) {
      // Use the same manual instructions when Android refuses the intent.
    } finally {
      _openingMicSettings = false;
    }
    if (_routeVisible && !opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Mở Cài đặt Android → Ứng dụng → RobotAI → Quyền.'),
        ),
      );
    }
  }

  Widget _buildVoiceInputArea() {
    if (_micBlocked) {
      final permanent = _micPermission == PermissionStatus.permanentlyDenied;
      return SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                permanent
                    ? 'Bật mic trong cài đặt ứng dụng hoặc dùng bàn phím.'
                    : 'Thiết bị giới hạn quyền mic. Bạn vẫn có thể dùng bàn phím.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _tone(
                    _SignalChatTone.secondary,
                    Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                if (permanent)
                  TextButton(
                    onPressed: _openMicSettings,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    child: const Text(
                      'Mở cài đặt ứng dụng',
                      textAlign: TextAlign.center,
                    ),
                  ),
                IconButton(
                  key: const Key('chat-ptt-keyboard'),
                  tooltip: 'Chuyển sang bàn phím',
                  onPressed: _switchToKeyboard,
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: const Icon(Icons.keyboard_alt_outlined),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return ChatPushToTalk(
      phase: _manualPhase,
      enabled:
          !_isLoading &&
          !_openingCall &&
          _isForeground &&
          !_manualRestartBlocked,
      signalPalette: widget.voiceHomeEntry,
      onHoldStart: _beginManualTurn,
      onHoldRelease: () => unawaited(_finishManualTurn(submit: true)),
      onAbort: () => unawaited(_finishManualTurn(submit: false)),
      onTapStart: _beginManualTurn,
      onSwitchKeyboard: _switchToKeyboard,
      onSwipeCancelChanged: (willCancel) {
        if (_manualActive == null) return;
        if (_manualPhase == ChatPushToTalkPhase.starting && willCancel) {
          unawaited(_finishManualTurn(submit: false));
        } else if (_manualPhase == ChatPushToTalkPhase.recording ||
            _manualPhase == ChatPushToTalkPhase.cancelling) {
          setState(() {
            _manualPhase =
                willCancel
                    ? ChatPushToTalkPhase.cancelling
                    : ChatPushToTalkPhase.recording;
          });
        }
      },
    );
  }

  Widget _buildSendButton(bool hasText) {
    return IconButton(
      key: const ValueKey('send_button'),
      icon: Icon(
        Icons.send_rounded,
        color:
            hasText
                ? _tone(_SignalChatTone.accent, Colors.black)
                : _tone(_SignalChatTone.muted, const Color(0xFFC4C9D2)),
        size: 24,
      ),
      onPressed: hasText && !_manualBusy && !_openingCall ? _sendMessage : null,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      constraints: const BoxConstraints(),
      splashRadius: 22,
    );
  }

  void _setManualPhase(ChatPushToTalkPhase phase) {
    if (_manualPhase == phase) return;
    if (mounted && !_disposed && !_chatExiting) {
      setState(() => _manualPhase = phase);
    } else {
      _manualPhase = phase;
    }
  }

  void _beginManualTurn() {
    final profile = _chatProfile;
    if (!_routeVisible ||
        !_isVoiceInputMode ||
        _manualBusy ||
        _openingCall ||
        _isLoading ||
        _manualRestartBlocked ||
        _checkingMic ||
        _micBlocked ||
        profile == null) {
      return;
    }
    _clearManualSpeech();
    final turn = _manualActive = _ChatManualTurn(profile);
    _setManualPhase(ChatPushToTalkPhase.starting);
    turn.startup = _startManualTurn(turn);
  }

  bool _canStartManual(_ChatManualTurn turn) =>
      identical(_manualActive, turn) &&
      _routeVisible &&
      _isVoiceInputMode &&
      _sameManualProfile(turn.profile, _chatProfile);

  Future<void> _startManualTurn(_ChatManualTurn turn) async {
    try {
      if (!await _ensureMicPermission(() => _canStartManual(turn))) {
        if (identical(_manualActive, turn)) {
          unawaited(_finishManualTurn(submit: false));
        }
        return;
      }
      final service = await _readyXiaozhi();
      if (!_canStartManual(turn) || !identical(service, _xiaozhiService)) {
        return;
      }
      turn.service = service;
      await service.startListening();
      if (!_canStartManual(turn) || !identical(service, _xiaozhiService)) {
        return;
      }
      if (!service.isRecording) throw StateError('Recorder not ready');
      _setManualPhase(ChatPushToTalkPhase.recording);
      unawaited(HapticFeedback.selectionClick());
    } catch (_) {
      if (!identical(_manualActive, turn) || !_routeVisible) return;
      // Do not await our own startup future when handling this failure.
      unawaited(_finishManualTurn(submit: false));
      _showCustomSnackbar(
        'Không mở được mic. Kiểm tra quyền mic hoặc kết nối.',
      );
    }
  }

  Future<void> _finishManualTurn({required bool submit}) {
    final turn = _manualActive;
    if (turn == null) return _manualCleanup ?? Future<void>.value();
    final canSubmit =
        submit &&
        _manualPhase == ChatPushToTalkPhase.recording &&
        _routeVisible &&
        turn.service != null;
    _manualActive = null;
    if (canSubmit) {
      _manualSpeech = turn;
    } else {
      turn.service?.cancelPendingManualStart();
    }
    _setManualPhase(ChatPushToTalkPhase.finishing);
    final cleanup = _settleManualTurn(turn, submit: canSubmit);
    _manualCleanup = cleanup;
    unawaited(
      cleanup.whenComplete(() {
        if (!identical(_manualCleanup, cleanup)) return;
        _manualCleanup = null;
        _setManualPhase(ChatPushToTalkPhase.idle);
      }),
    );
    return cleanup;
  }

  Future<void> _settleManualTurn(
    _ChatManualTurn turn, {
    required bool submit,
  }) async {
    final service = turn.service;
    // A still-pending dial cannot start mic after its interaction was revoked.
    if (service == null) return;
    try {
      await turn.startup;
      if (!submit || !identical(_manualSpeech, turn) || !_routeVisible) {
        await service.abortListening();
        return;
      }
      final sentAudio = await service.finishManualChatCapture();
      if (!identical(_manualSpeech, turn)) return;
      if (!sentAudio) {
        _clearManualSpeech();
        if (_routeVisible) _showCustomSnackbar('Chưa thu được âm thanh.');
        return;
      }
      turn.submitted = true;
      if (turn.transcript != null) {
        _saveManualSpeech(turn);
      } else {
        // No server turn IDs: allow one STT in a bounded window for this
        // manually submitted turn only. Clear it before another capture or
        // text send, or when the route, profile or connection changes.
        _manualSpeechExpiry = Timer(const Duration(seconds: 20), () {
          if (identical(_manualSpeech, turn)) _clearManualSpeech();
        });
      }
    } catch (_) {
      if (identical(_manualSpeech, turn)) _clearManualSpeech();
      // A failed native stop may leave capture uncertain, so close the service
      // before another interaction can start. Never print plugin credentials.
      try {
        await service.disconnect();
      } catch (_) {
        // Do not retry on a recorder that could not be confirmed closed.
      }
      _manualRestartBlocked = true;
      if (_routeVisible) {
        _showCustomSnackbar(
          'Chưa xác nhận mic đã dừng. Mở lại cuộc trò chuyện trước khi thử.',
        );
      }
    }
  }

  void _switchToKeyboard() {
    // Do not suppress STT from an already deliberately submitted manual turn.
    if (_manualActive != null) {
      _clearManualSpeech();
      unawaited(_finishManualTurn(submit: false));
    }
    if (mounted && !_disposed) setState(() => _isVoiceInputMode = false);
  }

  void _invalidateManualTurn() {
    _clearManualSpeech();
    unawaited(_finishManualTurn(submit: false));
  }

  void _clearManualSpeech() {
    _manualSpeechExpiry?.cancel();
    _manualSpeechExpiry = null;
    _manualSpeech = null;
  }

  void _saveManualSpeech(_ChatManualTurn turn) {
    final text = turn.transcript;
    if (!identical(_manualSpeech, turn) ||
        !turn.submitted ||
        !_routeVisible ||
        !identical(turn.service, _xiaozhiService) ||
        text == null) {
      return;
    }
    _clearManualSpeech();
    unawaited(
      context
          .read<ConversationProvider>()
          .addMessage(
            conversationId: widget.conversation.id,
            role: MessageRole.user,
            content: text,
          )
          .then<void>((_) {})
          .catchError((Object _) {}),
    );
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
      backgroundColor: _tone(
        _SignalChatTone.surface,
        Colors.black.withOpacity(0.7),
      ),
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
    if (message.isEmpty || _isLoading || _manualBusy || _openingCall) return;
    _clearManualSpeech();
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
    if (_isLoading || _manualBusy || _openingCall || _manualRestartBlocked)
      return;
    setState(() => _openingCall = true);
    _clearManualSpeech();
    final foregroundRevision = _foregroundRevision;
    bool stillWanted() =>
        _routeVisible && foregroundRevision == _foregroundRevision;
    try {
      if (!await _ensureMicPermission(stillWanted)) {
        if (_routeVisible && _micBlocked) {
          // Preserve the draft and surface recovery beside the voice controls.
          setState(() => _isVoiceInputMode = true);
        }
        return;
      }
      final service = await _readyXiaozhi();
      await service.stopPlayback();
      if (!mounted ||
          !stillWanted() ||
          _isLoading ||
          _manualBusy ||
          !identical(service, _xiaozhiService)) {
        return;
      }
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
      if (_routeVisible) {
        _showCustomSnackbar('Chưa thể gọi Xiaozhi. Kiểm tra kết nối và hồ sơ.');
      }
    } finally {
      if (mounted && !_disposed) setState(() => _openingCall = false);
    }
  }
}
