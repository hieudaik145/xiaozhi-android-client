# Android · Thử nghiệm Hey Robot khi khóa màn

Đây là nhánh thử trên nền b22, không thay luồng **Chờ nghe** khi mở app và không thêm wake trên iOS. Không bật mặc định hoặc tự bật lại khi khởi động.

## Cách thử

1. Ở màn robot Android đã có hồ sơ **WSS**, cấp quyền mic và chọn **Hey Robot khi khóa màn**. Đọc phần giải thích rồi xác nhận. Cần bật thông báo để luôn có cách dừng; nếu thiếu quyền/thông báo bị chặn, app không bật chế độ này. Phiên nghe cũ phải dừng trước khi chuyển mic cho dịch vụ mới.
2. Khóa máy hoặc để app hiện. Nói **“Hey Robot”**, **đợi tiếng bíp rồi nói câu hỏi**. Câu gọi được kiểm tra ngay trên máy và không gửi lên máy chủ. Khoảng nói câu hỏi sau tiếng báo tối đa khoảng 8 giây; chỉ khi ứng dụng phát hiện tiếng nói ở lượt này mới mở kết nối WSS, không mở cho tiếng bíp hoặc từ khóa đơn lẻ.
3. Sau khi phát xong âm thanh trả lời, app đóng phiên WSS và có thể quay lại chờ câu gọi. Không hứa giữ ngữ cảnh trên máy chủ qua các phiên khác nhau.
4. Dừng ở màn robot hoặc chọn **Dừng mic** trong thông báo Android. Một lần bật tối đa **10 phút**. Rời sang app khác khi máy đang mở khóa sẽ bỏ dữ liệu ngay khi không đủ điều kiện và kết thúc nếu chưa trở lại trong cửa sổ chuyển màn ngắn. Đổi hồ sơ, mở Tin nhắn/Cài đặt, mất quyền, tai nghe/route thay đổi, đóng task hoặc dịch vụ bị hệ thống dừng sẽ không tự bật lại.

**Riêng tư:** mic vẫn sử dụng trong lúc chế độ này được bật, bao gồm màn khóa. Không ghi/lưu âm thanh thô ra đĩa; không mã hóa Opus, mở socket hoặc gửi các mẫu trước câu gọi và tiếng báo. TV hoặc người khác cũng có thể nói đúng câu gọi và kích hoạt tiếng báo; nếu sau đó có lời nói, lời nói đó có thể được gửi. Không xác thực người nói. Chỉ bật tại nơi phù hợp, rồi tắt khi dùng xong. Dừng chặn dữ liệu mới, không thu hồi byte đã truyền.

## Ranh giới kỹ thuật

