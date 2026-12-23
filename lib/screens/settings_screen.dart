import '../models/wake_phrase.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import '../design/robot_ui.dart';
import '../models/voice_preferences.dart';
import '../models/xiaozhi_config.dart';
import '../providers/config_provider.dart';
import '../providers/theme_provider.dart';
import '../services/xiaozhi_connection_check.dart';
import '../utils/app_theme.dart';
import 'xiaozhi_connection_check_dialog.dart';
import 'xiaozhi_ota_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.openXiaozhi = false,
    this.createConnectionCheck,
    this.voiceHomeEntry = false,
    this.voiceHomeControls,
    this.voicePreferences,
  });
  final bool openXiaozhi, voiceHomeEntry;
  final Widget? voiceHomeControls;
  final VoicePreferences? voicePreferences;
  final XiaozhiConnectionCheck Function()? createConnectionCheck;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final VoicePreferences prefs =
      widget.voicePreferences ?? VoicePreferences();
  String? loadError;
  @override
  void initState() {
    super.initState();
    if (!prefs.loaded) loadPreferences();
  }

  Future<void> loadPreferences() async {
    try {
      await prefs.load();
      if (mounted) setState(() => loadError = null);
    } catch (_) {
      if (mounted)
        setState(
          () =>
              loadError =
                  'Chưa đọc được cài đặt. Đóng và mở lại màn này để thử lại.',
        );
    }
  }

  @override
  void dispose() {
    if (widget.voicePreferences == null) prefs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.openXiaozhi)
      return XiaozhiProfilesScreen(
        createConnectionCheck: widget.createConnectionCheck,
      );
    final p = context.watch<ConfigProvider>();
    final selected =
        p.xiaozhiConfigs
            .where((x) => x.id == p.selectedVoiceHomeId)
            .firstOrNull;
    return RobotPage(
      title: 'Cài đặt',
      children: [
        if (loadError != null)
          RobotNotice('Chưa tải được cài đặt', loadError!, error: true),
        Row(
          children: [
            const RobotMark(size: 48),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    selected?.name ?? 'Chưa chọn trợ lý',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const Text('Trợ lý đang dùng · Mic đã tắt'),
                ],
              ),
            ),
          ],
        ),
        const RobotSection('Trợ lý'),
        RobotGroup(
          children: [
            RobotNav(
              title: 'Giọng nói & đánh thức',
              subtitle: 'Cách gọi, nghe tiếp, màn hình khóa',
              icon: Icons.mic_none,
              onTap:
                  !prefs.loaded
                      ? null
                      : () => robotPush(
                        context,
                        VoiceSettingsScreen(
                          preferences: prefs,
                          homeControls: widget.voiceHomeControls,
                        ),
                      ),
            ),
            RobotNav(
              title: 'Hồ sơ Xiaozhi',
              subtitle: 'Trợ lý, OTA và kết nối',
              icon: Icons.link,
              onTap:
                  () => robotPush(
                    context,
                    XiaozhiProfilesScreen(
                      createConnectionCheck: widget.createConnectionCheck,
                    ),
                  ),
            ),
          ],
        ),
        const RobotSection('Cá nhân hóa'),
        RobotGroup(
          children: [
            RobotNav(
              title: 'Giao diện',
              subtitle: 'Chủ đề và chuyển động',
              icon: Icons.dark_mode_outlined,
              onTap:
                  !prefs.loaded
                      ? null
                      : () => robotPush(
                        context,
                        AppearanceScreen(preferences: prefs),
                      ),
            ),
            RobotNav(
              title: 'Quyền & trạng thái',
              subtitle: 'Mic và thông báo Android',
              icon: Icons.shield_outlined,
              onTap: () => robotPush(context, const RobotPermissionsScreen()),
            ),
          ],
        ),
        const RobotSection('Thông tin'),
        const Text('RobotAI', style: TextStyle(fontWeight: FontWeight.w600)),
        const Text(
          'Android · Trợ lý giọng nói',
          style: TextStyle(fontSize: 14),
        ),
        if (p.loadFailed)
          const RobotNotice(
            'Chưa mở được hồ sơ',
            'Mở khóa thiết bị rồi thử lại.',
            error: true,
          ),
      ],
    );
  }
}

class VoiceSettingsScreen extends StatefulWidget {
  const VoiceSettingsScreen({
    super.key,
    required this.preferences,
    this.homeControls,
  });
  final VoicePreferences preferences;
  final Widget? homeControls;
  @override
  State<VoiceSettingsScreen> createState() => _VoiceSettingsScreenState();
}

