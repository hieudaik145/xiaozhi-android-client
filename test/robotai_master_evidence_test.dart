// Actual production widgets with deterministic offline services. Never contacts
// a server, requests hardware audio, or impersonates native lock-screen proof.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ai_assistant/models/conversation.dart';
import 'package:ai_assistant/models/message.dart';
import 'package:ai_assistant/models/voice_preferences.dart';
import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/screens/home_screen.dart';
import 'package:ai_assistant/screens/chat_screen.dart';
import 'package:ai_assistant/screens/voice_call_screen.dart';
import 'package:ai_assistant/screens/settings_screen.dart';
import 'package:ai_assistant/screens/offline_history_search_screen.dart';
import 'package:ai_assistant/screens/archived_conversation_screen.dart';
import 'package:ai_assistant/screens/xiaozhi_config_selector_screen.dart';
import 'package:ai_assistant/screens/xiaozhi_connection_check_dialog.dart';
import 'package:ai_assistant/screens/xiaozhi_ota_screen.dart';
import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:ai_assistant/services/xiaozhi_service.dart';
import 'package:ai_assistant/services/xiaozhi_connection_check.dart';
import 'package:ai_assistant/services/xiaozhi_ota_service.dart';
import 'package:ai_assistant/utils/app_theme.dart';
import 'package:ai_assistant/widgets/robotai_boot_view.dart';
import 'package:ai_assistant/widgets/voice_home_view.dart';
import 'config_provider_test.dart' show MemoryCredentials;

const _out = String.fromEnvironment('ROBOTAI_MASTER_EVIDENCE_DIR');
const _font = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_FONT');
const _icons = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_ICONS');
const _permission = MethodChannel('flutter.baseflow.com/permissions/methods');

class _Voice extends XiaozhiService {
  _Voice()
    : super(
        websocketUrl: 'wss://fixture.invalid/xiaozhi/',
        macAddress: 'fixture',
        token: '',
      );
  final listeners = <XiaozhiServiceListener>{};
  Completer<void>? startGate, finishGate;
  bool muted = false;
  @override
  bool isRecording = false;
  @override
  bool get isConnected => true;
  @override
  bool get isMuted => muted;
  @override
  void toggleMute() => muted = !muted;
  @override
  void addListener(XiaozhiServiceListener l) => listeners.add(l);
  @override
  void removeListener(XiaozhiServiceListener l) => listeners.remove(l);
  void emit(XiaozhiServiceEventType type, [Object? data]) {
    for (final l in listeners.toList()) {
      l(XiaozhiServiceEvent(type, data));
    }
  }

  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> dispose() async {}
  @override
  Future<void> stopPlayback() async {}
  @override
  Future<void> switchToVoiceCallMode() async {}
  @override
  Future<void> switchToChatMode() async {}
  @override
  Future<void> startListeningCall() async {
    await startGate?.future;
    emit(
      XiaozhiServiceEventType.autoVoicePhase,
      XiaozhiAutoVoicePhase.listening,
    );
  }

  @override
  Future<void> startListening({String mode = 'manual'}) async {
    await startGate?.future;
    isRecording = true;
  }

  @override
  void cancelPendingManualStart() {}
  @override
  Future<void> abortListening() async {
    isRecording = false;
  }

  @override
  Future<bool> finishManualChatCapture() async {
    await finishGate?.future;
    isRecording = false;
    return true;
  }
}

class _Check implements XiaozhiConnectionCheck {
  final done = Completer<XiaozhiCheckOutcome>();
  @override
  Duration get timeout => const Duration(seconds: 8);
  @override
  Future<XiaozhiCheckOutcome> run(XiaozhiConfig p) => done.future;
  @override
  Future<void> cancel() async {}
}

