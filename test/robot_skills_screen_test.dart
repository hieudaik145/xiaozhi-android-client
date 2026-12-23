// Genuine production widgets. Fake platform only; no hardware/network calls.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:ai_assistant/screens/robot_skills_screen.dart';
import 'package:ai_assistant/services/robot_skill_controller.dart';
import 'package:ai_assistant/utils/app_theme.dart';
import 'package:ai_assistant/widgets/voice_home_view.dart';
import 'package:ai_assistant/services/voice_home_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _out = String.fromEnvironment('ROBOTAI_SKILLS_EVIDENCE_DIR');
const _font = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_FONT');
const _icons = String.fromEnvironment('ROBOTAI_HOME_EVIDENCE_ICONS');
const _permission = MethodChannel('flutter.baseflow.com/permissions/methods');
const _record = MethodChannel('com.llfbandit.record/messages');

class _Fake implements RobotSkillPlatform {
  final calls = <String>[];
  String file = '';
  Object? speech = {'state': 'no_offline_vi', 'released': true};
  bool saveOk = true;
  bool stopOk = true;
  @override
  Future<Object?> call(String method, [Object? args]) async {
    calls.add(method);
    switch (method) {
      case 'load':
        return file;
      case 'save':
        if (!saveOk) return false;
        file = args as String;
        return true;
      case 'listen':
        return speech;
      case 'battery':
        return 80;
      case 'stepsStart':
        return true;
      case 'stop':
        return stopOk;
      default:
        return true;
    }
  }
}

class _Fixture {
  _Fixture(this.platform, this.controller, this.boundary);
  final _Fake platform;
  final RobotSkillController controller;
  final GlobalKey boundary;
}

Future<_Fixture> mount(
  WidgetTester t, {
  Size size = const Size(390, 844),
  double scale = 1,
  bool evidence = false,
  int permission = 1,
  Widget? home,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  SharedPreferences.setMockInitialValues({});
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_permission, (
    call,
  ) async {
    if (call.method == 'requestPermissions')
      return <int, int>{7: permission, 17: permission, 21: permission};
    return permission;
  });
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _permission,
      null,
    ),
  );
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_record, (
    call,
  ) async {
    switch (call.method) {
      case 'create':
        return null;
      case 'isRecording':
        return false;
      default:
        throw PlatformException(
          code: 'unexpected_record_call',
          message: call.method,
        );
    }
  });
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _record,
      null,
    ),
  );
  final platform = _Fake(), boundary = GlobalKey();
  final controller = RobotSkillController(
    platform: platform,
    now: () => DateTime(2026, 12, 24, 7, 30),
  );
  final base = AppTheme.darkTheme;
  var theme = base;
  if (evidence) {
    await t.runAsync(() async {
      for (final f in [('SkillsFont', _font), ('MaterialIcons', _icons)]) {
        final loader = FontLoader(f.$1);
        loader.addFont(File(f.$2).readAsBytes().then(ByteData.sublistView));
        await loader.load();
      }
      await Directory(_out).create(recursive: true);
    });
    theme = base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'SkillsFont'),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'SkillsFont'),
      appBarTheme: base.appBarTheme.copyWith(
        titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(
          fontFamily: 'SkillsFont',
        ),
      ),
    );
  }
  await t.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        theme: theme,
        debugShowCheckedModeBanner: false,
        locale: const Locale('vi'),
        supportedLocales: const [Locale('vi')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
        home: home ?? RobotSkillsScreen(controller: controller),
      ),
    ),
  );
  await t.pumpAndSettle();
  addTearDown(controller.dispose);
  return _Fixture(platform, controller, boundary);
}

Future<void> visible(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      250,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 50,
    );
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
}

