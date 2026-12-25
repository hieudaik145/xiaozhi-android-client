import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/screens/settings_screen.dart';
import 'package:ai_assistant/utils/app_theme.dart';
import 'package:ai_assistant/services/credential_store.dart';

const out = String.fromEnvironment('ROBOTAI_SETTINGS_EVIDENCE_DIR');
const font = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_FONT');
const icons = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_ICONS');
bool get capture => out.isNotEmpty && font.isNotEmpty && icons.isNotEmpty;

class Memory implements CredentialStore {
  Completer<void>? gate;
  int deletes = 0;
  @override
  Future<String?> read(String k) async => null;
  @override
  Future<void> write(String k, String v) async {}
  @override
  Future<void> delete(String k) async {
    deletes++;
    await gate?.future;
  }
}

double ratio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

Future<GlobalKey> mount(
  WidgetTester t, {
  bool dark = true,
  bool profile = true,
  Memory? credentials,
  Widget? home,
  double scale = 1,
  Size size = const Size(390, 844),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({
    'isDarkMode': dark,
    if (profile)
      'xiaozhiConfigs': [
        jsonEncode({
          'id': 'audit-fixture',
          'name': 'Hồ sơ thử nghiệm',
          'websocketUrl': 'wss://synthetic.invalid/',
          'macAddress': '02:00:00:00:00:01',
        }),
      ],
  });
  if (capture)
    await t.runAsync(() async {
      for (final item in [('AuditFont', font), ('MaterialIcons', icons)]) {
        final loader = FontLoader(item.$1);
        loader.addFont(File(item.$2).readAsBytes().then(ByteData.sublistView));
        await loader.load();
      }
      await Directory(out).create(recursive: true);
    });
  final configs = ConfigProvider(credentials: credentials ?? Memory());
  await configs.initialized;
  final conversations = ConversationProvider();
  await conversations.initialized;
  final theme = ThemeProvider();
  addTearDown(configs.dispose);
  addTearDown(conversations.dispose);
  addTearDown(theme.dispose);
  final base = dark ? AppTheme.darkTheme : AppTheme.lightTheme;
  final key = GlobalKey();
  await t.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: configs),
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider.value(value: conversations),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: base.copyWith(
            textTheme: base.textTheme.apply(
              fontFamily: capture ? 'AuditFont' : null,
            ),
            primaryTextTheme: base.primaryTextTheme.apply(
              fontFamily: 'AuditFont',
            ),
            appBarTheme: base.appBarTheme.copyWith(
              titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(
                fontFamily: 'AuditFont',
              ),
            ),
          ),
          builder:
              (c, w) => MediaQuery(
                data: MediaQuery.of(c).copyWith(
                  disableAnimations: true,
                  textScaler: TextScaler.linear(scale),
                ),
                child: w!,
              ),
          home:
              home ??
              const SettingsScreen(openXiaozhi: true, voiceHomeEntry: true),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
  return key;
}

Future<void> shot(WidgetTester t, GlobalKey k, String name) async {
  if (!capture) return;
  await t.pump();
  final b = k.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final im = await b.toImage(pixelRatio: 1);
    final bd = (await im.toByteData(format: ui.ImageByteFormat.png))!;
    await File(out + '/' + name + '.png').writeAsBytes(bd.buffer.asUint8List());
    im.dispose();
  });
}

Color textColor(WidgetTester t, Finder f) =>
    t.renderObject<RenderParagraph>(f).text.style!.color!;