- Android chạy một **mic foreground service** được người dùng bật khi Activity đang hiện, với thông báo ongoing có nút **Dừng mic**. Dùng đúng loại `microphone` và chỉ thêm `mediaPlayback` khi có âm báo hoặc phản hồi; không start từ nền/boot, không sticky, không tự mở Activity trên màn khóa. Bounded partial wake lock tối đa 10 phút để detector có CPU khi tắt màn; chi phí pin chưa đo. [Android foreground-service types](https://developer.android.com/develop/background-work/services/fgs/service-types) · [restrictions khi khởi động từ nền](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start).
- `RobotLockWakeService` giữ một `AudioRecord` và một bộ dò Sherpa KWS. Standby/cue/held không đưa PCM sang Flutter. Sau cue, bridge xác nhận epoch mới trước chuỗi PCM được giới hạn. `AndroidLockWakeController` cấp dữ liệu post-cue cho luồng VAD/WebSocket/Opus b22, không mở recorder thứ hai. Native phải xác nhận đóng cổng thu lệnh trước khi Flutter phát tiếng trả lời. App chờ native playback drain trước khi đóng wire/rearm. STOP hủy cả bridge, PCM chờ, dial và phiên cũ. Không mở mic Home bình thường khi native chưa xác nhận đã dừng.
- Detector dùng model English GigaSpeech 3.3M INT8 và chỉ chấp nhận nhãn `HEY_ROBOT` với ngưỡng đã thử. Một số cụm dễ nhầm cạnh tranh trong graph chỉ dùng để **loại**, không mở mic gửi lệnh. Tiếng Việt cho câu hỏi sau âm báo, không phải model wake tiếng Việt. Các nhận diện local không được lưu hoặc gửi như transcript.

## Build review

Một lần chuẩn bị dependency trên máy build (không có download model hoặc thư viện lúc app chạy):

```bash
cd <repo>
python3 android/prepare_lock_wake_kws.py --download
flutter pub get --enforce-lockfile
flutter test --exclude-tags live
flutter build apk --debug --no-pub --build-name=2.0.10 --build-number=23
```

Windows có thể dùng `py -3` thay `python3`. Dùng `--cache <thư mục đã chứa các input pin>` (không thêm `--download`) để chuẩn bị hoàn toàn offline. Script kiểm SHA-256 của từng APK/AAR upstream, lấy chỉ Kotlin classes/metadata đúng phiên bản và hai thư viện từ **APK KWS-only** mỗi ABI. Loại toàn bộ native binaries của AAR nhiều tính năng (có eSpeak/TTS), mọi DEX, assets hoặc resource của APK KWS. Kết quả AAR build-local có SHA-256 `733a861f807b9ba02e1debfbd37e986fb2baa77c2d11b3d2daac635852e406e5`; không commit AAR hoặc đưa APK lên release. Gradle từ chối digest khác và chỉ bật build debug cho thử nghiệm này.

Nguồn và notices: [Sherpa v2.0.2 script KWS tắt TTS](https://github.com/k2-fsa/sherpa-onnx/blob/5d2bd37de78b223a2e8e00e25483d12c5b164299/scripts/apk/build-apk-kws.sh), [APK KWS v2.0.2 đã pin](https://huggingface.co/csukuangfj2/sherpa-onnx-apk/tree/41c194da6a291accc924ecda0118395c0565fab9/kws/2.0.2), [xác nhận giấy phép model của maintainer](https://github.com/k2-fsa/sherpa-onnx/issues/3802). Nguồn, model archive digest và notices xem `android/app/src/main/assets/robot-keyword-en/`. JNI và ONNX Runtime KWS có đủ arm64-v8a, armeabi-v7a, x86, x86_64. Căn lề ELF 16 KB của các thư viện KWS không biến Opus cũ thành tương thích 16 KB; không xem toàn APK là đã hỗ trợ thiết bị 16 KB.

## Kết quả có và còn thiếu

- Decoder Sherpa **2.0.2** trên host: **12/12** câu gọi tổng hợp đúng, **0/49** kích hoạt sai trong mẫu đã dựng; gồm hai giọng tổng hợp, tốc độ giữ lại để kiểm chéo, Hey Robert/Rabbit/Rowboat, Hello Robot, lời thường, im lặng và noise/mix giả. Không suy ra tỉ lệ nhận đúng/sai trong phòng thật từ tập nhỏ này.
- Test cầu nối Dart/loopback kiểm không dial khi chỉ có từ khóa hoặc PCM trước cue, gửi Opus sau câu hỏi, giữ native trước TTS, thay phiên sau drain. STOP trong dial hủy wire muộn và vẫn chờ ACK giải phóng mic; khởi động app không giành mic khi chưa xác nhận native dừng. Ảnh Flutter dùng trạng thái mô phỏng, không phải ảnh thông báo hay màn khóa Android.
- Khi được phép thử máy thật: lặp các ca cấp/từ chối mic/thông báo, chặn channel, màn khóa, Recents/force-stop, mở app khác, nút Dừng ở màn khóa khi đang dial & trả lời, đổi hồ sơ, gọi đến, Bluetooth, pin và lỗi WSS. Kiểm không có byte upstream cho im lặng, câu thường, câu gọi đơn lẻ hoặc tone của app. Đo riêng 5–8 phút trong mỗi chế độ Nghỉ thật/armed/đang xử lý với cùng máy/nhiệt/màn/route, dùng trace/power nếu hỗ trợ; chưa có phần trăm pin để công bố.