Future<void> tap(WidgetTester t, Finder f) async {
  await visible(t, f);
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> propose(WidgetTester t, String command) async {
  final input = find.byType(TextField);
  await visible(t, input);
  await t.enterText(input, command);
  await tap(t, find.text('Phân tích lệnh'));
}

Future<void> confirm(WidgetTester t) => tap(t, find.text('Thực hiện'));
Future<void> top(WidgetTester t) async {
  final list = find.byType(ListView).first;
  if (list.evaluate().isNotEmpty) {
    await t.drag(list, const Offset(0, 2000));
    await t.pumpAndSettle();
  }
}

Future<void> snap(WidgetTester t, _Fixture f, String name) async {
  await t.pumpAndSettle();
  final boundary =
      f.boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes =
        (await image.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
    image.dispose();
    await File('$_out/$name.png').writeAsBytes(bytes);
  });
}

Future<void> cleanup(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pumpAndSettle();
}

Widget homeTrayFixture(VoidCallback onSkills) {
  var tray = false;
  return StatefulBuilder(
    builder:
        (context, setState) => VoiceHomeView(
          phase: VoiceHomePhase.standby,
          trayVisible: tray,
          caption: null,
          onFaceTap: () => setState(() => tray = !tray),
          onBackgroundTap: () => setState(() => tray = !tray),
          onMessages: () {},
          onSettings: () {},
          onSetup: () {},
          onManualSetup: () {},
          onAuthorizeMicrophone: () {},
          onPrimary: () {},
          onSkills: onSkills,
          reduceMotion: true,
        ),
  );
}

