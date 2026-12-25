import 'dart:io';

import 'package:ai_assistant/main.dart';
import 'package:ai_assistant/providers/config_provider.dart';
import 'package:ai_assistant/providers/conversation_provider.dart';
import 'package:ai_assistant/providers/theme_provider.dart';
import 'package:ai_assistant/screens/home_screen.dart';
import 'package:ai_assistant/screens/voice_home_screen.dart';
import 'package:ai_assistant/utils/app_locale.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_provider_test.dart' show MemoryCredentials;

void main() {
  test('launcher does not replace Flutter lifecycle or force high refresh', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(main, isNot(contains('SystemChannels.lifecycle.setMessageHandler')));
    expect(main, isNot(contains('FlutterDisplayMode.setHighRefreshRate')));
  });

  testWidgets('production MyApp defaults to the voice-first Home', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    SharedPreferences.setMockInitialValues({});
    await initializeVietnameseFormatting();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(
            create: (_) => ConfigProvider(credentials: MemoryCredentials()),
          ),
          ChangeNotifierProvider(create: (_) => ConversationProvider()),
        ],
        child: const MyApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(VoiceHomeScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    expect(find.text('Chọn hồ sơ Xiaozhi'), findsOneWidget);
    expect(find.text('Tin nhắn'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('conversations'), isNull);
  });
}
