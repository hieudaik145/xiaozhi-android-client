import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Preferences are not microphone consent: saving never starts capture.
class VoicePreferences extends ChangeNotifier {
  static const prefix = 'robotai.voice.v2.';
  static const followupChoices = [5, 10, 15, 30];
  bool keywordEnabled = true;
  bool get effectiveLockScreen => keywordEnabled && lockScreen;
  bool continuous = true,
      lockScreen = false,
      cue = true,
      captions = true,
      reduceMotion = false;
  int followupSeconds = 15;
  bool loaded = false;
  bool _disposed = false;
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _tail = Future.value();
  Future<void>? _loading;
  Future<void> load() => _loading ??= _read();
  Future<void> _read() async {
    final p = await SharedPreferences.getInstance();
    // Read-only migration: an old touch-only choice must not enable keyword.
    // Explicit v3 choice wins, and neither reading nor saving grants mic consent.
    keywordEnabled =
        p.getBool('${prefix}keywordEnabled') ??
        (p.getString('${prefix}start') != 'touch');
    continuous = p.getBool('${prefix}continuous') ?? true;
    lockScreen = p.getBool('${prefix}lock') ?? false;
    cue = p.getBool('${prefix}cue') ?? true;
    captions = p.getBool('${prefix}captions') ?? true;
    reduceMotion = p.getBool('${prefix}reduceMotion') ?? false;
    final seconds = p.getInt('${prefix}followup') ?? 15;
    followupSeconds = followupChoices.contains(seconds) ? seconds : 15;
    loaded = true;
    _changed();
  }

  Future<void> set(String field, Object value) {
    final task = _tail.then((_) async {
      await load();
      final p = await SharedPreferences.getInstance();
      bool ok;
      switch (field) {
        case 'keywordEnabled':
          if (value is! bool) throw ArgumentError();
          ok = await p.setBool('${prefix}keywordEnabled', value);
          if (ok) keywordEnabled = value;
        case 'followup':
          if (value is! int || !followupChoices.contains(value))
            throw ArgumentError();
          ok = await p.setInt('${prefix}followup', value);
          if (ok) followupSeconds = value;
        case 'continuous':
        case 'lock':
        case 'cue':
        case 'captions':
        case 'reduceMotion':
          if (value is! bool) throw ArgumentError();
          ok = await p.setBool('$prefix$field', value);
          if (ok) {
            switch (field) {
              case 'continuous':
                continuous = value;
              case 'lock':
                lockScreen = value;
              case 'cue':
                cue = value;
              case 'captions':
                captions = value;
              case 'reduceMotion':
                reduceMotion = value;
            }
          }
        default:
          throw ArgumentError('Unknown preference');
      }
      if (!ok) throw StateError('Không lưu được cài đặt.');
      _changed();
    });
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }
}