class _Ota extends XiaozhiOtaSession {
  _Ota(this.variant);
  final String variant;
  final done = Completer<XiaozhiOtaEnrollment>();
  @override
  Future<XiaozhiOtaEnrollment> enroll(
    Uri endpoint,
    XiaozhiOtaIdentity identity, {
    required void Function(String) onCode,
  }) async {
    if (variant == 'error')
      throw const XiaozhiOtaException(
        'Chưa thể kết nối. Kiểm tra địa chỉ OTA rồi thử lại.',
      );
    if (variant == 'waiting') {
      onCode('001234');
      return done.future;
    }
    return XiaozhiOtaEnrollment(
      otaEndpoint: endpoint,
      websocket: Uri.parse('wss://fixture.invalid/xiaozhi/'),
      token: 'synthetic-enrollment-token',
      identity: identity,
    );
  }

  @override
  void cancel() {
    if (!done.isCompleted)
      done.completeError(const XiaozhiOtaException('Đã dừng'));
  }
}

const _variants = <String, List<String>>{
  'boot': ['loading'],
  'home': [
    'off',
    'keyword',
    'listening',
    'recognizing',
    'thinking',
    'speaking',
    'follow',
    'error',
    'no-profile',
    'mic-permission',
    'off-controls',
    'keyword-controls',
    'speaking-controls',
  ],
  'permissions': ['request', 'denied', 'permanent'],
  'inbox': ['normal', 'empty', 'deleted'],
  'conversation-actions': ['normal'],
  'chat': [
    'text',
    'ptt',
    'starting',
    'recording',
    'finishing',
    'missing',
    'empty',
  ],
  'call': ['listening', 'thinking', 'speaking', 'off', 'muted', 'error'],
  'search': ['results', 'empty', 'idle'],
  'context': ['normal'],
  'archive': ['normal', 'empty'],
  'settings': ['normal'],
  'voice-settings': [
    'continuous',
    'single',
    'lock-enabled',
    'keyword-disabled',
  ],
  'appearance': ['dark', 'light'],
  'profiles': ['normal', 'empty'],
  'profile-detail': ['selected', 'unselected'],
  'select-profile': ['home', 'chat', 'empty'],
  'ota': ['entry', 'waiting', 'success', 'error'],
  'profile-form': ['add', 'edit', 'invalid'],
  'connection': ['running', 'hello', 'http-error', 'closed', 'timeout'],
  'delete': ['profile', 'conversation', 'failed'],
};
Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.tap(f);
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
}

