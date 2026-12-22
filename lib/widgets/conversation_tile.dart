import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/providers/config_provider.dart';

class ConversationTile extends StatelessWidget {
  final Conversation conversation;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool voiceHomeEntry;

  static const _ink = Color(0xfff4f7ff);
  static const _soft = Color(0xffaebedb);
  static const _accent = Color(0xffa2e9ff);

  const ConversationTile({
    super.key,
    required this.conversation,
    this.onTap,
    this.onLongPress,
    this.voiceHomeEntry = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color:
            voiceHomeEntry
                ? (conversation.isPinned
                    ? const Color(0xff203653)
                    : const Color(0xff142339))
                : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color:
              voiceHomeEntry ? const Color(0xff415377) : Colors.grey.shade100,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 4,
            spreadRadius: 0,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              children: [
                _buildAvatar(),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        conversation.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: voiceHomeEntry ? _ink : Colors.black,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _buildTypeTag(context),
                          Text(
                            _formatTime(conversation.lastMessageTime),
                            style: TextStyle(
                              fontSize: 14,
                              color:
                                  voiceHomeEntry ? _soft : Colors.grey.shade500,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        conversation.lastMessage,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          color: voiceHomeEntry ? _soft : Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  margin: const EdgeInsets.only(left: 8),
                  child: Icon(
                    Icons.chevron_right,
                    color: voiceHomeEntry ? _soft : Colors.grey.shade300,
                    size: 20,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTypeTag(BuildContext context) {
    final archived = conversation.isArchived;
    final label =
        archived
            ? '${conversation.archiveProviderName} \u00b7 Ch\u1ec9 \u0111\u1ecdc'
            : context
                    .watch<ConfigProvider>()
                    .xiaozhiConfigs
                    .where((profile) => profile.id == conversation.configId)
                    .firstOrNull
                    ?.name ??
                'Gi\u1ecdng n\u00f3i';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color:
            voiceHomeEntry
                ? const Color(0xff223452)
                : archived
                ? Colors.blue.shade50
                : Colors.purple.shade50,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          color:
              voiceHomeEntry
                  ? (archived ? const Color(0xffd9c6ff) : _accent)
                  : archived
                  ? Colors.blue.shade600
                  : Colors.purple.shade600,
        ),
      ),
    );
  }

  Widget _buildAvatar() {
    if (voiceHomeEntry) {
      return Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xff415377)),
          color: const Color(0xff1a2b43),
        ),
        child: Icon(
          conversation.isArchived
              ? Icons.archive_outlined
              : conversation.isPinned
              ? Icons.push_pin_outlined
              : Icons.chat_bubble_outline,
          color: _accent,
          size: 20,
        ),
      );
    }
    if (conversation.isArchived) {
      return CircleAvatar(
        radius: 24,
        backgroundColor: Colors.blue.shade400,
        child: const Icon(
          Icons.chat_bubble_outline,
          color: Colors.white,
          size: 24,
        ),
      );
    } else {
      return CircleAvatar(
        radius: 24,
        backgroundColor: Colors.purple.shade400,
        child: const Icon(Icons.mic, color: Colors.white, size: 24),
      );
    }
  }

  String _formatTime(DateTime dateTime) {
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inDays > 0 && difference.inDays <= 1) {
      return 'Hôm qua';
    } else if (difference.inDays > 1 && difference.inDays <= 7) {
      return '${_getWeekday(dateTime.weekday)}';
    } else {
      // 当天显示时间
      final hour = dateTime.hour.toString().padLeft(2, '0');
      final minute = dateTime.minute.toString().padLeft(2, '0');
      return '$hour:$minute';
    }
  }

  String _getWeekday(int weekday) {
    switch (weekday) {
      case 1:
        return 'Thứ Hai';
      case 2:
        return 'Thứ Ba';
      case 3:
        return 'Thứ Tư';
      case 4:
        return 'Thứ Năm';
      case 5:
        return 'Thứ Sáu';
      case 6:
        return 'Thứ Bảy';
      case 7:
        return 'Chủ nhật';
      default:
        return '';
    }
  }
}