void main() {
  testWidgets(
    'opening is idle, edit clears pending; confirm alone invokes platform',
    (t) async {
      final f = await mount(t);
      expect(f.platform.calls, ['load']);
      await propose(t, 'Pin còn bao nhiêu');
      expect(f.controller.pending, isNotNull);
      expect(f.platform.calls, ['load']);
      final input = find.byType(TextField);
      await visible(t, input);
      await t.enterText(input, 'Đừng tăng âm lượng');
      await t.pumpAndSettle();
      expect(f.controller.pending, isNull);
      await tap(t, find.text('Phân tích lệnh'));
      expect(f.controller.pending, isNull);
      expect(f.platform.calls, ['load']);
      await propose(t, 'Pin còn bao nhiêu');
      await confirm(t);
      expect(f.platform.calls, ['load', 'battery']);
      expect(f.controller.message, contains('80'));
      await cleanup(t);
    },
  );

  testWidgets(
    'offline unavailable is explicit; no automatic network or permission re-open',
    (t) async {
      final f = await mount(t);
      await tap(t, find.text('Nói lệnh offline'));
      expect(f.platform.calls, ['load', 'listen']);
      expect(f.controller.pending, isNull);
      await visible(
        t,
        find.textContaining(
          'Thiết bị chưa xác nhận có bộ nhận tiếng Việt offline',
        ),
      );
      expect(
        find.textContaining('Không chuyển sang nhận giọng online'),
        findsOneWidget,
      );
      await cleanup(t);
    },
  );

  testWidgets('unknown and low confidence recognition never executes', (
    t,
  ) async {
    final f = await mount(t);
    f.platform.speech = {
      'state': 'result',
      'text': 'Chụp ảnh',
      'confidence': 0.4,
      'released': true,
    };
    await tap(t, find.text('Nói lệnh offline'));
    expect(f.controller.pending, isNull);
    expect(f.platform.calls, ['load', 'listen']);
    await cleanup(t);
  });

  testWidgets(
    'catalog and notes are full pages; catalog choice only proposes; deletion confirmed',
    (t) async {
      final f = await mount(t);
      await tap(t, find.text('Danh sách lệnh'));
      expect(find.byType(RobotSkillCatalogScreen), findsOneWidget);
      await tap(t, find.text('Chào hỏi'));
      expect(find.byType(RobotSkillCatalogScreen), findsNothing);
      expect(f.controller.pending, isNotNull);
      expect(f.platform.calls, isNot(contains('save')));
      await propose(t, 'Ghi chú: Sữa Đà Lạt');
      await confirm(t);
      expect(f.controller.notes.single['text'], 'Sữa Đà Lạt');
      await tap(t, find.text('Ghi chú tại máy'));
      expect(find.byType(RobotSkillNotesScreen), findsOneWidget);
      await t.enterText(find.byType(TextField), 'sua da lat');
      await t.pumpAndSettle();
      await tap(t, find.text('Xóa'));
      expect(f.controller.notes.length, 1);
      await tap(t, find.text('Giữ lại'));
      expect(f.controller.notes.length, 1);
      await tap(t, find.text('Xóa'));
      await tap(t, find.text('Xác nhận xóa'));
      expect(f.controller.notes, isEmpty);
      await cleanup(t);
    },
  );

  testWidgets('background stops current session and does not resume capture', (
    t,
  ) async {
    final f = await mount(t);
    await propose(t, 'Chụp ảnh');
    expect(f.controller.pending, isNotNull);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pumpAndSettle();
    expect(f.controller.pending, isNull);
    expect(f.platform.calls, contains('stop'));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(f.platform.calls, isNot(contains('listen')));
    await cleanup(t);
  });

  testWidgets(
    'sensor is explicitly started and stopped; sleep exits only by wake',
    (t) async {
      final f = await mount(t);
      await propose(t, 'Bật đếm bước chân');
      await confirm(t);
      expect(f.platform.calls, contains('stepsStart'));
      expect(f.controller.effect, 'steps');
      await tap(t, find.text('Dừng kỹ năng'));
      expect(f.controller.effect, 'idle');
      await propose(t, 'Nghỉ đi');
      await confirm(t);
      expect(find.text('Robot đang nghỉ • Mic tắt'), findsOneWidget);
      expect(f.controller.sleeping, isTrue);
      await tap(t, find.text('Thức dậy'));
      expect(f.controller.sleeping, isFalse);
      expect(f.platform.calls, isNot(contains('listen')));
      await cleanup(t);
    },
  );

  testWidgets('320dp and 200% text: controls reachable; no overflows', (
    t,
  ) async {
    final f = await mount(t, size: const Size(320, 720), scale: 2);
    await propose(t, 'Hẹn giờ 10 giây');
    await visible(t, find.text('Thực hiện'));
    expect(find.text('Thực hiện').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await tap(t, find.text('Hủy, không thực hiện'));
    await tap(t, find.text('Danh sách lệnh'));
    expect(find.byType(RobotSkillCatalogScreen), findsOneWidget);
    await tap(t, find.text('Chào hỏi'));
    expect(t.takeException(), isNull);
    expect(f.platform.calls, isNot(contains('timer')));
    await cleanup(t);
  });

  testWidgets(
    'render evidence: actual screens with deterministic platform',
    (t) async {
      final f = await mount(t, evidence: true);
      await snap(t, f, '01-idle');
      await propose(t, 'Hẹn giờ 10 giây');
      await visible(t, find.text('Thực hiện'));
      await snap(t, f, '02-confirm');
      await tap(t, find.text('Hủy, không thực hiện'));
      await propose(t, 'Ghi chú: Mai mua sữa');
      await confirm(t);
      await top(t);
      await snap(t, f, '03-note-saved');
      await tap(t, find.text('Danh sách lệnh'));
      await snap(t, f, '04-catalog');
      await tap(t, find.text('Chào hỏi'));
      await tap(t, find.text('Ghi chú tại máy'));
      await snap(t, f, '05-notes');
      await tap(t, find.text('Xóa'));
      await snap(t, f, '06-delete-confirm');
      await tap(t, find.text('Giữ lại'));
      await tap(t, find.byTooltip('Quay lại'));
      await propose(t, 'Trồng cây');
      await confirm(t);
      await top(t);
      await snap(t, f, '07-plant');
      await propose(t, 'Nghỉ đi');
      await confirm(t);
      await snap(t, f, '08-sleep');
      await tap(t, find.text('Thức dậy'));
      await propose(t, 'Đừng chụp ảnh');
      await top(t);
      await snap(t, f, '09-unknown');
      await tap(t, find.text('Nói lệnh offline'));
      await visible(t, find.textContaining('Thiết bị chưa xác nhận'));
      await snap(t, f, '10-no-offline-vi');
      await propose(t, 'Bật đếm bước chân');
      await confirm(t);
      await top(t);
      await snap(t, f, '11-sensor');
      await cleanup(t);
    },
    skip: _out.isEmpty,
  );

  testWidgets('render evidence: 320dp 200% confirmation', (t) async {
    final f = await mount(
      t,
      size: const Size(320, 720),
      scale: 2,
      evidence: true,
    );
    await propose(t, 'Hẹn giờ 10 giây');
    await visible(t, find.text('Thực hiện'));
    await snap(t, f, '12-large-text');
    expect(t.takeException(), isNull);
    await cleanup(t);
  }, skip: _out.isEmpty);
  testWidgets('permanent-denied mic never opens and clears earlier proposal', (
    t,
  ) async {
    final f = await mount(t, permission: 4);
    await propose(t, 'Chụp ảnh');
    expect(f.controller.pending, isNotNull);
    await tap(t, find.text('Nói lệnh offline'));
    expect(f.controller.pending, isNull);
    expect(f.platform.calls, isNot(contains('listen')));
    expect(f.platform.calls, isNot(contains('camera')));
    await visible(t, find.text('Mở Cài đặt Android'));
    expect(find.text('Mở Cài đặt Android').hitTestable(), findsOneWidget);
    await cleanup(t);
  });
  for (final variant in [
    (const Size(390, 844), 1.0),
    (const Size(320, 720), 2.0),
  ]) {
    testWidgets(
      'Home skills tray hidden until tap, reachable at ' +
          variant.$1.width.toString(),
      (t) async {
        var selected = 0;
        await mount(
          t,
          size: variant.$1,
          scale: variant.$2,
          home: homeTrayFixture(() => selected++),
        );
        final skills = find.byKey(const Key('voice-home-skills'));
        expect(skills, findsNothing);
        await tap(t, find.byKey(const Key('voice-home-face')));
        expect(skills, findsOneWidget);
        await visible(t, skills);
        expect(skills.hitTestable(), findsOneWidget);
        expect(t.takeException(), isNull);
        await tap(t, skills);
        expect(selected, 1);
        await cleanup(t);
      },
    );
  }

  testWidgets('render evidence: Home tray skills entry', (t) async {
    final f = await mount(t, evidence: true, home: homeTrayFixture(() {}));
    await tap(t, find.byKey(const Key('voice-home-face')));
    final skills = find.byKey(const Key('voice-home-skills'));
    await visible(t, skills);
    await snap(t, f, '13-home-tray');
    expect(t.takeException(), isNull);
    await cleanup(t);
  }, skip: _out.isEmpty);
  testWidgets(
    'unreleased recognition result never proposes action; explicit safe stop recovers',
    (t) async {
      final f = await mount(t);
      f.platform.speech = {
        'state': 'result',
        'text': 'Chụp ảnh',
        'confidence': 0.99,
        'released': false,
      };
      await tap(t, find.text('Nói lệnh offline'));
      expect(f.controller.pending, isNull);
      expect(f.platform.calls.where((c) => c == 'listen').length, 1);
      expect(f.platform.calls, isNot(contains('camera')));
      await visible(
        t,
        find.textContaining('Chưa xác nhận mic đã dừng an toàn'),
      );
      expect(
        find.textContaining('Không thực thi câu vừa nhận'),
        findsOneWidget,
      );
      // The lease is not released by another listen attempt.
      await tap(t, find.text('Nói lệnh offline'));
      expect(f.platform.calls.where((c) => c == 'listen').length, 1);
      f.platform.stopOk = false;
      await tap(t, find.text('Dừng kỹ năng'));
      await tap(t, find.text('Nói lệnh offline'));
      expect(f.platform.calls.where((c) => c == 'listen').length, 1);
      f.platform.stopOk = true;
      await tap(t, find.text('Dừng kỹ năng'));
      f.platform.speech = {
        'state': 'result',
        'text': 'Chụp ảnh',
        'confidence': 0.99,
        'released': true,
      };
      await tap(t, find.text('Nói lệnh offline'));
      expect(f.controller.pending, isNotNull);
      expect(f.platform.calls.where((c) => c == 'listen').length, 2);
      expect(f.platform.calls, isNot(contains('camera')));
      await cleanup(t);
    },
  );
}