Future<void> _render(
  WidgetTester t,
  String route,
  String variant, {
  bool light = false,
  Size size = const Size(390, 844),
  double scale = 1,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  final noProfiles =
      (route == 'profiles' || route == 'select-profile') &&
          variant == 'empty' ||
      route == 'chat' && variant == 'missing';
  final empty = variant == 'empty';
  final chat = Conversation(
    id: 'chat',
    title: 'Trợ lý của bạn',
    type: ConversationType.xiaozhi,
    configId: 'profile',
    lastMessageTime: DateTime(2026, 12, 23, 9, 24),
    lastMessage: 'Mình đã lên lịch cho buổi sáng.',
    isPinned: true,
  );
  final archive = chat.copyWith(
    type: ConversationType.dify,
    title: 'Ý tưởng cuối tuần',
  );
  SharedPreferences.setMockInitialValues({
    'isDarkMode': !light,
    if (!noProfiles)
      'xiaozhiConfigs': [
        jsonEncode({
          'id': 'profile',
          'name': 'Trợ lý Xiaozhi',
          'websocketUrl': 'wss://fixture.invalid/xiaozhi/',
          'macAddress': 'fixture',
          'clientId': 'fixture-client',
        }),
      ],
    if (!noProfiles && variant != 'unselected')
      ConfigProvider.voiceHomeProfileKey: 'profile',
    'conversations':
        empty
            ? <String>[]
            : [jsonEncode((route == 'archive' ? archive : chat).toJson())],
    'messages_chat':
        empty
            ? <String>[]
            : [
              for (final m in [
                Message(
                  id: 'm1',
                  conversationId: 'chat',
                  role: MessageRole.user,
                  content: 'Lên lịch công việc sáng mai giúp mình.',
                  timestamp: DateTime(2026, 12, 23, 9, 23),
                  isRead: true,
                ),
                Message(
                  id: 'm2',
                  conversationId: 'chat',
                  role: MessageRole.assistant,
                  content:
                      'Mình đề xuất bắt đầu từ việc quan trọng nhất. Bạn muốn dành bao lâu?',
                  timestamp: DateTime(2026, 12, 23, 9, 24),
                  isRead: true,
                ),
              ])
                jsonEncode(m.toJson()),
            ],
  });
  final configs = ConfigProvider(credentials: MemoryCredentials()),
      chats = ConversationProvider(),
      theme = ThemeProvider(),
      prefs = VoicePreferences();
  await configs.initialized;
  await chats.initialized;
  await prefs.load();
  addTearDown(configs.dispose);
  addTearDown(chats.dispose);
  addTearDown(theme.dispose);
  addTearDown(prefs.dispose);
  if (route == 'voice-settings') {
    await prefs.set('continuous', variant != 'single');
    await prefs.set('lock', variant == 'lock-enabled');
  }
  final voice = _Voice(), check = _Check(), ota = _Ota(variant);
  // Only the waiting branch returns this future; other variants never use it.
  if (route != 'ota' || variant != 'waiting') {
    ota.done.future.catchError(
      (Object _) => XiaozhiOtaEnrollment(
        otaEndpoint: Uri.parse('https://fixture.invalid/ota/'),
        websocket: Uri.parse('wss://fixture.invalid/'),
        token: '',
        identity: const XiaozhiOtaIdentity('fixture', 'fixture'),
      ),
    );
  }
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_permission, (
    call,
  ) async {
    final status =
        route == 'permissions' ? (variant == 'permanent' ? 4 : 0) : 1;
    if (call.method == 'requestPermissions')
      return <int, int>{7: status, 17: status};
    if (call.method == 'openAppSettings') return true;
    return status;
  });
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _permission,
      null,
    ),
  );
  final profile = configs.xiaozhiConfigs.firstOrNull;
  Widget home;
  switch (route) {
    case 'boot':
      home = const RobotAiBootView();
    case 'home':
      final homeVariant = variant.replaceAll('-controls', '');
      final phase = switch (homeVariant) {
        'listening' => VoiceHomePhase.listening,
        'recognizing' => VoiceHomePhase.wakeRecognizing,
        'thinking' => VoiceHomePhase.wakeProcessing,
        'speaking' => VoiceHomePhase.replying,
        'follow' => VoiceHomePhase.awaitingFollowup,
        'error' => VoiceHomePhase.error,
        'no-profile' => VoiceHomePhase.noProfile,
        'mic-permission' => VoiceHomePhase.permissionRequired,
        _ => VoiceHomePhase.standby,
      };
      home = VoiceHomeView(
        phase: phase,
        trayVisible: variant.endsWith('-controls'),
        caption:
            homeVariant == 'speaking'
                ? const XiaozhiVoiceCaption(
                  XiaozhiCaptionSpeaker.assistant,
                  'Mình có thể giúp bạn lên kế hoạch cho hôm nay.',
                )
                : homeVariant == 'thinking'
                ? const XiaozhiVoiceCaption(
                  XiaozhiCaptionSpeaker.user,
                  'Hôm nay mình nên làm gì trước?',
                )
                : null,
        lockWakeStatus: homeVariant == 'keyword' ? 'Đang chờ Hey Robot' : null,
        onPrimary: ['off', 'keyword'].contains(homeVariant) ? () {} : null,
        onArmLockWake: homeVariant == 'off' ? () {} : null,
        onStop: () {},
        onFaceTap: () {},
        onBackgroundTap: () {},
        onMessages: () {},
        onSettings: () {},
        onSetup: () {},
        onManualSetup: () {},
        onAuthorizeMicrophone: () {},
        reduceMotion: true,
      );
    case 'permissions':
      home = const RobotPermissionsScreen();
    case 'inbox' || 'conversation-actions':
      home = const HomeScreen(voiceHomeEntry: true);
    case 'chat':
      if (variant == 'starting') voice.startGate = Completer<void>();
      if (variant == 'finishing') voice.finishGate = Completer<void>();
      home = ChatScreen(
        conversation: chat,
        voiceHomeEntry: true,
        xiaozhiServiceFactory: (_) => voice,
      );
    case 'call':
      home = VoiceCallScreen(conversation: chat, service: voice);
    case 'search' || 'context':
      home = OfflineHistorySearchScreen(
        voiceHomeEntry: true,
        initialQuery:
            variant == 'idle'
                ? ''
                : variant == 'empty'
                ? 'zzzz'
                : 'lich',
      );
    case 'archive':
      home = ArchivedConversationScreen(
        conversation: archive,
        voiceHomeEntry: true,
      );
    case 'settings':
      home = SettingsScreen(voiceHomeEntry: true, voicePreferences: prefs);
    case 'voice-settings':
      if (variant == 'keyword-disabled')
        await prefs.set('keywordEnabled', false);
      home = VoiceSettingsScreen(preferences: prefs);
    case 'appearance':
      home = AppearanceScreen(preferences: prefs);
    case 'profiles':
      home = const XiaozhiProfilesScreen();
    case 'profile-detail':
      home = XiaozhiProfileDetailScreen(profile: profile!);
    case 'select-profile':
      home =
          variant == 'chat'
              ? const XiaozhiConfigSelectorScreen(voiceHomeEntry: true)
              : const HomeProfileSelectionScreen();
    case 'ota':
      home = XiaozhiOtaScreen(
        initialEndpoint: 'https://fixture.invalid/ota/',
        createSession: () => ota,
      );
    case 'profile-form':
      home = XiaozhiProfileFormScreen(
        profile: variant == 'edit' ? profile : null,
      );
    case 'connection':
      home = XiaozhiConnectionCheckDialog(
        profile: profile!,
        profiles: configs,
        check: check,
      );
    case 'delete':
      home = RobotDeleteScreen(
        title:
            variant == 'conversation' ? 'Xóa cuộc trò chuyện?' : 'Xóa hồ sơ?',
        name: 'Trợ lý Xiaozhi',
        message:
            variant == 'conversation'
                ? 'Xóa tin nhắn trên thiết bị. Bạn có thể hoàn tác ngay sau đó.'
                : 'Xóa hồ sơ và token trên thiết bị. Lịch sử trò chuyện cũ vẫn được giữ.',
        delete: () async {
          if (variant == 'failed') throw StateError('Fixture write failure');
        },
      );
    default:
      throw StateError(route);
  }
  if (_out.isNotEmpty) {
    await t.runAsync(() async {
      for (final item in [('MasterFont', _font), ('MaterialIcons', _icons)]) {
        final loader = FontLoader(item.$1);
        loader.addFont(File(item.$2).readAsBytes().then(ByteData.sublistView));
        await loader.load();
      }
      await Directory(_out).create(recursive: true);
    });
  }
  final boundary = GlobalKey();
  final base = light ? AppTheme.lightTheme : AppTheme.darkTheme;
  final evidenceTheme = base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: 'MasterFont'),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'MasterFont'),
    appBarTheme: base.appBarTheme.copyWith(
      titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(
        fontFamily: 'MasterFont',
      ),
      toolbarTextStyle: base.textTheme.bodyMedium?.copyWith(
        fontFamily: 'MasterFont',
      ),
    ),
    snackBarTheme: base.snackBarTheme.copyWith(
      contentTextStyle: base.snackBarTheme.contentTextStyle?.copyWith(
        fontFamily: 'MasterFont',
      ),
    ),
  );
  await t.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: configs),
          ChangeNotifierProvider.value(value: chats),
          ChangeNotifierProvider.value(value: theme),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: _out.isEmpty ? base : evidenceTheme,
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: true,
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
          home: home,
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  await t.pump();
  if (route == 'home' && variant.endsWith('-controls')) {
    expect(find.text('Chạm để nói'), findsOneWidget);
    expect(
      find.byKey(const Key('voice-home-stop')),
      variant == 'off-controls' ? findsNothing : findsOneWidget,
    );
    expect(
      t
          .widget<TextButton>(find.byKey(const Key('voice-home-primary')))
          .onPressed,
      variant == 'speaking-controls' ? isNull : isNotNull,
    );
  }
  if (route == 'conversation-actions' ||
      route == 'inbox' && variant == 'deleted') {
    await _tap(t, find.byTooltip('Quản lý trò chuyện').first);
    if (variant == 'deleted') {
      await _tap(t, find.text('Xóa cuộc trò chuyện'));
      await _tap(t, find.text('Xóa'));
    }
  }
  if (route == 'chat' && variant == 'text')
    await _tap(t, find.byKey(const Key('chat-ptt-keyboard')));
  if (route == 'chat' &&
      ['ptt', 'starting', 'recording', 'finishing'].contains(variant)) {
    if (variant != 'ptt') {
      await _tap(t, find.byKey(const Key('chat-ptt-start')));
      if (variant == 'finishing')
        await _tap(t, find.byKey(const Key('chat-ptt-finish')));
    }
  }
  if (route == 'call') {
    if (variant == 'thinking')
      voice.emit(
        XiaozhiServiceEventType.voiceCaption,
        const XiaozhiVoiceCaption(
          XiaozhiCaptionSpeaker.user,
          'Hôm nay nên bắt đầu từ đâu?',
        ),
      );
    if (variant == 'speaking') {
      voice.emit(
        XiaozhiServiceEventType.autoVoicePhase,
        XiaozhiAutoVoicePhase.playing,
      );
      voice.emit(
        XiaozhiServiceEventType.voiceCaption,
        const XiaozhiVoiceCaption(
          XiaozhiCaptionSpeaker.assistant,
          'Mình đang nghe. Bạn muốn bắt đầu từ đâu?',
        ),
      );
    }
    if (variant == 'error')
      voice.emit(XiaozhiServiceEventType.error, 'Fixture unavailable');
    if (variant == 'muted')
      await _tap(t, find.byKey(const Key('voice-call-mute')));
    if (variant == 'off')
      voice.emit(
        XiaozhiServiceEventType.autoVoicePhase,
        XiaozhiAutoVoicePhase.interrupted,
      );
  }
  if (route == 'context')
    await _tap(t, find.byKey(const ValueKey('history-search-hit-0')));
  if (route == 'ota' && variant != 'entry')
    await _tap(t, find.byKey(const Key('ota-enroll')));
  if (route == 'profile-form' && variant == 'invalid')
    await _tap(t, find.text('Lưu hồ sơ'));
  if (route == 'connection' && variant != 'running') {
    check.done.complete(switch (variant) {
      'hello' => XiaozhiCheckOutcome.verified,
      'http-error' => XiaozhiCheckOutcome.rejected,
      'closed' => XiaozhiCheckOutcome.closedBeforeHello,
      _ => XiaozhiCheckOutcome.timedOut,
    });
  }
  if (route == 'delete' && variant == 'failed') await _tap(t, find.text('Xóa'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
  if (route == 'call') {
    expect(find.text('Gọi thoại'), findsOneWidget);
    for (final label in ['Tắt tiếng', 'Ngắt phản hồi', 'Kết thúc']) {
      final target = find.text(label);
      if (target.evaluate().isNotEmpty) {
        final rect = t.getRect(target);
        expect(
          rect.bottom,
          lessThanOrEqualTo(size.height),
          reason: 'Call control label must not be clipped: $label',
        );
      }
    }
    expect(
      find.byKey(const Key('voice-call-end')).hitTestable(),
      findsOneWidget,
    );
    if (variant == 'thinking') {
      expect(find.text('Đang xử lý câu hỏi'), findsOneWidget);
      expect(find.text('Hôm nay nên bắt đầu từ đâu?'), findsOneWidget);
    }
    if (variant == 'speaking') expect(find.text('ROBOTAI'), findsOneWidget);
    if (variant == 'muted')
      expect(find.text('Không gửi giọng nói'), findsOneWidget);
  }
  if (route == 'profile-detail' && variant == 'selected') {
    expect(find.text('Đang dùng cho robot'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
  }
  if (route == 'ota') {
    expect(
      find.text(switch (variant) {
        'waiting' => 'MÃ KÍCH HOẠT',
        'success' => 'Đã thêm trợ lý',
        'error' => 'Chưa hoàn tất',
        _ => 'Địa chỉ OTA (HTTPS)',
      }),
      findsOneWidget,
    );
    if (variant == 'success')
      expect(find.byKey(const Key('ota-use-home')), findsOneWidget);
  }
  if (route == 'chat' &&
      ['ptt', 'starting', 'recording', 'finishing'].contains(variant)) {
    expect(
      find.text(switch (variant) {
        'starting' => 'Đang mở mic…',
        'recording' => 'Đang thu âm',
        'finishing' => 'Đang kết thúc…',
        _ => 'Giữ để nói',
      }),
      findsOneWidget,
    );
  }
  expect(
    t.takeException(),
    isNull,
    reason: '$route/$variant ${size.width} @ $scale',
  );
  if (_out.isNotEmpty) {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await t.runAsync(() async {
      final image = await render.toImage(pixelRatio: 1.5);
      try {
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File(
          '$_out/$route-$variant-${light ? 'light' : 'dark'}-${size.width.toInt()}-x$scale.png',
        ).writeAsBytes(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
      } finally {
        image.dispose();
      }
    });
  }
  if (route == 'ota' && variant == 'success') {
    await _tap(t, find.byKey(const Key('ota-use-home')));
    expect(configs.selectedVoiceHomeId, isNot('profile'));
    expect(
      configs.xiaozhiConfigs.any(
        (p) =>
            p.id == configs.selectedVoiceHomeId &&
            p.otaEndpoint == 'https://fixture.invalid/ota/',
      ),
      true,
    );
  }
  await t.pumpWidget(const SizedBox());
  if (voice.startGate?.isCompleted == false) voice.startGate!.complete();
  if (voice.finishGate?.isCompleted == false) voice.finishGate!.complete();
  await t.pump();
  // Settle the intentional five-second undo cleanup only after its screenshot.
  if (route == 'inbox' && variant == 'deleted') {
    await t.pump(const Duration(seconds: 6));
    await t.pump();
  }
}

void main() {
  for (final e in _variants.entries) {
    for (final variant in e.value) {
      testWidgets(
        'master ${e.key}/$variant',
        (t) => _render(
          t,
          e.key,
          variant,
          light: e.key == 'appearance' && variant == 'light',
        ),
      );
    }
  }
  for (final route in [
    'inbox',
    'chat',
    'settings',
    'profiles',
    'profile-form',
    'voice-settings',
    'connection',
  ]) {
    final variant = _variants[route]!.first;
    testWidgets(
      'master $route light 320 large text',
      (t) => _render(
        t,
        route,
        variant,
        light: true,
        size: const Size(320, 720),
        scale: 2,
      ),
    );
  }
  testWidgets(
    'master profiles light normal',
    (t) => _render(t, 'profiles', 'normal', light: true),
  );
  testWidgets(
    'master profile-detail light normal',
    (t) => _render(t, 'profile-detail', 'selected', light: true),
  );
  testWidgets(
    'master Call small large text',
    (t) => _render(t, 'call', 'speaking', size: const Size(320, 720), scale: 2),
  );
  testWidgets(
    'master Home keyword controls small large text',
    (t) => _render(
      t,
      'home',
      'keyword-controls',
      size: const Size(320, 720),
      scale: 2,
    ),
  );
  testWidgets(
    'master Home off controls small large text',
    (t) => _render(
      t,
      'home',
      'off-controls',
      size: const Size(320, 720),
      scale: 2,
    ),
  );
  testWidgets(
    'master Home small large text',
    (t) => _render(t, 'home', 'speaking', size: const Size(320, 720), scale: 2),
  );
}
