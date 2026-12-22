import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/widgets/settings_section.dart';
import 'package:ai_assistant/services/xiaozhi_connection_check.dart';
import 'xiaozhi_connection_check_dialog.dart';
import 'xiaozhi_ota_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.openXiaozhi = false,
    this.createConnectionCheck,
    this.voiceHomeEntry = false,
    this.voiceHomeControls,
  });

  final bool openXiaozhi;
  final bool voiceHomeEntry;
  final Widget? voiceHomeControls;
  final XiaozhiConnectionCheck Function()? createConnectionCheck;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _checkDialogOpen = false;
  static const _navy = Color(0xff0a0e1a);
  static const _panel = Color(0xff142339);
  static const _ink = Color(0xfff4f7ff);
  static const _soft = Color(0xffaebedb);
  static const _accent = Color(0xffa2e9ff);
  static const _line = Color(0xff415377);

  Color get _panelColor => widget.voiceHomeEntry ? _panel : Colors.white;
  Color get _bodyColor => widget.voiceHomeEntry ? _ink : Colors.black;
  Color get _secondaryColor =>
      widget.voiceHomeEntry ? _soft : Colors.grey.shade600;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      initialIndex: widget.openXiaozhi ? 1 : 0,
      vsync: this,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: widget.voiceHomeEntry ? _navy : const Color(0xFFF5F5F5),
      appBar: AppBar(
        backgroundColor: widget.voiceHomeEntry ? _navy : Colors.white,
        systemOverlayStyle:
            widget.voiceHomeEntry ? SystemUiOverlayStyle.light : null,
        elevation: 1,
        toolbarHeight: 70,
        leading: IconButton(
          tooltip: widget.voiceHomeEntry ? 'Về robot' : 'Quay lại',
          icon: Icon(
            Icons.arrow_back,
            color: widget.voiceHomeEntry ? _accent : Colors.black,
            size: 26,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Cài đặt',
          style: TextStyle(
            color: _bodyColor,
            fontWeight: FontWeight.bold,
            fontSize: 24,
          ),
        ),
      ),
      body: Column(
        children: [
          _buildTabBar(),
          if (context.watch<ConfigProvider>().loadFailed)
            ListTile(
              title: Text(
                'Không mở được kho hồ sơ an toàn. Mở khóa thiết bị rồi thử lại.',
                style: TextStyle(color: _bodyColor),
              ),
            ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [_buildGeneralTab(), _buildXiaozhiConfigTab()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar() {
    return Container(
      color: widget.voiceHomeEntry ? _navy : const Color(0xFFF8F9FA),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          color: widget.voiceHomeEntry ? _panel : const Color(0xFFE8E8E8),
          borderRadius: BorderRadius.circular(10),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 2,
              spreadRadius: 0,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: TabBar(
          controller: _tabController,
          indicator: BoxDecoration(
            color:
                widget.voiceHomeEntry ? const Color(0xff263b58) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.1),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          indicatorPadding: const EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 3,
          ),
          labelPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
          indicatorSize: TabBarIndicatorSize.tab,
          labelColor: widget.voiceHomeEntry ? _accent : Colors.black,
          unselectedLabelColor:
              widget.voiceHomeEntry ? _soft : Colors.grey.shade700,
          dividerColor: Colors.transparent,
          overlayColor: MaterialStateProperty.all(Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          labelStyle: (Theme.of(context).textTheme.labelLarge ??
                  const TextStyle())
              .copyWith(fontWeight: FontWeight.w600, fontSize: 16),
          unselectedLabelStyle: (Theme.of(context).textTheme.labelLarge ??
                  const TextStyle())
              .copyWith(fontWeight: FontWeight.w500, fontSize: 16),
          tabs: const [Tab(text: 'Chung'), Tab(text: 'Xiaozhi')],
        ),
      ),
    );
  }

  Widget _buildGeneralTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.voiceHomeControls case final controls?)
          _buildCard(
            title: 'Trợ lý giọng nói',
            subtitle: 'Chọn cách RobotAI nghe khi mở ứng dụng.',
            child: DefaultTextStyle.merge(
              style: TextStyle(color: _bodyColor),
              child: controls,
            ),
          ),
        _buildCard(
          title: 'Giao diện',
          subtitle: 'Tùy chỉnh giao diện ứng dụng',
          child: Consumer<ThemeProvider>(
            builder:
                (context, themeProvider, child) => SwitchListTile.adaptive(
                  secondary: Icon(
                    Icons.dark_mode,
                    color: widget.voiceHomeEntry ? _accent : Colors.black,
                    size: 22,
                  ),
                  title: Text(
                    'Chế độ tối',
                    style: TextStyle(
                      color: _bodyColor,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  value: themeProvider.isDarkMode,
                  onChanged: (_) => themeProvider.toggleTheme(),
                  activeColor: widget.voiceHomeEntry ? _accent : Colors.black,
                  inactiveTrackColor:
                      widget.voiceHomeEntry ? _line : const Color(0xFFE0E0E0),
                ),
          ),
        ),
      ],
    );
  }

  Widget _buildXiaozhiConfigTab() {
    return Consumer<ConfigProvider>(
      builder: (context, configProvider, child) {
        final xiaozhiConfigs = configProvider.xiaozhiConfigs;

        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildCard(
                title: 'Xiaozhi',
                subtitle: 'Nhận mã kích hoạt từ máy chủ qua OTA.',
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed:
                        configProvider.loadFailed
                            ? null
                            : () => Navigator.of(context).push<void>(
                              MaterialPageRoute<void>(
                                builder: (_) => const XiaozhiOtaScreen(),
                              ),
                            ),
                    icon: const Icon(Icons.link),
                    label: const Text('Kích hoạt qua OTA'),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _buildCard(
                title: 'Cấu hình Xiaozhi',
                subtitle: 'Quản lý cấu hình dịch vụ giọng nói Xiaozhi',
                actionButton: ElevatedButton.icon(
                  onPressed: _showAddXiaozhiConfigDialog,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text(
                    'Thêm dịch vụ',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor:
                        widget.voiceHomeEntry
                            ? _accent
                            : const Color(0xFF222222),
                    foregroundColor:
                        widget.voiceHomeEntry ? _navy : Colors.white,
                    iconColor: widget.voiceHomeEntry ? _navy : Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                    elevation: 0,
                    minimumSize: Size(100, widget.voiceHomeEntry ? 48 : 36),
                  ),
                ),
                child: Column(
                  children: [
                    if (xiaozhiConfigs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Center(
                          child: Text(
                            'Chưa có dịch vụ Xiaozhi. Bấm nút thêm ở góc trên bên phải.',
                            style: TextStyle(color: _secondaryColor),
                          ),
                        ),
                      )
                    else
                      ...xiaozhiConfigs.map(
                        (config) => _buildXiaozhiConfigCard(config),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showXiaozhiConnectionCheck(XiaozhiConfig config) async {
    if (_checkDialogOpen) return;
    final profiles = context.read<ConfigProvider>();
    if (profiles.loadFailed ||
        !profiles.xiaozhiConfigs.any((profile) => identical(profile, config))) {
      return;
    }
    _checkDialogOpen = true;
    try {
      final check =
          widget.createConnectionCheck?.call() ?? XiaozhiConnectionCheck();
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder:
            (_) => XiaozhiConnectionCheckDialog(
              profile: config,
              profiles: profiles,
              check: check,
            ),
      );
    } finally {
      _checkDialogOpen = false;
    }
  }

  Widget _buildXiaozhiConfigCard(XiaozhiConfig config) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      decoration: BoxDecoration(
        color: _panelColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: widget.voiceHomeEntry ? _line : Colors.grey.shade100,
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
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.purple.withOpacity(0.3),
                        blurRadius: 8,
                        spreadRadius: 0,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: CircleAvatar(
                    radius: 24,
                    backgroundColor: Colors.purple.shade400,
                    child: const Icon(Icons.mic, color: Colors.white, size: 26),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        config.name,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: _bodyColor,
                          fontSize: 16,
                        ),
                      ),
                      Text(
                        config.websocketUrl,
                        style: TextStyle(color: _secondaryColor, fontSize: 14),
                      ),
                    ],
                  ),
                ),
                Container(
                  margin: const EdgeInsets.only(left: 4),
                  decoration: BoxDecoration(
                    color: _panelColor,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.05),
                        blurRadius: 2,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  child: IconButton(
                    icon: Icon(
                      Icons.edit_outlined,
                      color: _secondaryColor,
                      size: 22,
                    ),
                    tooltip:
                        config.otaEndpoint == null
                            ? 'Chỉnh sửa hồ sơ'
                            : 'Làm mới hồ sơ từ Kích hoạt qua OTA',
                    onPressed:
                        config.otaEndpoint == null
                            ? () => _showEditXiaozhiConfigDialog(config)
                            : null,
                    padding: const EdgeInsets.all(8),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  decoration: BoxDecoration(
                    color: _panelColor,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.05),
                        blurRadius: 2,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  child: IconButton(
                    icon: const Icon(
                      Icons.delete_outline,
                      color: Colors.red,
                      size: 22,
                    ),
                    tooltip: 'Xóa hồ sơ',
                    onPressed: () => _showDeleteXiaozhiConfigDialog(config),
                    padding: const EdgeInsets.all(8),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Địa chỉ MAC:',
                        style: TextStyle(color: _secondaryColor, fontSize: 14),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        config.macAddress.isEmpty
                            ? 'Chưa thiết lập'
                            : config.macAddress,
                        style: TextStyle(fontSize: 14, color: _bodyColor),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Token:',
                        style: TextStyle(color: _secondaryColor, fontSize: 14),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        config.token.isEmpty ? 'Chưa thiết lập' : '••••••••',
                        style: TextStyle(fontSize: 14, color: _bodyColor),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style:
                  widget.voiceHomeEntry
                      ? OutlinedButton.styleFrom(
                        foregroundColor: _accent,
                        minimumSize: const Size(48, 48),
                      )
                      : null,
              onPressed: () => _showXiaozhiConnectionCheck(config),
              icon: const Icon(Icons.network_check),
              label: const Text('Ki\u1ec3m tra k\u1ebft n\u1ed1i'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard({
    required String title,
    required String subtitle,
    required Widget child,
    Widget? actionButton,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      decoration: BoxDecoration(
        color: _panelColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 6,
            spreadRadius: 0,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: _bodyColor,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 14, color: _secondaryColor),
                ),
                if (actionButton != null) ...[
                  const SizedBox(height: 12),
                  Align(alignment: Alignment.centerRight, child: actionButton),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Divider(
            height: 1,
            color: widget.voiceHomeEntry ? _line : const Color(0xFFEEEEEE),
          ),
          child,
        ],
      ),
    );
  }

  void _showAddXiaozhiConfigDialog() {
    final nameController = TextEditingController();
    final websocketUrlController = TextEditingController();
    final tokenController = TextEditingController();
    final macAddressController = TextEditingController();

    final colors = Theme.of(context).colorScheme;
    final surface = widget.voiceHomeEntry ? _navy : colors.surface;
    final fieldSurface =
        widget.voiceHomeEntry ? _panel : colors.surfaceContainerHighest;
    final ink = widget.voiceHomeEntry ? _ink : colors.onSurface;
    final muted = widget.voiceHomeEntry ? _soft : colors.onSurfaceVariant;
    final line = widget.voiceHomeEntry ? _line : colors.outline;
    final action = widget.voiceHomeEntry ? _accent : colors.primary;
    final onAction = widget.voiceHomeEntry ? _navy : colors.onPrimary;

    showDialog(
      context: context,
      builder:
          (context) => Dialog(
            key: const ValueKey('xiaozhi-manual-add-dialog'),
            backgroundColor: surface,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            elevation: 8,
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    blurRadius: 12,
                    spreadRadius: 0,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Thêm dịch vụ Xiaozhi',
                            style: TextStyle(
                              color: ink,
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Container(
                          decoration: BoxDecoration(
                            color: fieldSurface,
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.05),
                                blurRadius: 2,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: IconButton(
                            icon: Icon(Icons.close, color: ink, size: 22),
                            onPressed: () => Navigator.pop(context),
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Thêm cấu hình dịch vụ giọng nói Xiaozhi mới',
                      style: TextStyle(color: muted, fontSize: 14),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'Tên dịch vụ',
                      style: TextStyle(
                        color: ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: fieldSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: line),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.03),
                            blurRadius: 4,
                            spreadRadius: 0,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: TextField(
                        style: TextStyle(color: ink),
                        controller: nameController,
                        decoration: InputDecoration(
                          hintText: 'Ví dụ: Xiaozhi gia đình',
                          hintStyle: TextStyle(color: muted),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Địa chỉ WebSocket',
                      style: TextStyle(
                        color: ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: fieldSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: line),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.03),
                            blurRadius: 4,
                            spreadRadius: 0,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: TextField(
                        style: TextStyle(color: ink),
                        controller: websocketUrlController,
                        decoration: InputDecoration(
                          hintText: 'Ví dụ: wss://example.com',
                          hintStyle: TextStyle(color: muted),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Địa chỉ MAC (tùy chọn)',
                      style: TextStyle(
                        color: ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: fieldSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: line),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.03),
                            blurRadius: 4,
                            spreadRadius: 0,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: TextField(
                        style: TextStyle(color: ink),
                        enabled: true,
                        controller: macAddressController,
                        decoration: InputDecoration(
                          hintText: 'Để trống để tự động tạo',
                          hintStyle: TextStyle(color: muted),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Để trống để tự tạo từ ID thiết bị',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Token xác thực',
                      style: TextStyle(
                        color: ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: fieldSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: line),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.03),
                            blurRadius: 4,
                            spreadRadius: 0,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: TextField(
                        style: TextStyle(color: ink),
                        controller: tokenController,
                        obscureText: true,
                        enableSuggestions: false,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton(
                      onPressed: () async {
                        final name = nameController.text.trim();
                        final websocketUrl = websocketUrlController.text.trim();
                        final macAddress = macAddressController.text.trim();
                        final token = tokenController.text.trim();

                        if (name.isEmpty || websocketUrl.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: const Text(
                                'Vui lòng điền đủ các mục bắt buộc',
                              ),
                              backgroundColor: Colors.red.shade600,
                              behavior: SnackBarBehavior.floating,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              margin: const EdgeInsets.all(10),
                            ),
                          );
                          return;
                        }

                        try {
                          await context.read<ConfigProvider>().addXiaozhiConfig(
                            name,
                            websocketUrl,
                            token: token,
                            customMacAddress:
                                macAddress.isNotEmpty ? macAddress : null,
                          );
                        } catch (_) {
                          if (context.mounted)
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Không thể lưu hồ sơ an toàn.'),
                              ),
                            );
                          return;
                        }
                        if (!context.mounted) return;
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: const Text('Đã thêm dịch vụ Xiaozhi'),
                            backgroundColor: Colors.green.shade600,
                            behavior: SnackBarBehavior.floating,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            margin: const EdgeInsets.all(10),
                          ),
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: action,
                        foregroundColor: onAction,
                        elevation: 4,
                        shadowColor: Colors.black.withOpacity(0.3),
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Thêm',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: ink,
                        side: BorderSide(color: line),
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Hủy',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
    );
  }

  void _showEditXiaozhiConfigDialog(XiaozhiConfig config) {
    final nameController = TextEditingController(text: config.name);
    final websocketUrlController = TextEditingController(
      text: config.websocketUrl,
    );
    final macAddressController = TextEditingController(text: config.macAddress);
    final tokenController = TextEditingController(text: config.token);

    final colors = Theme.of(context).colorScheme;
    final surface = widget.voiceHomeEntry ? _navy : colors.surface;
    final fieldSurface =
        widget.voiceHomeEntry ? _panel : colors.surfaceContainerHighest;
    final ink = widget.voiceHomeEntry ? _ink : colors.onSurface;
    final muted = widget.voiceHomeEntry ? _soft : colors.onSurfaceVariant;
    final line = widget.voiceHomeEntry ? _line : colors.outline;
    final action = widget.voiceHomeEntry ? _accent : colors.primary;
    final onAction = widget.voiceHomeEntry ? _navy : colors.onPrimary;

    showDialog(
      context: context,
      builder:
          (context) => Dialog(
            backgroundColor: surface,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            elevation: 8,
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    blurRadius: 12,
                    spreadRadius: 0,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Sửa dịch vụ Xiaozhi',
                            style: TextStyle(
                              color: ink,
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Đóng',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          icon: Icon(Icons.close, color: ink),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Chỉnh sửa cấu hình dịch vụ giọng nói Xiaozhi',
                      style: TextStyle(color: muted, fontSize: 14),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'Tên dịch vụ',
                      style: TextStyle(
                        color: ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: fieldSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: line),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.03),
                            blurRadius: 4,
                            spreadRadius: 0,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: TextField(
                        controller: nameController,
                        style: TextStyle(color: ink),
                        cursorColor: action,
                        decoration: InputDecoration(
                          hintText: 'Ví dụ: Xiaozhi gia đình',
                          hintStyle: TextStyle(color: muted),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          filled: false,
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Địa chỉ WebSocket',
                      style: TextStyle(
                        color: ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: fieldSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: line),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.03),
                            blurRadius: 4,
                            spreadRadius: 0,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: TextField(
                        controller: websocketUrlController,
                        style: TextStyle(color: ink),
                        cursorColor: action,
                        decoration: InputDecoration(
                          hintText: 'Ví dụ: wss://example.com',
                          hintStyle: TextStyle(color: muted),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          filled: false,
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Địa chỉ MAC',
                      style: TextStyle(
                        color: ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: fieldSurface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: line),
                      ),
                      child: TextField(
                        controller: macAddressController,
                        style: TextStyle(color: ink),
                        cursorColor: action,
                        enabled: true,
                        decoration: InputDecoration(
                          hintText: 'Để trống để tự động tạo',
                          hintStyle: TextStyle(color: muted),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          filled: false,
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Để trống để tự tạo từ ID thiết bị',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Token xác thực',
                      style: TextStyle(
                        color: ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: fieldSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: line),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.03),
                            blurRadius: 4,
                            spreadRadius: 0,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: TextField(
                        controller: tokenController,
                        style: TextStyle(color: ink),
                        cursorColor: action,
                        obscureText: true,
                        enableSuggestions: false,
                        autocorrect: false,
                        decoration: InputDecoration(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          filled: false,
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton(
                      onPressed: () async {
                        final name = nameController.text.trim();
                        final websocketUrl = websocketUrlController.text.trim();
                        final macAddress = macAddressController.text.trim();
                        final token = tokenController.text.trim();

                        if (name.isEmpty || websocketUrl.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: const Text(
                                'Vui lòng điền đủ các mục bắt buộc',
                              ),
                              backgroundColor: Colors.red.shade600,
                              behavior: SnackBarBehavior.floating,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              margin: const EdgeInsets.all(10),
                            ),
                          );
                          return;
                        }

                        final updatedConfig = config.copyWith(
                          name: name,
                          websocketUrl: websocketUrl,
                          macAddress:
                              macAddress.isNotEmpty
                                  ? macAddress
                                  : config.macAddress,
                          token: token,
                        );

                        try {
                          await context
                              .read<ConfigProvider>()
                              .updateXiaozhiConfig(updatedConfig);
                        } catch (_) {
                          if (context.mounted)
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Không thể lưu hồ sơ an toàn.'),
                              ),
                            );
                          return;
                        }
                        if (!context.mounted) return;
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: const Text('Đã cập nhật dịch vụ Xiaozhi'),
                            backgroundColor: Colors.green.shade600,
                            behavior: SnackBarBehavior.floating,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            margin: const EdgeInsets.all(10),
                          ),
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: action,
                        foregroundColor: onAction,
                        elevation: 4,
                        shadowColor: Colors.black.withOpacity(0.3),
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Lưu',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: action,
                        side: BorderSide(color: line),
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Hủy',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
    );
  }

  Future<void> _showDeleteXiaozhiConfigDialog(XiaozhiConfig config) async {
    final profiles = context.read<ConfigProvider>();
    final colors = Theme.of(context).colorScheme;
    final surface = widget.voiceHomeEntry ? _navy : colors.surface;
    final ink = widget.voiceHomeEntry ? _ink : colors.onSurface;
    final danger =
        widget.voiceHomeEntry ? const Color(0xffffb0a1) : colors.error;
    final onDanger = widget.voiceHomeEntry ? _navy : colors.onError;
    var deleting = false;
    String? error;
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, setDialogState) => PopScope(
                  canPop: !deleting,
                  child: AlertDialog(
                    backgroundColor: surface,
                    surfaceTintColor: Colors.transparent,
                    scrollable: true,
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Xóa dịch vụ Xiaozhi',
                            style: TextStyle(color: ink),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Đóng',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          icon: Icon(Icons.close, color: deleting ? null : ink),
                          onPressed:
                              deleting ? null : () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Xóa ${config.name}?',
                          style: TextStyle(color: ink),
                        ),
                        if (error case final message?) ...[
                          const SizedBox(height: 12),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              message,
                              style: TextStyle(color: danger),
                            ),
                          ),
                        ],
                        if (deleting) ...[
                          const SizedBox(height: 12),
                          const LinearProgressIndicator(),
                          const SizedBox(height: 8),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              'Đang xóa hồ sơ…',
                              style: TextStyle(color: ink),
                            ),
                          ),
                        ],
                      ],
                    ),
                    actions: [
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          foregroundColor: ink,
                        ),
                        onPressed:
                            deleting ? null : () => Navigator.pop(context),
                        child: const Text('Hủy'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          backgroundColor: danger,
                          foregroundColor: onDanger,
                        ),
                        onPressed:
                            deleting
                                ? null
                                : () async {
                                  // Guard repeated callbacks before the disabled state repaints.
                                  if (deleting) return;
                                  setDialogState(() {
                                    deleting = true;
                                    error = null;
                                  });
                                  try {
                                    await profiles.deleteXiaozhiConfig(
                                      config.id,
                                      expected: config,
                                    );
                                  } catch (failure) {
                                    if (!context.mounted) return;
                                    setDialogState(() {
                                      deleting = false;
                                      error =
                                          failure is XiaozhiProfileChanged
                                              ? 'Hồ sơ đã thay đổi. Đóng cửa sổ và chọn lại hồ sơ cần xóa.'
                                              : 'Không thể xóa hồ sơ an toàn. Hãy thử lại.';
                                    });
                                    return;
                                  }
                                  if (context.mounted)
                                    Navigator.of(context).pop(true);
                                },
                        child: const Text('Xóa'),
                      ),
                    ],
                  ),
                ),
          ),
    );
    if (!mounted || deleted != true) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Đã xóa dịch vụ Xiaozhi')));
  }
}
