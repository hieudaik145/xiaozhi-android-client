# RobotAI Android: mốc phát triển 2.0.7+9

Mốc trước khi thu gọn Android v1. Android debug dùng package `com.lhht.ai_assistant.robotai.debug`, minSdk 24, targetSdk 35. Không phải bản phát hành.

- Mốc này đạt 93 bài kiểm thử offline, trước khi thay thế các bài dành cho Dify/MiniMax và bổ sung kiểm thử lưu trữ của Android v1.
- Giao diện tiếng Việt; OTA và hồ sơ Xiaozhi; chat chữ, giữ–thả mic và gọi theo từng lượt. Cuộc gọi rảnh tay chỉ mở lượt mic mới sau khi phát xong.
- Chẩn đoán debug chỉ ghi bộ đếm tổng hợp, không ghi lời nói, âm thanh, thông tin xác thực, địa chỉ hoặc định danh.

## Kiểm tra mã nguồn hiện tại

Dùng Flutter 3.29.2 / Dart 3.7.2, JDK 17, Android SDK 35 và NDK 27.0.12077973. Plugin PCM có sẵn trong `third_party/flutter_pcm_player`. Không sửa pub cache.

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-fatal-infos --no-fatal-warnings
flutter test --exclude-tags live --reporter expanded
flutter build apk --debug --no-pub
```

Xem [Android v1 chỉ Xiaozhi](ROBOTAI-XIAOZHI-ONLY.vi.md) để cấu hình máy chủ. Đây là mã nguồn, không chứa APK hoặc khóa ký. Bản build và chữ ký debug có thể khác nhau theo môi trường.