Future<void> openDialog(WidgetTester t, String name) async {
  if (find.byType(XiaozhiProfileDetailScreen).evaluate().isEmpty) {
    await t.tap(find.text('Hồ sơ thử nghiệm'));
    await t.pumpAndSettle();
  }
  final button = find.text(name);
  if (button.evaluate().isEmpty)
    await t.scrollUntilVisible(
      button,
      180,
      scrollable:
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
    );
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  expect(button.hitTestable(), findsOneWidget);
  await t.tap(button);
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'permission platform failures are visible and retryable without starting mic',
    (t) async {
      const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
      var fail = true, requests = 0;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'requestPermissions') {
          requests++;
          if (fail) throw PlatformException(code: 'fixture');
          return <int, int>{7: 1, 17: 1};
        }
        return fail ? 0 : 1;
      });
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await mount(t, home: const RobotPermissionsScreen());
      await t.tap(find.text('Microphone'));
      await t.pumpAndSettle();
      expect(requests, 1);
      expect(
        find.text('Không đổi được quyền. Thử lại hoặc mở Cài đặt Android.'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
      fail = false;
      await t.tap(find.text('Microphone'));
      await t.pumpAndSettle();
      expect(requests, 2);
      expect(find.text('Đã cho phép'), findsNWidgets(2));
      expect(find.text('Chưa kiểm tra được quyền'), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Shared empty Settings contrast is readable under Light', (
    t,
  ) async {
    final k = await mount(t, dark: false, profile: false);
    final f = find.text('Chưa có hồ sơ');
    final c = Theme.of(t.element(f)).colorScheme;
    expect(ratio(textColor(t, f), c.surface), greaterThanOrEqualTo(4.5));
    await shot(t, k, '01-default-light-empty-settings');
    await t.pumpWidget(const SizedBox());
  });
  for (final dark in [true, false]) {
    testWidgets(
      'Fullscreen edit fields, secret masking and Back accessible dark=$dark',
      (t) async {
        final k = await mount(t, dark: dark);
        await openDialog(t, 'Chỉnh sửa hồ sơ');
        expect(find.byType(Dialog), findsNothing);
        expect(find.byType(XiaozhiProfileFormScreen), findsOneWidget);
        final theme = Theme.of(
              t.element(find.byType(XiaozhiProfileFormScreen)),
            ),
            c = theme.colorScheme;
        expect(ratio(c.onSurface, c.surface), greaterThanOrEqualTo(4.5));
        expect(ratio(c.onSurfaceVariant, c.surface), greaterThanOrEqualTo(4.5));
        expect(find.byType(TextFormField), findsNWidgets(5));
        expect(
          t.widget<TextField>(find.byType(TextField).last).obscureText,
          true,
        );
        for (final label in [
          'Tên hồ sơ',
          'WebSocket URL',
          'Device ID (MAC)',
          'Client ID',
          'Token (nếu yêu cầu)',
        ]) {
          await t.ensureVisible(find.text(label));
          expect(find.text(label), findsWidgets);
        }
        final back = find.byTooltip('Quay lại');
        expect(t.getSize(back).shortestSide, greaterThanOrEqualTo(48));
        if (dark) await shot(t, k, '02-dark-edit-profile');
        await t.tap(back);
        await t.pumpAndSettle();
        expect(find.byType(XiaozhiProfileFormScreen), findsNothing);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'Fullscreen delete waits, blocks repeated actions and Back; failure retries',
    (t) async {
      final store = Memory()..gate = Completer<void>();
      final k = await mount(t, credentials: store);
      await openDialog(t, 'Xóa hồ sơ');
      final page = find.byType(RobotDeleteScreen);
      expect(page, findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await shot(t, k, '03-dark-delete-profile');
      final start =
          t
              .widget<FilledButton>(find.widgetWithText(FilledButton, 'Xóa'))
              .onPressed!;
      start();
      start();
      await t.pump();
      expect(store.deletes, 1);
      expect(find.text('Đang xóa…'), findsOneWidget);
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(
        t
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Quay lại',
              ),
            )
            .onPressed,
        isNull,
      );
      expect(
        t
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Giữ lại'),
            )
            .onPressed,
        isNull,
      );
      await t.binding.handlePopRoute();
      await t.pump();
      expect(page, findsOneWidget);
      await shot(t, k, '04-pending-delete');
      store.gate!.completeError(StateError('test disk failure'));
      await t.pumpAndSettle();
      expect(find.text('Chưa xóa được'), findsOneWidget);
      expect(page, findsOneWidget);
      await shot(t, k, '05-delete-failure');
      store.gate = null;
      await t.tap(find.text('Thử xóa lại'));
      await t.pumpAndSettle();
      expect(store.deletes, 2);
      expect(page, findsNothing);
      expect(find.text('Hồ sơ thử nghiệm'), findsNothing);
      expect(find.text('Chưa có hồ sơ'), findsOneWidget);
      await shot(t, k, '06-delete-success');
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('320dp 200 percent keeps edit and delete controls reachable', (
    t,
  ) async {
    await mount(t, scale: 2, size: const Size(320, 720));
    await openDialog(t, 'Chỉnh sửa hồ sơ');
    expect(find.text('Lưu hồ sơ').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await openDialog(t, 'Xóa hồ sơ');
    expect(find.text('Xóa').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
