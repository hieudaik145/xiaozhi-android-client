# RobotAI Mobile — English quick start

[Canonical Vietnamese documentation](README.md) · [Mobile architecture (Vietnamese HTML)](docs/robotai-mobile-architecture.vi.html)

RobotAI is a voice-first Flutter client forked from [TOM88812/xiaozhi-android-client](https://github.com/TOM88812/xiaozhi-android-client). A Xiaozhi server you control provides speech recognition, LLM and speech synthesis. This repository is a client, not the server.

**Scope:** public B49 source checkpoint (PR #10 to develop); Android-first, not a production release. Public debug supports touch-to-talk, touch interruption, text chat, local history search, multiple profiles, OTA activation and connection diagnostics. Automatic voice interruption and wake require separate debug runtime preparation. The private Vietnamese wake model and experimental ASR binaries are excluded. iOS parity, battery behavior and whole-APK 16 KiB support are not verified.

## Build and install Android

Install Flutter 3.29.2 (Dart 3.7.x), JDK 17, Android SDK Platform 35 / Build Tools 35.0.0 / platform-tools, NDK 27.0.12077973 and CMake 3.22.1. See [the pinned build instructions](README.md) and [CI workflow](.github/workflows/robotai-checks.yml). Use a clean checkout without local experimental dependencies.

```bash
git clone -b experiment/robotai-b49-source-checkpoint https://github.com/hieudaik145/xiaozhi-android-client.git
cd xiaozhi-android-client
flutter doctor -v
flutter pub get --enforce-lockfile
flutter analyze --no-pub --no-fatal-infos --no-fatal-warnings
flutter test --no-pub --exclude-tags live
flutter build apk --debug --no-pub --target-platform=android-arm64 --build-name=2.0.10 --build-number=49
adb devices
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

After integration, use develop or the corresponding commit. Enable USB debugging and authorize your host on a test Android device. Debug package: `com.lhht.ai_assistant.robotai.debug`. Do not uninstall an existing app or erase its data to resolve a signing mismatch. Android release builds are disabled.

## Connect and validate

1. Obtain your server's HTTPS OTA endpoint and access to its administration console. Configure its STT, LLM and TTS providers. No personal server address or token is preconfigured.
2. Open the app; tap the background → **Cài đặt** (Settings) → **Hồ sơ Xiaozhi** (profiles) → **Kích hoạt qua OTA**. Enter the actual HTTPS OTA URL and press **Bắt đầu kích hoạt**. If a code appears, enter it in the Xiaozhi console and assign the device to your agent; keep the app page open. Select **Dùng trên màn robot** after success. OTA requires a secure same-host/port WSS response and valid token.
3. Alternatively, choose **Cấu hình thủ công**; enter the WSS URL and authorized Device ID, Client ID and token as required. Save and select the profile for Home.
4. Open the profile and press **Kiểm tra kết nối**. A valid WebSocket hello is only transport verification.
5. Use **Tin nhắn** (Messages) to send a short text, then hold **Giữ để nói** (hold-to-talk). Confirm the actual reply and audio. Return to Home, tap the face and speak; verify captions and response. Ask a long question, tap the face to interrupt, then ask a follow-up. Tap background → **Dừng mic** to stop. Search local history with **Tìm trong tin nhắn**.
6. Real conversation tests use your server and may incur provider charges. Only share redacted timing/state logs, not credentials, transcripts or raw audio.

For troubleshooting, optional English keyword wake, B49 voice-interruption experiments and platform boundaries, follow the [canonical Vietnamese README](README.md). See [B49 verification and artifact restrictions](ROBOTAI-B49-BARGE-VERIFY.vi.md) and [license notices](ROBOTAI-NOTICES.md). Original project attribution and [Apache-2.0 license](LICENSE) are preserved.
