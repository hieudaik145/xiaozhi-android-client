import 'package:ai_assistant/models/voice_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final legacy in ['touch', 'keyword']) {
    test(
      'legacy $legacy migrates without arming or changing stored consent',
      () async {
        SharedPreferences.setMockInitialValues({
          '${VoicePreferences.prefix}start': legacy,
          '${VoicePreferences.prefix}lock': true,
        });
        final p = VoicePreferences();
        await p.load();
        expect(p.keywordEnabled, legacy == 'keyword');
        expect(p.effectiveLockScreen, legacy == 'keyword');
        final disk = await SharedPreferences.getInstance();
        expect(
          disk.containsKey('${VoicePreferences.prefix}keywordEnabled'),
          false,
        );
        await p.set('keywordEnabled', legacy != 'keyword');
        final q = VoicePreferences();
        await q.load();
        expect(q.keywordEnabled, legacy != 'keyword');
        expect(
          q.lockScreen,
          true,
        ); // retained preference, only effective while keyword on.
        expect(q.effectiveLockScreen, legacy != 'keyword');
        p.dispose();
        q.dispose();
      },
    );
  }

  test(
    'save during initial read preserves the latest explicit choice',
    () async {
      SharedPreferences.setMockInitialValues({
        '${VoicePreferences.prefix}followup': 30,
      });
      final p = VoicePreferences();
      await Future.wait([p.load(), p.set('followup', 5)]);
      expect(p.followupSeconds, 5);
      final q = VoicePreferences();
      await q.load();
      expect(q.followupSeconds, 5);
      p.dispose();
      q.dispose();
    },
  );

  TestWidgetsFlutterBinding.ensureInitialized();
  test('defaults are bounded and do not arm microphone', () async {
    SharedPreferences.setMockInitialValues({});
    final p = VoicePreferences();
    await p.load();
    expect(p.keywordEnabled, true);
    expect(p.continuous, true);
    expect(p.followupSeconds, 15);
    expect(p.lockScreen, false);
    p.dispose();
  });
  test(
    'settings serialize, survive reload and reject unbounded windows',
    () async {
      SharedPreferences.setMockInitialValues({});
      final p = VoicePreferences();
      await p.load();
      await Future.wait([
        p.set('keywordEnabled', false),
        p.set('followup', 30),
        p.set('continuous', false),
        p.set('lock', true),
        p.set('captions', false),
      ]);
      final q = VoicePreferences();
      await q.load();
      expect(q.keywordEnabled, false);
      expect(q.effectiveLockScreen, false);
      expect(q.followupSeconds, 30);
      expect(q.continuous, false);
      expect(q.lockScreen, true);
      expect(q.captions, false);
      await expectLater(p.set('followup', 999), throwsArgumentError);
      expect(p.followupSeconds, 30);
      p.dispose();
      q.dispose();
    },
  );
  test(
    'invalid legacy timeout falls back to fifteen, disposal tolerates disk completion',
    () async {
      SharedPreferences.setMockInitialValues({
        '${VoicePreferences.prefix}followup': 0,
      });
      final p = VoicePreferences();
      await p.load();
      expect(p.followupSeconds, 15);
      final saving = p.set('followup', 5);
      p.dispose();
      await saving;
    },
  );
}
