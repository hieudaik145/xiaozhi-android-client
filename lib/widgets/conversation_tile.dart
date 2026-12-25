import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/conversation.dart';
import '../providers/config_provider.dart';
import '../design/robot_ui.dart';
import '../utils/app_theme.dart';

class ConversationTile extends StatelessWidget {
  const ConversationTile({
    super.key,
    required this.conversation,
    this.onTap,
    this.onLongPress,
    this.voiceHomeEntry = false,
  });
  final Conversation conversation;
  final VoidCallback? onTap, onLongPress;
  final bool voiceHomeEntry;
  @override
  Widget build(BuildContext context) {
    final c = RobotColors.of(context);
    final item = conversation;
    final profile =
        item.isArchived
            ? null
            : context
                .watch<ConfigProvider>()
                .xiaozhiConfigs
                .where((p) => p.id == item.configId)
                .firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                item.isArchived
                    ? Icon(Icons.archive_outlined, color: c.violet)
                    : const RobotMark(size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.lastMessage,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.muted, fontSize: 14),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            item.isArchived
                                ? '${item.archiveProviderName} · Chỉ đọc'
                                : profile?.name ?? 'Giọng nói',
                            style: TextStyle(
                              color: item.isArchived ? c.violet : c.accent,
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            formatConversationTime(
                              item.lastMessageTime,
                              now: DateTime.now(),
                            ),
                            style: TextStyle(color: c.muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (onLongPress != null)
                  IconButton(
                    tooltip: 'Quản lý trò chuyện',
                    onPressed: onLongPress,
                    icon: const Icon(Icons.more_horiz),
                    visualDensity: VisualDensity.compact,
                  )
                else
                  Icon(Icons.chevron_right, color: c.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Labels a message by local calendar day, not by elapsed 24-hour periods.
String formatConversationTime(DateTime value, {required DateTime now}) {
  final local = value.toLocal();
  final today = now.toLocal();
  // These UTC dates represent day labels only; a daylight-saving change
  // cannot turn a calendar day into a 23- or 25-hour interval here.
  final day = DateTime.utc(local.year, local.month, local.day);
  final currentDay = DateTime.utc(today.year, today.month, today.day);
  final daysAgo = currentDay.difference(day).inDays;
  String twoDigits(int part) => part.toString().padLeft(2, '0');
  if (daysAgo == 0) {
    return '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
  }
  if (daysAgo == 1) return 'Hôm qua';
  if (daysAgo >= 2 && daysAgo <= 7) {
    return const [
      'Thứ Hai',
      'Thứ Ba',
      'Thứ Tư',
      'Thứ Năm',
      'Thứ Sáu',
      'Thứ Bảy',
      'Chủ nhật',
    ][local.weekday - 1];
  }
  final date = '${twoDigits(local.day)}/${twoDigits(local.month)}';
  return local.year == today.year ? date : '$date/${local.year}';
}
