import 'dart:async';

import 'package:ai_assistant/models/xiaozhi_config.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/screens/settings_screen.dart';
import 'package:ai_assistant/screens/xiaozhi_connection_check_dialog.dart';
import 'package:ai_assistant/services/xiaozhi_connection_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

class _FakeCheck implements XiaozhiConnectionCheck {
  final result = Completer<XiaozhiCheckOutcome>();
  final profiles = <XiaozhiConfig>[];
  int cancellations = 0;

  @override
  Duration get timeout => const Duration(seconds: 8);

  @override
  Future<XiaozhiCheckOutcome> run(XiaozhiConfig profile) {
    profiles.add(profile);
    return result.future;
  }

  @override
  Future<void> cancel() async {
    cancellations++;
  }
}

Future<ConfigProvider> _open(
  WidgetTester tester,
  _FakeCheck check, {
  bool saved = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(360, 760);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final profiles = ConfigProvider(credentials: MemoryCredentials());
  final theme = ThemeProvider();
  await profiles.initialized;
  addTearDown(profiles.dispose);
  addTearDown(theme.dispose);
  if (saved) {
    await profiles.addXiaozhiConfig(
      'Hồ sơ thử nghiệm',
      'wss://not-contacted.invalid/xiaozhi/v1/',
      customMacAddress: 'fixture-device',
      token: 'fixture-only-secret',
    );
  }
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: profiles),
        ChangeNotifierProvider.value(value: theme),
      ],
      child: MaterialApp(
        home: SettingsScreen(
          openXiaozhi: true,
          createConnectionCheck: () => check,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return profiles;
}

final _checkButton = find.text('Kiểm tra kết nối');
const _success =
    'Đã kết nối tới máy chủ Xiaozhi. Chưa kiểm tra ghép thiết bị hoặc phản hồi chat/thoại.';

Future<void> _tapCheck(WidgetTester tester, {bool twice = false}) async {
  if (find.byType(XiaozhiProfileDetailScreen).evaluate().isEmpty) {
    await tester.tap(find.text('Hồ sơ thử nghiệm'));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(_checkButton);
  await tester.pump();
  await tester.tap(_checkButton);
  if (twice) await tester.tap(_checkButton, warnIfMissed: false);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  expect(find.byType(XiaozhiConnectionCheckDialog), findsOneWidget);
}

void main() {
  testWidgets('empty Settings offers no profile check or automatic probe', (
    tester,
  ) async {
    final check = _FakeCheck();
    await _open(tester, check, saved: false);
    expect(_checkButton, findsNothing);
    expect(check.profiles, isEmpty);
  });

  testWidgets(
    'profile button starts one deliberate check; success is only hello',
    (tester) async {
      final check = _FakeCheck();
      final profiles = await _open(tester, check);
      final savedProfile = profiles.xiaozhiConfigs.single;
      expect(check.profiles, isEmpty);
      await _tapCheck(tester, twice: true);
      expect(check.profiles.single, same(savedProfile));
      expect(find.text('Đang kiểm tra kết nối…'), findsOneWidget);
      check.result.complete(XiaozhiCheckOutcome.verified);
      await tester.pumpAndSettle();
      expect(find.text(_success), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(XiaozhiConnectionCheckDialog),
          matching: find.textContaining('fixture-only-secret'),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      expect(profiles.xiaozhiConfigs.single, same(savedProfile));
    },
  );

  testWidgets(
    'busy result explains how to defer without probing automatically',
    (tester) async {
      final check = _FakeCheck();
      await _open(tester, check);
      await _tapCheck(tester);
      check.result.complete(XiaozhiCheckOutcome.busy);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('app đang có kết nối Xiaozhi khác'),
        findsOneWidget,
      );
      expect(find.text(_success), findsNothing);
    },
  );

  for (final (outcome, expected) in [
    (XiaozhiCheckOutcome.rejected, 'Máy chủ từ chối mở kết nối.'),
    (
      XiaozhiCheckOutcome.closedBeforeHello,
      'WebSocket đã mở, nhưng máy chủ đóng kết nối trước khi gửi gói chào Xiaozhi.',
    ),
  ]) {
    testWidgets('shows the correct rejection phase for $outcome', (
      tester,
    ) async {
      final check = _FakeCheck();
      await _open(tester, check);
      await _tapCheck(tester);
      check.result.complete(outcome);
      await tester.pumpAndSettle();

      expect(find.textContaining(expected), findsOneWidget);
      expect(
        find.textContaining(
          outcome == XiaozhiCheckOutcome.rejected
              ? 'WebSocket đã mở, nhưng máy chủ đóng kết nối'
              : 'Máy chủ từ chối mở kết nối.',
        ),
        findsNothing,
      );
      expect(find.textContaining('ghép lại'), findsNothing);
    });
  }

  testWidgets('cancel is signaled once and late success cannot replace it', (
    tester,
  ) async {
    final check = _FakeCheck();
    await _open(tester, check);
    await _tapCheck(tester);
    await tester.tap(find.text('Dừng kiểm tra'));
    await tester.pump();
    expect(check.cancellations, 1);
    check.result.complete(XiaozhiCheckOutcome.verified);
    await tester.pumpAndSettle();
    expect(find.text('Đã dừng kiểm tra.'), findsOneWidget);
    expect(find.text(_success), findsNothing);
    await tester.tap(find.text('Đóng'));
    await tester.pumpAndSettle();
    expect(check.cancellations, 1);
  });

  testWidgets('dismiss calls cancellation and suppresses late completion', (
    tester,
  ) async {
    final check = _FakeCheck();
    await _open(tester, check);
    await _tapCheck(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(check.cancellations, 1);
    expect(find.byType(XiaozhiConnectionCheckDialog), findsNothing);
    check.result.complete(XiaozhiCheckOutcome.verified);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('changed profile cancels check and ignores stale success', (
    tester,
  ) async {
    final check = _FakeCheck();
    final profiles = await _open(tester, check);
    await _tapCheck(tester);
    await profiles.deleteXiaozhiConfig(profiles.xiaozhiConfigs.single.id);
    await tester.pumpAndSettle();
    check.result.complete(XiaozhiCheckOutcome.verified);
    await tester.pump();
    expect(check.cancellations, 1);
    expect(find.textContaining('Hồ sơ đã thay đổi'), findsOneWidget);
    expect(find.text(_success), findsNothing);
  });

  testWidgets('unexpected exception is replaced with safe generic copy', (
    tester,
  ) async {
    final check = _FakeCheck();
    await _open(tester, check);
    await _tapCheck(tester);
    check.result.completeError(StateError('synthetic-hidden-exception'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa thể kết nối'), findsOneWidget);
    expect(find.textContaining('synthetic-hidden-exception'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'background lifecycle cancels without publishing a stale result',
    (tester) async {
      final check = _FakeCheck();
      await _open(tester, check);
      await _tapCheck(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(check.cancellations, 1);
      check.result.complete(XiaozhiCheckOutcome.verified);
      await tester.pump();
      expect(find.text('Đã dừng kiểm tra.'), findsOneWidget);
      expect(find.text(_success), findsNothing);
    },
  );
}
