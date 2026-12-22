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
  final button = find.byTooltip(name);
  await t.ensureVisible(button);
  await t.tap(button);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Signal empty Settings contrast is readable under Light', (
    t,
  ) async {
    final k = await mount(t, dark: false, profile: false);
    final f = find.text(
      'Chưa có dịch vụ Xiaozhi. Bấm nút thêm ở góc trên bên phải.',
    );
    expect(
      ratio(textColor(t, f), const Color(0xff142339)),
      greaterThanOrEqualTo(4.5),
    );
    await shot(t, k, '01-default-light-empty-settings');
    await t.pumpWidget(const SizedBox());
  });
  for (final signal in [true, false]) {
    testWidgets('Edit fields and close stay accessible, Signal=$signal', (
      t,
    ) async {
      final k = await mount(
        t,
        home: SettingsScreen(openXiaozhi: true, voiceHomeEntry: signal),
        dark: signal,
      );
      await openDialog(t, 'Chỉnh sửa hồ sơ');
      final dialog = t.widget<Dialog>(find.byType(Dialog));
      final surface = dialog.backgroundColor!;
      for (final label in [
        'Sửa dịch vụ Xiaozhi',
        'Tên dịch vụ',
        'Địa chỉ WebSocket',
        'Địa chỉ MAC',
        'Token xác thực',
      ]) {
        expect(
          ratio(textColor(t, find.text(label)), surface),
          greaterThanOrEqualTo(4.5),
        );
      }
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(4));
      for (var i = 0; i < 4; i++) {
        final input = t.widget<TextField>(fields.at(i));
        final wrapper = t.widget<Container>(
          find
              .ancestor(of: fields.at(i), matching: find.byType(Container))
              .first,
        );
        final surface = (wrapper.decoration! as BoxDecoration).color!;
        expect(input.decoration!.filled, false);
        expect(ratio(input.style!.color!, surface), greaterThanOrEqualTo(4.5));
        final hint = input.decoration!.hintStyle?.color;
        if (hint != null)
          expect(ratio(hint, surface), greaterThanOrEqualTo(4.5));
      }
      final close = find.byTooltip('Đóng');
      expect(close, findsOneWidget);
      expect(t.getSize(close).shortestSide, greaterThanOrEqualTo(48));
      if (signal) await shot(t, k, '02-dark-edit-profile');
      await t.tap(close);
      await t.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
    'Dark delete readable and waits; rollback failure retries then succeeds',
    (t) async {
      final store = Memory()..gate = Completer<void>();
      final k = await mount(t, credentials: store);
      await openDialog(t, 'Xóa hồ sơ');
      final dialog = find.byType(AlertDialog);
      final surface = t.widget<AlertDialog>(dialog).backgroundColor!;
      expect(
        ratio(textColor(t, find.text('Xóa Hồ sơ thử nghiệm?')), surface),
        greaterThanOrEqualTo(4.5),
      );
      final close = find.byTooltip('Đóng');
      expect(close, findsOneWidget);
      expect(t.getSize(close).shortestSide, greaterThanOrEqualTo(48));
      await shot(t, k, '03-dark-delete-profile');
      final delete = find.widgetWithText(FilledButton, 'Xóa');
      final start = t.widget<FilledButton>(delete).onPressed!;
      start();
      start();
      await t.pump();
      expect(store.deletes, 1);
      expect(find.text('Đang xóa hồ sơ…'), findsOneWidget);
      expect(find.text('Đã xóa dịch vụ Xiaozhi'), findsNothing);
      expect(t.widget<FilledButton>(delete).onPressed, isNull);
      expect(
        t
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.close))
            .onPressed,
        isNull,
      );
      expect(
        t.widget<TextButton>(find.widgetWithText(TextButton, 'Hủy')).onPressed,
        isNull,
      );
      await t.binding.handlePopRoute();
      await t.pump();
      expect(dialog, findsOneWidget);
      await shot(t, k, '04-pending-delete');
      store.gate!.completeError(StateError('test disk failure'));
      await t.pumpAndSettle();
      expect(
        find.text('Không thể xóa hồ sơ an toàn. Hãy thử lại.'),
        findsOneWidget,
      );
      expect(find.text('Đã xóa dịch vụ Xiaozhi'), findsNothing);
      await shot(t, k, '05-delete-failure');
      store.gate = null;
      await t.tap(delete);
      await t.pumpAndSettle();
      expect(store.deletes, 2);
      expect(dialog, findsNothing);
      expect(find.text('Hồ sơ thử nghiệm'), findsNothing);
      expect(find.text('Đã xóa dịch vụ Xiaozhi'), findsOneWidget);
      await shot(t, k, '06-delete-success');
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('320dp and 200 percent keep edit and delete controls reachable', (
    t,
  ) async {
    await mount(t, scale: 2, size: const Size(320, 720));
    await openDialog(t, 'Chỉnh sửa hồ sơ');
    await t.ensureVisible(find.text('Lưu'));
    await t.pumpAndSettle();
    expect(find.text('Lưu').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await openDialog(t, 'Xóa hồ sơ');
    expect(find.text('Xóa').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
