import 'package:ai_assistant/models/voice_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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
    expect(p.start, VoiceStartMode.keyword);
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
        p.set('start', VoiceStartMode.touch),
        p.set('followup', 30),
        p.set('continuous', false),
        p.set('lock', true),
        p.set('captions', false),
      ]);
      final q = VoicePreferences();
      await q.load();
      expect(q.start, VoiceStartMode.touch);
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