class _VoiceSettingsScreenState extends State<VoiceSettingsScreen> {
  bool busy = false;
  String? error;
  Future<void> change(String name, Object value) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.preferences.set(name, value);
      if (mounted) setState(() => error = null);
    } catch (_) {
      if (mounted)
        setState(() => error = 'Không lưu được cài đặt. Hãy thử lại.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget choices<T>(
    String label,
    String hint,
    List<(T, String)> values,
    T selected,
    String key,
  ) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        Text(hint, style: TextStyle(color: RobotColors.of(context).muted)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final v in values)
              ChoiceChip(
                label: Text(v.$2),
                selected: v.$1 == selected,
                onSelected: busy ? null : (_) => change(key, v.$1 as Object),
                showCheckmark: false,
                materialTapTargetSize: MaterialTapTargetSize.padded,
              ),
          ],
        ),
      ],
    ),
  );
  Widget toggle(
    String title,
    String sub,
    bool value,
    String key, {
    bool enabled = true,
  }) => SwitchListTile(
    title: Text(title),
    subtitle: Text(sub),
    value: value,
    onChanged: busy || !enabled ? null : (v) => change(key, v),
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.preferences,
    builder: (context, _) {
      final p = widget.preferences;
      return RobotPage(
        title: 'Giọng nói & đánh thức',
        children: [
          const Text('Mic đã tắt · Lưu cài đặt không tự bật mic.'),
          if (error != null) RobotNotice('Chưa lưu', error!, error: true),
          const RobotSection('Bắt đầu'),
          RobotGroup(
            children: [
              const RobotNav(
                title: 'Chạm để nói',
                subtitle:
                    'Luôn có trên khay Home; dùng cả khi đang chờ từ khóa.',
                icon: Icons.touch_app_outlined,
              ),
              toggle(
                'Cho phép gọi “$robotWakePhrase”',
                'Bật lựa chọn chờ từ khóa. Vẫn cần bấm Bật chờ gọi trên Home.',
                p.keywordEnabled,
                'keywordEnabled',
              ),
            ],
          ),
          const RobotSection('Hội thoại'),
          RobotGroup(
            children: [
              choices(
                'Sau khi trả lời',
                'Chọn nghe tiếp hay quay về chờ gọi.',
                [(false, 'Chờ gọi lại'), (true, 'Nghe câu tiếp')],
                p.continuous,
                'continuous',
              ),
              if (p.continuous)
                choices(
                  'Chờ bạn nói tiếp',
                  'Tính sau khi loa phát hết.',
                  [(5, '5s'), (10, '10s'), (15, '15s'), (30, '30s')],
                  p.followupSeconds,
                  'followup',
                ),
            ],
          ),
          const RobotSection('Khóa màn hình'),
          RobotGroup(
            children: [
              toggle(
                'Cho phép gọi khi khóa màn',
                p.keywordEnabled
                    ? 'Nghe từ khóa tại máy; có thông báo Dừng mic.'
                    : 'Không hoạt động khi gọi bằng từ khóa đang tắt.',
                p.effectiveLockScreen,
                'lock',
                enabled: p.keywordEnabled,
              ),
              if (p.effectiveLockScreen)
                const RobotNav(
                  title: 'Thời hạn phiên chờ',
                  subtitle: 'Bản thử nghiệm · đo pin trước khi mở rộng',
                  icon: Icons.timer_outlined,
                  trailing: Text('10 phút'),
                ),
            ],
          ),
          const RobotSection('Âm báo & phụ đề'),
          RobotGroup(
            children: [
              toggle(
                'Âm báo sẵn sàng',
                'Sau khi nhận từ khóa, biết lúc bắt đầu nói.',
                p.cue,
                'cue',
              ),
              toggle(
                'Hiện phụ đề',
                'Lời nói được nhận và câu trả lời.',
                p.captions,
                'captions',
              ),
            ],
          ),
          const RobotSection('Trợ lý trên Home'),
          RobotGroup(
            children: [
              RobotNav(
                title: 'Hồ sơ cho màn robot',
                subtitle:
                    context.watch<ConfigProvider>().selectedVoiceHomeId == null
                        ? 'Chưa chọn hồ sơ'
                        : 'Chọn hoặc đổi trợ lý',
                icon: Icons.link,
                onTap:
                    () =>
                        robotPush(context, const HomeProfileSelectionScreen()),
              ),
            ],
          ),
        ],
      );
    },
  );
}

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key, required this.preferences});
  final VoicePreferences preferences;
  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    return ListenableBuilder(
      listenable: preferences,
      builder:
          (context, _) => RobotPage(
            title: 'Giao diện',
            children: [
              const RobotSection('Chủ đề'),
              RobotGroup(
                children: [
                  for (final dark in [true, false])
                    RadioListTile<bool>(
                      title: Text(dark ? 'Tối' : 'Sáng'),
                      subtitle: Text(
                        dark
                            ? 'Nền navy, điểm nhấn xanh ngọc'
                            : 'Nội dung sáng, dễ đọc ban ngày',
                      ),
                      value: dark,
                      groupValue: theme.isDarkMode,
                      onChanged: (value) async {
                        try {
                          await theme.setDark(value!);
                        } catch (_) {
                          if (context.mounted)
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Không lưu được giao diện.'),
                              ),
                            );
                        }
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'Màn robot và gọi thoại luôn dùng nền tối để giữ nhận diện và giảm chói.',
              ),
              const RobotSection('Chuyển động'),
              RobotGroup(
                children: [
                  SwitchListTile(
                    title: const Text('Giảm chuyển động'),
                    subtitle: const Text(
                      'Luôn giảm hiệu ứng. Khi tắt, theo cài đặt hệ thống.',
                    ),
                    value: preferences.reduceMotion,
                    onChanged: (v) async {
                      try {
                        await preferences.set('reduceMotion', v);
                      } catch (_) {
                        if (context.mounted)
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Không lưu được cài đặt.'),
                            ),
                          );
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
    );
  }
}

class RobotPermissionsScreen extends StatefulWidget {
  const RobotPermissionsScreen({super.key});
  @override
  State<RobotPermissionsScreen> createState() => _RobotPermissionsScreenState();
}

class _RobotPermissionsScreenState extends State<RobotPermissionsScreen>
    with WidgetsBindingObserver {
  PermissionStatus? mic, notification;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    read();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) read();
  }

  Future<void> read() async {
    try {
      final m = await Permission.microphone.status,
          n = await Permission.notification.status;
      if (mounted)
        setState(() {
          mic = m;
          notification = n;
          error = null;
        });
    } catch (_) {
      if (mounted)
        setState(
          () => error = 'Không đọc được quyền Android. Bạn có thể thử lại.',
        );
    }
  }

  String label(PermissionStatus? s) =>
      s == null
          ? 'Đang kiểm tra…'
          : s.isGranted
          ? 'Đã cho phép'
          : s.isPermanentlyDenied || s.isRestricted
          ? 'Cần mở Cài đặt Android'
          : 'Chưa cho phép';
  Future<void> request(Permission permission) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final s = await permission.status;
      if (s.isPermanentlyDenied || s.isRestricted) {
        await openAppSettings();
      } else {
        await permission.request();
      }
      await read();
    } catch (_) {
      if (mounted)
        setState(
          () =>
              error = 'Không đổi được quyền. Thử lại hoặc mở Cài đặt Android.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => RobotPage(
    title: 'Quyền & trạng thái',
    children: [
      if (error != null)
        RobotNotice('Chưa kiểm tra được quyền', error!, error: true),
      const RobotNotice(
        'Bạn kiểm soát microphone',
        'Cấp quyền không tự bật mic. Chỉ bắt đầu từ màn robot.',
      ),
      RobotGroup(
        children: [
          RobotNav(
            title: 'Microphone',
            subtitle: label(mic),
            icon: Icons.mic_none,
            onTap: busy ? null : () => request(Permission.microphone),
          ),
          RobotNav(
            title: 'Thông báo Android',
            subtitle: label(notification),
            icon: Icons.notifications_none,
            onTap: busy ? null : () => request(Permission.notification),
          ),
        ],
      ),
      const SizedBox(height: 16),
      const Text(
        'Khi chờ gọi lúc khóa màn, thông báo có nút Dừng mic. Không hiển thị nội dung hội thoại trên màn khóa.',
      ),
    ],
  );
}

class XiaozhiProfilesScreen extends StatelessWidget {
  const XiaozhiProfilesScreen({super.key, this.createConnectionCheck});
  final XiaozhiConnectionCheck Function()? createConnectionCheck;
  @override
  Widget build(BuildContext context) {
    final p = context.watch<ConfigProvider>();
    final profiles =
        p.xiaozhiConfigs.toList()..sort(
          (a, b) => (a.id == p.selectedVoiceHomeId ? -1 : 0).compareTo(
            b.id == p.selectedVoiceHomeId ? -1 : 0,
          ),
        );
    return RobotPage(
      title: 'Hồ sơ Xiaozhi',
      children: [
        const Text('Quản lý trợ lý và máy chủ của bạn.'),
        if (p.loadFailed)
          const RobotNotice(
            'Chưa mở được hồ sơ',
            'Mở khóa thiết bị rồi thử lại.',
            error: true,
          ),
        if (profiles.isEmpty)
          const RobotEmpty(
            title: 'Chưa có hồ sơ',
            message: 'Thêm trợ lý để bắt đầu.',
            icon: Icons.link,
          )
        else ...[
          const RobotSection('Hồ sơ của bạn'),
          RobotGroup(
            children: [
              for (final profile in profiles)
                ListTile(
                  key: ValueKey('xiaozhi-profile-${profile.id}'),
                  titleAlignment: ListTileTitleAlignment.top,
                  leading: const RobotMark(),
                  title: Text(
                    profile.name,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        Uri.tryParse(profile.websocketUrl)?.host ??
                            'Máy chủ Xiaozhi',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (profile.id == p.selectedVoiceHomeId)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.check_circle_outline,
                              size: 16,
                              color: RobotColors.of(context).accent,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                'Đang dùng cho robot',
                                style: TextStyle(
                                  color: RobotColors.of(context).accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap:
                      () => robotPush(
                        context,
                        XiaozhiProfileDetailScreen(
                          profile: profile,
                          createConnectionCheck: createConnectionCheck,
                        ),
                      ),
                ),
            ],
          ),
        ],
        const RobotSection('Thêm hồ sơ'),
        RobotGroup(
          children: [
            RobotNav(
              title: 'Kích hoạt qua OTA',
              subtitle: 'Dùng mã kích hoạt từ máy chủ',
              icon: Icons.add,
              onTap:
                  p.loadFailed
                      ? null
                      : () => robotPush(context, const XiaozhiOtaScreen()),
            ),
            RobotNav(
              title: 'Cấu hình thủ công',
              subtitle: 'Nhập WebSocket và thông tin thiết bị',
              icon: Icons.link,
              onTap:
                  p.loadFailed
                      ? null
                      : () =>
                          robotPush(context, const XiaozhiProfileFormScreen()),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text('Thông tin kết nối được lưu trên thiết bị.'),
      ],
    );
  }
}

class XiaozhiProfileDetailScreen extends StatelessWidget {
  const XiaozhiProfileDetailScreen({
    super.key,
    required this.profile,
    this.createConnectionCheck,
  });
  final XiaozhiConfig profile;
  final XiaozhiConnectionCheck Function()? createConnectionCheck;
  @override
  Widget build(BuildContext context) {
    final p = context.watch<ConfigProvider>();
    final current =
        p.xiaozhiConfigs.where((x) => x.id == profile.id).firstOrNull;
    if (current == null)
      return const RobotPage(
        title: 'Chi tiết hồ sơ',
        children: [
          RobotEmpty(
            title: 'Hồ sơ không còn tồn tại',
            message: 'Quay lại danh sách để chọn hồ sơ khác.',
          ),
        ],
      );
    final selected = current.id == p.selectedVoiceHomeId;
    return RobotPage(
      title: 'Chi tiết hồ sơ',
      children: [
        const Center(child: RobotMark(size: 64)),
        const SizedBox(height: 12),
        Text(
          current.name,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          Uri.tryParse(current.websocketUrl)?.host ?? '',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (selected) ...[
              Icon(
                Icons.check_circle_outline,
                size: 18,
                color: RobotColors.of(context).accent,
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                selected ? 'Đang dùng cho robot' : 'Chưa chọn cho Home',
                textAlign: TextAlign.center,
                style: TextStyle(color: RobotColors.of(context).accent),
              ),
            ),
          ],
        ),
        const RobotSection('Kết nối'),
        RobotGroup(
          children: [
            RobotNav(
              title: 'Kiểm tra kết nối',
              subtitle: 'Kiểm tra máy chủ, không mở mic',
              icon: Icons.refresh,
              onTap:
                  () => robotPush(
                    context,
                    XiaozhiConnectionCheckDialog(
                      profile: current,
                      profiles: p,
                      check:
                          createConnectionCheck?.call() ??
                          XiaozhiConnectionCheck(),
                    ),
                  ),
            ),
            RobotNav(
              title:
                  current.otaEndpoint == null
                      ? 'Chỉnh sửa hồ sơ'
                      : 'Kích hoạt lại qua OTA',
              subtitle:
                  current.otaEndpoint == null
                      ? 'Địa chỉ máy chủ, ID và token'
                      : 'Nhận lại cấu hình từ máy chủ',
              icon: Icons.edit_outlined,
              onTap:
                  () => robotPush(
                    context,
                    current.otaEndpoint == null
                        ? XiaozhiProfileFormScreen(profile: current)
                        : XiaozhiOtaScreen(
                          initialEndpoint: current.otaEndpoint!,
                        ),
                  ),
            ),
          ],
        ),
        if (!selected) ...[
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () async {
              try {
                await p.selectVoiceHomeProfile(current);
              } catch (_) {
                if (context.mounted)
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Không chọn được hồ sơ. Hãy thử lại.'),
                    ),
                  );
              }
            },
            child: const Text('Dùng hồ sơ này cho robot'),
          ),
        ],
        const RobotSection('Quản lý hồ sơ'),
        RobotGroup(
          children: [
            RobotNav(
              title: 'Xóa hồ sơ',
              subtitle: 'Lịch sử trò chuyện cũ vẫn được giữ',
              icon: Icons.delete_outline,
              danger: true,
              onTap: () async {
                final deleted = await robotPush<bool>(
                  context,
                  RobotDeleteScreen(
                    title: 'Xóa hồ sơ?',
                    name: current.name,
                    message:
                        'Hồ sơ và token trên máy sẽ bị xóa. Lịch sử trò chuyện cũ vẫn được giữ; không xóa thiết bị trên Console.',
                    delete:
                        () => p.deleteXiaozhiConfig(
                          current.id,
                          expected: current,
                        ),
                  ),
                );
                if (deleted == true && context.mounted) Navigator.pop(context);
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          'Token được ẩn. Thay đổi cấu hình sẽ dừng phiên nghe hiện tại.',
        ),
      ],
    );
  }
}

class HomeProfileSelectionScreen extends StatelessWidget {
  const HomeProfileSelectionScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.watch<ConfigProvider>();
    return RobotPage(
      title: 'Chọn trợ lý cho robot',
      children: [
        const Text('Chọn hồ sơ dùng trên màn robot. Mic vẫn tắt.'),
        const SizedBox(height: 16),
        if (p.xiaozhiConfigs.isEmpty)
          const RobotEmpty(
            title: 'Chưa có hồ sơ',
            message: 'Thêm hồ sơ qua OTA để bắt đầu.',
            icon: Icons.link,
          )
        else
          RobotGroup(
            children: [
              for (final x in p.xiaozhiConfigs)
                RobotNav(
                  title: x.name,
                  subtitle: Uri.tryParse(x.websocketUrl)?.host,
                  icon:
                      x.id == p.selectedVoiceHomeId
                          ? Icons.check_circle_outline
                          : Icons.link,
                  onTap: () async {
                    try {
                      await p.selectVoiceHomeProfile(x);
                      if (context.mounted) Navigator.pop(context);
                    } catch (_) {
                      if (context.mounted)
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Không chọn được hồ sơ.'),
                          ),
                        );
                    }
                  },
                ),
            ],
          ),
        const RobotSection('Thêm trợ lý'),
        RobotGroup(
          children: [
            RobotNav(
              title: 'Kích hoạt qua OTA',
              icon: Icons.add,
              onTap: () => robotPush(context, const XiaozhiOtaScreen()),
            ),
            RobotNav(
              title: 'WebSocket thủ công',
              icon: Icons.link,
              onTap: () => robotPush(context, const XiaozhiProfileFormScreen()),
            ),
          ],
        ),
      ],
    );
  }
}

class XiaozhiProfileFormScreen extends StatefulWidget {
  const XiaozhiProfileFormScreen({super.key, this.profile});
  final XiaozhiConfig? profile;
  @override
  State<XiaozhiProfileFormScreen> createState() =>
      _XiaozhiProfileFormScreenState();
}

class _XiaozhiProfileFormScreenState extends State<XiaozhiProfileFormScreen> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.profile?.name),
      url = TextEditingController(text: widget.profile?.websocketUrl),
      device = TextEditingController(text: widget.profile?.macAddress),
      client = TextEditingController(text: widget.profile?.clientId),
      token = TextEditingController(text: widget.profile?.token);
  bool saving = false;
  String? error;
  @override
  void dispose() {
    for (final c in [name, url, device, client, token]) c.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      final p = context.read<ConfigProvider>();
      final old = widget.profile;
      if (old == null) {
        await p.addXiaozhiConfig(
          name.text.trim(),
          url.text.trim(),
          token: token.text.trim(),
          customMacAddress:
              device.text.trim().isEmpty ? null : device.text.trim(),
          clientId: client.text.trim().isEmpty ? null : client.text.trim(),
        );
      } else {
        if (!p.xiaozhiConfigs.any((x) => identical(x, old)))
          throw const XiaozhiProfileChanged();
        await p.updateXiaozhiConfig(
          old.copyWith(
            name: name.text.trim(),
            websocketUrl: url.text.trim(),
            macAddress: device.text.trim(),
            clientId: client.text.trim(),
            clearClientId: client.text.trim().isEmpty,
            token: token.text.trim(),
          ),
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted)
        setState(
          () =>
              error =
                  'Không thể lưu hồ sơ an toàn. Kiểm tra địa chỉ hoặc thử lại.',
        );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget field(
    String label,
    TextEditingController c, {
    String? hint,
    bool secret = false,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: TextFormField(
      controller: c,
      enabled: !saving,
      obscureText: secret,
      enableSuggestions: !secret,
      autocorrect: false,
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        helperMaxLines: 3,
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: RobotPage(
      title:
          widget.profile == null ? 'Thêm hồ sơ Xiaozhi' : 'Sửa hồ sơ Xiaozhi',
      canBack: !saving,
      children: [
        const RobotNotice(
          'Thông tin kết nối',
          'Thay đổi thông tin xác thực sẽ dừng các phiên nghe cũ.',
        ),
        if (error != null) RobotNotice('Chưa lưu', error!, error: true),
        Form(
          key: form,
          child: Column(
            children: [
              field(
                'Tên hồ sơ',
                name,
                validator:
                    (v) =>
                        v?.trim().isNotEmpty == true ? null : 'Nhập tên hồ sơ.',
              ),
              field(
                'WebSocket URL',
                url,
                hint: 'Dùng WSS khi có token; không chứa query hoặc mật khẩu.',
                validator: (v) {
                  final u = Uri.tryParse(v?.trim() ?? '');
                  return u != null &&
                          {'ws', 'wss'}.contains(u.scheme) &&
                          u.host.isNotEmpty &&
                          u.userInfo.isEmpty &&
                          !u.hasQuery &&
                          !u.hasFragment &&
                          (token.text.isEmpty || u.scheme == 'wss')
                      ? null
                      : 'Nhập URL ws:// hoặc wss:// hợp lệ.';
                },
              ),
              field(
                'Device ID (MAC)',
                device,
                hint: 'Để trống để tự tạo khi thêm mới.',
                validator:
                    (v) =>
                        widget.profile != null && v!.trim().isEmpty
                            ? 'Nhập Device ID.'
                            : null,
              ),
              field('Client ID', client, hint: 'Để trống để dùng Device ID.'),
              field('Token (nếu yêu cầu)', token, secret: true),
            ],
          ),
        ),
      ],
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(
            onPressed: saving ? null : save,
            child: Text(saving ? 'Đang lưu…' : 'Lưu hồ sơ'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
        ],
      ),
    ),
  );
}

class RobotDeleteScreen extends StatefulWidget {
  const RobotDeleteScreen({
    super.key,
    required this.title,
    required this.name,
    required this.message,
    required this.delete,
  });
  final String title, name, message;
  final Future<void> Function() delete;
  @override
  State<RobotDeleteScreen> createState() => _RobotDeleteScreenState();
}

class _RobotDeleteScreenState extends State<RobotDeleteScreen> {
  bool busy = false, failed = false;
  Future<void> run() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.delete();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: RobotPage(
      title: widget.title,
      canBack: !busy,
      children: [
        RobotEmpty(
          title: widget.name,
          message: widget.message,
          icon: Icons.delete_outline,
        ),
        if (failed)
          const RobotNotice(
            'Chưa xóa được',
            'Dữ liệu chưa được xác nhận xóa. Bạn có thể thử lại.',
            error: true,
          ),
      ],
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: RobotColors.of(context).error,
              foregroundColor: RobotColors.of(context).background,
            ),
            onPressed: busy ? null : run,
            child: Text(
              busy
                  ? 'Đang xóa…'
                  : failed
                  ? 'Thử xóa lại'
                  : 'Xóa',
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: busy ? null : () => Navigator.pop(context, false),
            child: const Text('Giữ lại'),
          ),
        ],
      ),
    ),
  );
}
