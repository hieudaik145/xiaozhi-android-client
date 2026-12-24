#!/usr/bin/env python3
"""Static boundary regressions for RobotAI's Android local-skills bridge.

Run from any working directory: python android/test_robot_skills_contract.py
These checks pin privacy-sensitive API/manifest boundaries; they do NOT test
Android provider behavior, microphone hardware, audio playback, or lifecycle timing.
"""
from pathlib import Path
import re
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent
BASE = ROOT / "android/app/src/main"
KOTLIN = BASE / "kotlin/com/lhht/ai_assistant"
BRIDGE = (KOTLIN / "skills/RobotSkillsBridge.kt").read_text(encoding="utf-8")
ACTIVITY = (KOTLIN / "MainActivity.kt").read_text(encoding="utf-8")
MANIFEST = ET.parse(BASE / "AndroidManifest.xml").getroot()
ANDROID = "{http://schemas.android.com/apk/res/android}"


class BoundaryTests(unittest.TestCase):
    def test_native_dispatch_is_closed(self):
        dispatch = BRIDGE.split("when (method)", 1)[1].split("else -> result.notImplemented()", 1)[0]
        methods = set(re.findall(r'^\s{16}"([a-zA-Z]+)" ->', dispatch, re.M))
        self.assertEqual(methods, {
            "listen", "stop", "speak", "load", "save", "battery", "volume",
            "timer", "alarm", "maps", "camera", "photos", "music",
            "updates", "stepsStart", "stepsStop",
        })
        self.assertNotRegex(BRIDGE, r"Runtime\.getRuntime|ProcessBuilder|Class\.forName|DexClassLoader")

    def test_music_is_external_handoff_only(self):
        self.assertIn('Intent.CATEGORY_APP_MUSIC', BRIDGE)
        self.assertNotRegex(BRIDGE, r"AudioTrack|CONTENT_TYPE_MUSIC|fun melody|kotlin\.math\.sin")

    def test_asr_does_not_fallback_to_network_or_download_model(self):
        self.assertIn("SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)", BRIDGE)
        self.assertIn("Build.VERSION.SDK_INT < 33", BRIDGE)
        self.assertIn("SpeechRecognizer.isOnDeviceRecognitionAvailable", BRIDGE)
        self.assertIn("r.checkRecognitionSupport", BRIDGE)
        self.assertIn("support.installedOnDeviceLanguages", BRIDGE)
        self.assertIn('locale.language == "vi"', BRIDGE)
        self.assertNotRegex(BRIDGE, r"SpeechRecognizer\.createSpeechRecognizer|triggerModelDownload|EXTRA_PREFER_OFFLINE")

    def test_tts_requires_an_installed_local_voice(self):
        self.assertIn("!it.isNetworkConnectionRequired", BRIDGE)
        self.assertIn('contains("notInstalled") != true', BRIDGE)
        self.assertIn("engine.setVoice(voice) != TextToSpeech.SUCCESS", BRIDGE)
        self.assertIn("engine.voice?.isNetworkConnectionRequired != false", BRIDGE)

    def test_mic_ownership_and_lifecycle_fail_closed(self):
        self.assertRegex(BRIDGE, r"released\(\)\s*=\s*activeOwner == null && !RobotLockWakeBridge\.unsafeCapture")
        self.assertIn('value + ("released" to released())', BRIDGE)
        self.assertIn('result.success(released())', BRIDGE)
        self.assertIn("!RobotSkillsBridge.microphoneBusy", ACTIVITY)
        self.assertRegex(ACTIVITY, r"override fun onPause\(\).*?\{\s*skills\?\.stop\(\)")
        self.assertIn("skills?.destroy()", ACTIVITY)

    def test_local_store_is_private_and_external_actions_are_handoffs(self):
        self.assertIn("AtomicFile(File(activity.noBackupFilesDir", BRIDGE)
        self.assertIn('file.failWrite(stream)', BRIDGE)
        self.assertIn('Uri.encode(args)', BRIDGE)
        self.assertNotIn("Uri.parse(args)", BRIDGE)
        self.assertNotIn("Intent.ACTION_CALL", BRIDGE)
        self.assertEqual(BRIDGE.count("AlarmClock.EXTRA_SKIP_UI,false"), 2)

    def test_manifest_exposes_no_sensitive_new_capabilities(self):
        permissions = {p.get(ANDROID + "name") for p in MANIFEST.findall("uses-permission")}
        self.assertEqual(permissions, {
            "android.permission.INTERNET", "android.permission.RECORD_AUDIO",
            "android.permission.MODIFY_AUDIO_SETTINGS", "android.permission.POST_NOTIFICATIONS",
            "android.permission.FOREGROUND_SERVICE",
            "android.permission.FOREGROUND_SERVICE_MICROPHONE",
            "android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK",
            "android.permission.WAKE_LOCK", "android.permission.BLUETOOTH",
            "android.permission.BLUETOOTH_CONNECT",
            "android.permission.ACTIVITY_RECOGNITION",
            "com.android.alarm.permission.SET_ALARM",
        })
        self.assertEqual(MANIFEST.find("application").get(ANDROID + "allowBackup"), "false")
        queries = {q.get(ANDROID + "name") for q in MANIFEST.findall("queries/intent/action")}
        self.assertIn("android.speech.RecognitionService", queries)
        self.assertIn("android.intent.action.TTS_SERVICE", queries)


if __name__ == "__main__":
    unittest.main(verbosity=2)
