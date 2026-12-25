# RobotAI Mobile

**Trợ lý AI trên điện thoại, ưu tiên trò chuyện tự nhiên bằng giọng nói tiếng Việt.**

[Tiếng Việt (tài liệu chính)](README.md) · [English quick start](README_EN.md) · [Architecture HTML](docs/robotai-mobile-architecture.vi.html)

RobotAI là một Flutter client phát triển từ [xiaozhi-android-client](https://github.com/TOM88812/xiaozhi-android-client). Điện thoại đóng vai trò robot: nghe câu hỏi, hiển thị biểu cảm/phụ đề, phát câu trả lời và cho phép ngắt lời. Máy chủ Xiaozhi của bạn xử lý nhận dạng lời nói (STT/ASR), suy luận (LLM) và tổng hợp giọng nói (TTS). Repo này **không chứa máy chủ AI** và không cung cấp tài khoản hay API key.

> **Trạng thái:** tài liệu cho checkpoint mã nguồn công khai B49 (PR #10 vào `develop`). Android là nền tảng đã tập trung triển khai. B44 là baseline đã nghiệm thu trên thiết bị; B49 bổ sung thí nghiệm xác nhận lời chen ngang. Build công khai không chứa model wake tiếng Việt và bộ ASR thử nghiệm riêng, nên không giống đầy đủ APK B49 private. Chưa phải bản release hoặc cam kết tương thích iOS/Android 16 KiB.

## 1. RobotAI có gì?

| Năng lực | Trạng thái ở checkpoint công khai |
| --- | --- |
| Màn robot mặc định, biểu cảm, phụ đề | Chạm mặt để nói khi nghỉ; điều khiển bằng chạm nền, không cần mở chat để nói. |
| Trò chuyện bằng giọng nói | Thu mic, VAD phát hiện lời nói và khoảng lặng tại máy, gửi Opus qua WebSocket; server trả STT/TTS. Có nghe tiếp sau câu trả lời. |
| Ngắt lời khi robot đang nghĩ/nói | Chạm mặt robot để dừng phát/thử hủy lượt cũ và nói tiếp. Ngắt bằng giọng nói tự động B49 là thí nghiệm tùy chọn; xem mục 5. |
| Nhắn tin và lịch sử offline | Chat văn bản, giữ để nói; tìm tin cũ có/không dấu, đọc được cả lịch sử nhà cung cấp đã ngừng hỗ trợ. |
| Cấu hình Xiaozhi | Nhiều hồ sơ, kích hoạt OTA hoặc nhập WebSocket thủ công; chọn hồ sơ cho Home; kiểm tra kết nối riêng không mở mic. |
| Đánh thức tại máy | Debug Android có đường thử nghiệm **Hey Robot** nếu chuẩn bị KWS-only; có thể bật chờ khi khóa màn theo quyền và thời hạn. Không có model “Robot ơi” private trong repo. |
| Đa nền tảng | Flutter/Dart dùng chung; Android có native audio/wake; iOS có project nhưng chưa build và kiểm thử tương đương B49. Các nền tảng khác không nằm trong phạm vi nghiệm thu. |

Không bao gồm Robot Skills (PR #9), avatar/wardrobe thử nghiệm, Dify/MiniMax hoạt động, LLM/TTS offline hay các tính năng thương mại quảng bá của repo gốc. Nội dung hội thoại cũ của Dify/MiniMax chỉ đọc.

## 2. Chuẩn bị → clone → build Android

### 2.1 Công cụ

| Công cụ | Phiên bản đã pin/kiểm chứng |
| --- | --- |
| Git, Flutter SDK | Flutter **3.29.2 stable**, Dart 3.7.x đi kèm. |
| JDK | **17**; đặt `JAVA_HOME` hoặc cấu hình JDK của Flutter. |
| Android Studio / Android SDK | Platform **35**, Build Tools **35.0.0**, Platform Tools (ADB), Command-line Tools. |
| Native build | NDK **27.0.12077973**, CMake **3.22.1**. |
| Gradle | Wrapper **8.10.2**, Android Gradle Plugin **8.7.0**, Kotlin **1.8.22**; không cần cài Gradle riêng. |
| Điện thoại | Android API 24+ theo minSdk; ưu tiên máy thật ARM64 bật USB debugging. Đã thử thực tế trên Android API 36, ARM64, 4 KiB pages; những cấu hình khác cần xác nhận riêng. |

Cài Flutter theo [hướng dẫn chính thức](https://docs.flutter.dev/get-started/install), Android SDK qua SDK Manager của Android Studio. Thêm Flutter `bin`, Android `platform-tools` vào PATH. Không cần SDK iOS để phát triển Android.

Nếu dùng Android SDK command-line tools, các package cần thiết giống [workflow](.github/workflows/robotai-checks.yml):

```bash
sdkmanager "platform-tools" "platforms;android-35" "build-tools;35.0.0" "ndk;27.0.12077973" "cmake;3.22.1"
flutter doctor --android-licenses
flutter --version
flutter doctor -v
```

Trên Windows có thể chạy `sdkmanager.bat` từ `<Android SDK>/cmdline-tools/latest/bin`. Sửa các lỗi Android toolchain/JDK/SDK trước khi tiếp tục; cảnh báo Xcode không chặn Android. Lần đầu cần mạng để tải Flutter, Gradle và các dependency.

### 2.2 Clone đúng mã nguồn và chạy kiểm tra

Trong khi PR #10 chưa merge, checkout branch B49. Sau khi PR được merge, có thể dùng `develop` hoặc commit integration tương ứng. Không mặc định `main` đã có thay đổi.

```bash
git clone -b experiment/robotai-b49-source-checkpoint https://github.com/hieudaik145/xiaozhi-android-client.git
cd xiaozhi-android-client
git rev-parse --short HEAD
flutter pub get --enforce-lockfile
flutter analyze --no-pub --no-fatal-infos --no-fatal-warnings
flutter test --no-pub --exclude-tags live
```

**Kết quả mong đợi:** không có lỗi analyzer làm lệnh thất bại và toàn bộ test không thuộc nhóm live chạy đạt. Checkpoint B49 công khai trước cập nhật tài liệu: **358 PASS / 12 skip tùy chọn**, Java lexical smoke **19/19**. Analyzer còn các warning/info không chặn; không phải code không còn cảnh báo. Test sử dụng thiết bị giả/loopback, không yêu cầu đăng ký server hay tiêu phí gọi AI thật.

Có thể dùng `flutter pub get --offline --enforce-lockfile` khi toàn bộ dependency đã được cache. Không dùng `flutter pub upgrade` để chữa lỗi phiên bản; giữ lockfile trong [pubspec.lock](pubspec.lock).

### 2.3 Build APK debug sạch

Không tải model hoặc AAR riêng, không đặt cờ opt-in ASR B49. Nếu đã thử local runtime trước đó, dùng checkout mới không có `android/app/local-deps/`. Đảm bảo biến môi trường `ROBOTAI_LOCAL_BARGE_DEBUG` không được đặt thành `true`.

```bash
flutter build apk --debug --no-pub --target-platform=android-arm64 --build-name=2.0.10 --build-number=49
```

- APK: `build/app/outputs/flutter-apk/app-debug.apk`.
- Package debug: `com.lhht.ai_assistant.robotai.debug`. Số build mặc định trong pubspec là 12; lệnh trên ghi rõ 49 để nhận biết checkpoint source, **không** biến APK thành B49 private.
- ARM64 là hướng test máy thật; có thể bỏ `--target-platform` nếu cần build các ABI Android debug được Flutter hỗ trợ.
- Release Android đang bị tắt trong Gradle; không dùng debug APK hoặc khóa debug để phát hành sản phẩm. Tương thích toàn APK với 16 KiB pages chưa được xác nhận.

### 2.4 Cài lên điện thoại qua USB

Bật Developer options → USB debugging, cắm cáp dữ liệu, mở khóa điện thoại và xác nhận RSA nếu được hỏi.

```bash
adb devices
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

Kết quả cần thấy: thiết bị ở trạng thái `device` và ADB báo `Success`. Nếu có nhiều thiết bị, thêm `-s <serial>` sau `adb`. Nếu bị signature mismatch, không gỡ bản đang chứa dữ liệu; dùng thiết bị thử khác hoặc kiểm tra package/chữ ký. Bản debug công khai dùng package khác với bản LiveKit private. Mở RobotAI trên màn hình app; chấp nhận quyền mic khi bắt đầu nói, không cần cấu hình wake để thử chat thường.

## 3. Kết nối một máy chủ Xiaozhi

Cần một Xiaozhi server có HTTPS OTA, WSS giao thức Xiaozhi, tài khoản trang quản trị có quyền thêm thiết bị và một agent đã cấu hình STT/LLM/TTS. Điện thoại phải truy cập mạng tới server, chứng chỉ TLS hợp lệ. Xin URL OTA đúng từ quản trị viên **của bạn**; không lấy URL console hoặc trang web làm URL OTA. Repo công khai không chứa địa chỉ riêng, token hoặc hồ sơ dùng chung.

### 3.1 Khuyến nghị: kích hoạt bằng OTA

1. Mở RobotAI. Chạm **nền** màn robot để hiện điều khiển; vào **Cài đặt → Hồ sơ Xiaozhi → Kích hoạt qua OTA**.
2. Nhập **Địa chỉ OTA (HTTPS)**, ví dụ minh họa `https://xiaozhi.example.com/xiaozhi/ota/` (tên miền ví dụ, thay bằng endpoint thật; không thêm `activate`, query, mật khẩu hay fragment). Bấm **Bắt đầu kích hoạt**.
3. App tạo định danh riêng cho lần cài đặt. Nếu server trả mã, trên console Xiaozhi chọn **Thêm thiết bị**, nhập mã hiển thị và gắn thiết bị vào agent mong muốn. Tên mục console có thể khác theo bản server. Giữ trang OTA mở để app kiểm tra; chờ tối đa 10 phút.
4. Khi thấy **Đã thêm trợ lý**, chọn **Dùng trên màn robot**. Nếu chọn **Xong** thay vì dùng trên màn robot, vào chi tiết hồ sơ và bấm **Dùng hồ sơ này cho robot**.
5. Vào lại Cài đặt → Hồ sơ Xiaozhi, chọn hồ sơ. Xác nhận nhãn **Đang dùng cho robot**.

Luồng OTA yêu cầu server trả WSS an toàn có cùng hostname và cổng hiệu lực với OTA, path riêng (không nằm dưới OTA), cùng token hợp lệ. Nếu server trả endpoint khác host hoặc URL không an toàn, app không lưu để tránh gửi thông tin nhầm nơi. Cấu hình reverse proxy/TLS theo server hoặc dùng hồ sơ thủ công đã được ủy quyền.

### 3.2 Nếu đã có cấu hình WebSocket: thêm thủ công

Vào **Cài đặt → Hồ sơ Xiaozhi → Cấu hình thủ công**. Điền:

| Trường | Giá trị |
| --- | --- |
| Tên hồ sơ | Tên dễ nhận biết, ví dụ Trợ lý thử nghiệm. |
| WebSocket URL | URL WSS đúng do quản trị viên cung cấp, ví dụ `wss://xiaozhi.example.com/xiaozhi/v1/` (chỉ minh họa). Không dùng URL OTA ở đây. |
| Device ID (MAC) | Định danh hợp lệ đã được server cấp/đăng ký; khi thêm mới có thể để trống để app tự tạo, nhưng server vẫn phải cho phép thiết bị. |
| Client ID | Giá trị server yêu cầu; để trống dùng Device ID theo giao diện app. |
| Token (nếu yêu cầu) | Token của thiết bị, không phải API key LLM. Có token thì bắt buộc WSS. |

Bấm **Lưu hồ sơ**, mở hồ sơ và chọn dùng cho robot. WS không token chỉ dành cho mạng thử nghiệm tin cậy; không dùng cho kết nối công khai hoặc đánh thức lúc khóa màn. Thêm hồ sơ thủ công không thay thế đăng ký nếu server yêu cầu kích hoạt.

## 4. Validate từ kết nối đến sử dụng được

Thực hiện theo thứ tự dưới đây trên **cùng hồ sơ thử nghiệm**. Dừng mic trước khi mở Cài đặt/chạy probe. Các bước 2–5 gọi máy chủ thật và có thể phát sinh chi phí STT/LLM/TTS theo cấu hình server.

| Bước | Thao tác | PASS khi |
| --- | --- | --- |
| 1. Kết nối | Cài đặt → Hồ sơ Xiaozhi → hồ sơ → **Kiểm tra kết nối**. | Server mở WebSocket và trả `hello` có phiên hợp lệ. Không phải test OTA, chat hoặc mic. |
| 2. Text | Home, chạm nền → **Tin nhắn** → tạo hội thoại Xiaozhi, chọn hồ sơ. Gửi “Xin chào, bạn tên gì?”. | Nhận câu trả lời đúng trong hội thoại. |
| 3. Giữ để nói | Trong hội thoại, chuyển sang mic, giữ **Giữ để nói**, hỏi “Hôm nay là thứ mấy?” rồi thả. | Nhận STT phù hợp, robot trả lời và loa phát được. |
| 4. Home voice | Quay về Home; chạm **mặt robot** khi nghỉ, cấp mic và nói rõ một câu; dừng nói. | Màn hình chuyển nghe → nhận diện/suy nghĩ → trả lời, có phụ đề đúng và âm thanh. Hỏi tiếp khi robot mời nói. |
| 5. Ngắt lời | Hỏi “Giải thích ngày và đêm trong ba ý”. Khi robot đang nói, chạm mặt rồi hỏi “Nói tiếp từ ý hai, chậm hơn”. | Âm phát cũ dừng, nhận câu mới, trả lời mới không trộn phát cũ. Khả năng nối ngữ cảnh phụ thuộc server; tự kiểm tra câu trả lời. |
| 6. Lịch sử | Tin nhắn → **Tìm trong tin nhắn**, tìm từ đã nói (có/không dấu). | Mở đúng tin và ngữ cảnh đã lưu, kể cả offline. |

Để dừng phiên Home, chạm nền rồi **Dừng mic** khi điều khiển xuất hiện. Trong **Cài đặt → Giọng nói & đánh thức**, có thể chọn **Sau khi trả lời → Nghe câu tiếp** hoặc **Chờ gọi lại**, thời gian chờ 5/10/15/30 giây (mặc định 15), bật/tắt phụ đề và âm báo. Thay đổi setting không tự mở mic.

**Đạt bước 1 chưa đủ để kết luận ứng dụng dùng được.** Đạt bước 2–5 trên máy thật mới xác nhận đường hội thoại cơ bản với server đó; không suy ra độ chính xác toàn bộ giọng nói, độ trễ, pin hay mọi thiết bị.

## 5. Hai tính năng thử nghiệm: wake và ngắt bằng giọng

Bản debug sạch ở mục 2 ưu tiên chạm để nói/ngắt. Thí nghiệm bên dưới không bắt buộc để onboarding và không nên dùng làm tiêu chí PASS của bản sạch.

| Tính năng | Cơ chế / giới hạn |
| --- | --- |
| KWS tiếng Anh | Model **Hey Robot** đã pin. Chuẩn bị runtime KWS-only ở máy build; không có tải model tự động khi app chạy. Khi thiếu runtime, đường wake bị chặn. |
| Wake màn khóa | Opt-in trên Android, cần WSS, quyền mic/thông báo phù hợp; dịch vụ foreground có thông báo Dừng mic, timeout 10 phút. Không chạy khi điện thoại tắt nguồn. Không xác thực chủ giọng, không cam kết pin/tỷ lệ nhận diện. |
| Ngắt bằng giọng B49 | AEC (khử vọng) + VAD tạo ứng viên, hạ gain loa tạm rồi ASR offline xác nhận từ vựng, chỉ sau đó mới ngắt. Không có verifier thì không tự ngắt. Thử nghiệm direct face ở app foreground, không áp dụng cho keyword/lock. |

Để thử **English KWS** riêng trên debug:

```bash
python3 android/prepare_lock_wake_kws.py --download
flutter build apk --debug --no-pub --target-platform=android-arm64
```

Windows dùng `py -3` nếu không có `python3`. Script chuẩn bị bản KWS-only đã pin theo [hướng dẫn Android lock wake](ROBOTAI-ANDROID-LOCK-WAKE.vi.md). Sau khi cài bản KWS, vào Giọng nói & đánh thức, bật cho phép gọi “Hey Robot”, về Home → **Bật chờ gọi**. Đợi âm báo sau khi nói từ khóa rồi mới hỏi. Khóa màn hình là lựa chọn riêng, cần quyền và thông báo; dừng bằng Home hoặc thông báo.

**Không** dùng cờ đổi label wake để giả định đã đổi được từ khóa. Model tiếng Việt private không nằm trong repo. **Không** ghép AAR ASR B49 với runtime KWS-only. Xem [B49 xác nhận ngắt lời](ROBOTAI-B49-BARGE-VERIFY.vi.md) để hiểu điều kiện artifact hợp lệ, license và cờ local debug; không yêu cầu tải AAR/model chưa được duyệt phân phối. Kết quả thí nghiệm private: hai lần ngắt bằng lời nói được xác nhận, năm ứng viên bị ASR loại (một lượt thử giới hạn), chưa chứng minh chống mọi tiếng ồn/TV hoặc nhận diện từng người.

## 6. Xử lý lỗi thường gặp

| Triệu chứng | Kiểm tra |
| --- | --- |
| Flutter/Gradle báo lỗi phiên bản hoặc thiếu NDK | Dùng đúng Flutter/JDK/SDK/NDK/CMake ở mục 2. Kiểm tra `flutter doctor -v`, PATH, mạng tải dependency. Không cập nhật lockfile tùy tiện. |
| ADB `unauthorized` / không thấy máy | Mở khóa, xác nhận USB debugging, đổi cáp/cổng dữ liệu, chạy lại `adb devices`. |
| OTA không ra mã hoặc hết hạn | Kiểm lại HTTPS endpoint, chứng chỉ, mạng và console. Nếu server đã cấp cấu hình hợp lệ thì có thể không cần mã; nếu cần mã, chờ trên đúng màn OTA, gắn đúng agent. Thử lại cùng định danh. |
| OTA báo WSS không an toàn | Kiểm tra URL server trả về có WSS, cùng host/cổng OTA, path hợp lệ và token. Không tắt kiểm tra TLS. |
| Home vẫn chưa có trợ lý | Xác nhận đã lưu OTA/thủ công và chọn **Dùng trên màn robot** hoặc **Dùng hồ sơ này cho robot**; xem nhãn “Đang dùng cho robot”. |
| Probe OK nhưng chat không trả lời | Xác minh thiết bị thực sự được gắn agent, token/quyền server, ASR/LLM/TTS đã cấu hình và dịch vụ hoạt động. Probe chỉ kiểm `hello`. |
| Chat text OK, thoại không nhận/sai | Kiểm mic, thử giữ để nói trước, rồi thử Home/VAD. STT hiển thị sai có thể từ input/đầu-cuối câu hoặc ASR server. STT đúng nhưng trả lời sai thường nằm ở LLM/ngữ cảnh. |
| Robot chậm | Xem log theo thứ tự kết nối, `listen.stop`, STT, gói audio đầu, PCM đưa vào player. Cần log backend để tách LLM và TTS; không chỉ nhìn “Đang nghĩ” rồi quy lỗi Android hay model. |
| Wake không nghe/không tự ngắt | Kiểm biến thể build ở mục 5 trước. Public debug sạch không có runtime verifier/KWS local. Dùng chạm mặt để nói/ngắt; với KWS kiểm từ khóa tiếng Anh, quyền mic/thông báo, WSS. |

Chẩn đoán debug (ADB, một máy thử đã mở app): dùng hướng dẫn lọc log an toàn trong [Android lock wake](ROBOTAI-ANDROID-LOCK-WAKE.vi.md) và [B49 report](ROBOTAI-B49-BARGE-VERIFY.vi.md). Chỉ chia sẻ marker thời gian/trạng thái/số khung đã lọc; không chia sẻ logcat thô, transcript, token, mã OTA hoặc audio của người khác. Các dấu `stt_accepted`, `first_reply_packet`, `first_pcm_accepted` là mốc phần mềm, không phải đo âm thanh đã thực sự ra loa.

## 7. Kiến trúc và nơi đọc code

```mermaid
flowchart LR
  UI["Flutter: Home / Chat / Settings"] --> C["Voice controller"]
  M["Mic Android / AEC / VAD"] --> C
  C --> W["Xiaozhi client: WSS + Opus"]
  W <--> S["Máy chủ: STT → LLM → TTS"]
  W --> P["Player / loa"]
  C --> UI
  UI --> H["Hồ sơ + lịch sử tại máy"]
```

- Flutter quản lý giao diện và vòng đời lượt nói; Android native giữ mic/audio/wake. OTA tạo hồ sơ; WSS truyền thoại và text. Server xử lý câu hỏi, trả transcript và audio. Một phiên chỉ có một owner mic; nghe chờ cục bộ không liên tục gửi audio lên server.
- [Architecture HTML](docs/robotai-mobile-architecture.vi.html) có các diagram chi tiết cho onboarding, wake, ngắt, phạm vi đa nền tảng. Trên GitHub tải file rồi mở trong trình duyệt; file tự chứa và đọc offline.

| Muốn hiểu/sửa | Điểm bắt đầu |
| --- | --- |
| Voice Home và phiên hỏi đáp | [voice_home_controller.dart](lib/services/voice_home_controller.dart), [voice_home_screen.dart](lib/screens/voice_home_screen.dart) |
| Giao tiếp Xiaozhi, OTA, probe | [xiaozhi_service.dart](lib/services/xiaozhi_service.dart), [xiaozhi_ota_service.dart](lib/services/xiaozhi_ota_service.dart), [xiaozhi_connection_check.dart](lib/services/xiaozhi_connection_check.dart) |
| Native wake/capture/interrupt | [android_voice_wake_port.dart](lib/services/android_voice_wake_port.dart), [android_lock_wake_controller.dart](lib/services/android_lock_wake_controller.dart), [Android native](android/app/src/main/) |
| Hồ sơ, lịch sử | [config_provider.dart](lib/providers/config_provider.dart), [voice_home_history.dart](lib/services/voice_home_history.dart), [offline_history_search.dart](lib/utils/offline_history_search.dart) |
| UI chuẩn / kiểm thử | [Master prototype](docs/robotai-ui-master-prototype.vi.html), [UI implementation](docs/robotai-ui-master-implementation.vi.md), [test/](test/), [RobotAI checks](.github/workflows/robotai-checks.yml) |

### iOS / nền tảng khác

Flutter source có cấu trúc iOS; [Podfile](ios/Podfile) đặt iOS 13 trở lên. Khi có máy macOS, Xcode và CocoaPods phù hợp: chạy `flutter doctor -v`, `flutter pub get --enforce-lockfile`, `flutter build ios --simulator` để bắt đầu kiểm tra compile, sau đó cấu hình signing và `flutter run -d <device-id>` trên máy thật. **Đây là hướng kiểm thử, chưa được chạy/đạt ở checkpoint B49.** Native microphone lifecycle, wake khi khóa màn, AEC, barge-in, thông báo, pin và quyền phải có thiết kế/test riêng cho iOS; không cam kết ngang Android. Web/desktop/HarmonyOS chưa được nghiệm thu.

## 8. Đóng góp và giấy phép

- Bắt đầu từ commit/branch integration mới nhất, tạo feature branch riêng, chạy checks và smoke trên máy thật khi thay đổi audio. Không đưa Skills chưa duyệt hoặc prototype trang trí vào baseline hội thoại.
- Duy trì tài liệu [architecture](docs/robotai-mobile-architecture.vi.html), master UI và ghi hành vi thay đổi, test PASS/FAIL thực tế. Không ghi số liệu chưa đo.
- Không commit token, OTA cá nhân, lịch sử, model/AAR private, APK hoặc build output. Source license [Apache-2.0](LICENSE); xem [RobotAI notices](ROBOTAI-NOTICES.md) và notice từng dependency/model. License source không tự động cấp quyền phân phối model/runtime private.
- Thừa hưởng từ [TOM88812/xiaozhi-android-client](https://github.com/TOM88812/xiaozhi-android-client); giữ ghi công và giấy phép gốc. Mã RobotAI được phát triển độc lập trên fork này.

Tài liệu sâu: [baseline ban đầu](ROBOTAI-BASELINE.vi.md) · [Xiaozhi-only](ROBOTAI-XIAOZHI-ONLY.vi.md) · [kiểm tra kết nối](ROBOTAI-KIEM-TRA-KET-NOI.vi.md) · [voice Home](ROBOTAI-VOICE-HOME.vi.md) · [wake Android](ROBOTAI-ANDROID-LOCK-WAKE.vi.md) · [B49](ROBOTAI-B49-BARGE-VERIFY.vi.md).
