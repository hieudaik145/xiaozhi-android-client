import '../utils/app_theme.dart';
import '../design/robot_ui.dart';
import 'package:ai_assistant/utils/app_display_text.dart';
import 'dart:math';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/models/conversation.dart';

enum _SignalMessageTone {
  surface(Color(0xff11182a)),
  userSurface(Color(0xff203551)),
  control(Color(0xff1a2943)),
  line(Color(0xff3b4b67)),
  ink(Color(0xfff4f7ff)),
  secondary(Color(0xffaebedb)),
  accent(Color(0xff90f6e7)),
  accentInk(Color(0xff102727));

  const _SignalMessageTone(this.color);
  final Color color;
}

class MessageBubble extends StatelessWidget {
  final Message message;
  final bool isThinking;
  final ConversationType? conversationType;
  final bool voiceHomeEntry;

  const MessageBubble({
    super.key,
    required this.message,
    this.isThinking = false,
    this.conversationType,
    this.voiceHomeEntry = false,
  });

  Color _tone(BuildContext context, _SignalMessageTone tone, Color legacy) {
    final c = RobotColors.of(context);
    return switch (tone) {
      _SignalMessageTone.surface => c.surface,
      _SignalMessageTone.userSurface => c.accentSurface,
      _SignalMessageTone.control => c.raised,
      _SignalMessageTone.line => c.line,
      _SignalMessageTone.ink => c.ink,
      _SignalMessageTone.secondary => c.muted,
      _SignalMessageTone.accent => c.accent,
      _SignalMessageTone.accentInk => c.onAccent,
    };
  }

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == MessageRole.user;
    final isSystem = message.role == MessageRole.system;

    // 系统消息使用不同的展示方式
    if (isSystem) {
      return _buildSystemMessage(context);
    }

    // 使用更高效的布局
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isUser) _buildAvatar(context),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              crossAxisAlignment:
                  isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      message.isImage
                          ? const EdgeInsets.all(4)
                          : const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                  decoration: BoxDecoration(
                    color:
                        isUser
                            ? _tone(
                              context,
                              _SignalMessageTone.userSurface,
                              const Color(0xFF4B5563),
                            )
                            : _tone(
                              context,
                              _SignalMessageTone.surface,
                              Colors.white,
                            ),
                    borderRadius: BorderRadius.circular(12),
                    border:
                        !isUser
                            ? Border.all(
                              color: _tone(
                                context,
                                _SignalMessageTone.line,
                                Colors.grey.shade200,
                              ),
                            )
                            : null,
                  ),
                  // 检查是否为图片消息
                  child:
                      isThinking
                          ? _buildThinkingIndicator(context)
                          : message.isImage
                          ? _buildImageContent(context)
                          : Text(
                            message.content,
                            style: TextStyle(
                              color: _tone(
                                context,
                                _SignalMessageTone.ink,
                                isUser ? Colors.white : Colors.black87,
                              ),
                              fontSize: 15,
                              // 添加高性能的文本渲染选项
                              height: 1.3,
                              leadingDistribution: TextLeadingDistribution.even,
                            ),
                          ),
                ),
                const SizedBox(height: 4),
                Text(
                  _formatTime(message.timestamp),
                  style: TextStyle(
                    fontSize: 12,
                    color: _tone(
                      context,
                      _SignalMessageTone.secondary,
                      Colors.grey.shade500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (isUser) const SizedBox(width: 32, height: 32),
        ],
      ),
    );
  }

  Widget _buildAvatar(BuildContext context) => const RobotMark(size: 32);

  Widget _buildThinkingIndicator(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildPulsatingDot(context, 0),
        _buildPulsatingDot(context, 1),
        _buildPulsatingDot(context, 2),
      ],
    );
  }

  Widget _buildPulsatingDot(BuildContext context, int index) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2),
      child: _ThinkingDot(
        index: index,
        color: _tone(
          context,
          _SignalMessageTone.secondary,
          Colors.grey.shade600,
        ),
      ),
    );
  }

  String _formatTime(DateTime dateTime) {
    return DateFormat('HH:mm').format(dateTime);
  }

  // 构建系统消息
  Widget _buildSystemMessage(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10.0),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: BoxDecoration(
            color: _tone(
              context,
              _SignalMessageTone.control,
              Colors.grey.shade100,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            AppDisplayText.systemMessage(message.content),
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
        ),
      ),
    );
  }

  // 构建图片内容
  Widget _buildImageContent(BuildContext context) {
    final isUser = message.role == MessageRole.user;

    // 检查是否有本地图片路径
    if (message.imageLocalPath != null && message.imageLocalPath!.isNotEmpty) {
      final imageFile = File(message.imageLocalPath!);
      if (!imageFile.existsSync()) {
        return _buildImagePlaceholder(context, isUser, "Ảnh đã bị xóa");
      }

      return Column(
        crossAxisAlignment:
            isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              imageFile,
              width: 200,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) {
                return _buildImagePlaceholder(
                  context,
                  isUser,
                  "Không thể tải ảnh",
                );
              },
            ),
          ),
          if (message.content.isNotEmpty &&
              !AppDisplayText.isImageUploadPlaceholder(message.content))
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 8, right: 8),
              child: Text(
                message.content,
                style: TextStyle(
                  color: _tone(
                    context,
                    _SignalMessageTone.ink,
                    isUser ? Colors.white : Colors.black87,
                  ),
                  fontSize: 13,
                ),
              ),
            ),
        ],
      );
    }

    return _buildImagePlaceholder(
      context,
      isUser,
      AppDisplayText.imagePlaceholder(message.content),
    );
  }

  Widget _buildImagePlaceholder(
    BuildContext context,
    bool isUser,
    String message,
  ) {
    return Container(
      padding: const EdgeInsets.all(8),
      width: 150,
      height: 150,
      decoration: BoxDecoration(
        color: _tone(
          context,
          _SignalMessageTone.control,
          isUser ? Colors.grey.shade700 : Colors.grey.shade200,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.image_not_supported,
              color: _tone(
                context,
                _SignalMessageTone.secondary,
                isUser ? Colors.white70 : Colors.black45,
              ),
              size: 40,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _tone(
                  context,
                  _SignalMessageTone.secondary,
                  isUser ? Colors.white70 : Colors.black45,
                ),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThinkingDot extends StatefulWidget {
  final int index;
  final Color color;

  const _ThinkingDot({required this.index, required this.color});

  @override
  State<_ThinkingDot> createState() => _ThinkingDotState();
}

class _ThinkingDotState extends State<_ThinkingDot>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat();

    // 为每个点添加延迟，使动画不同步
    Future.delayed(Duration(milliseconds: 150 * widget.index), () {
      if (mounted) {
        _controller.repeat();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(
            0,
            sin((_controller.value * 2 * pi) + (widget.index * 1.0)) * 4,
          ),
          child: Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: widget.color,
              shape: BoxShape.circle,
            ),
          ),
        );
      },
    );
  }
}
