# B49 — Xác nhận lời nói trước khi ngắt (checkpoint source, chưa merge)

## Phạm vi và an toàn

- B44 vẫn là baseline đã nghiệm thu. Checkpoint source phát triển từ B48 public; không thêm Skills, không thay server.
- Không chứa model wake tiếng Việt private, model VietASR, AAR Sherpa B49, APK, dữ liệu hội thoại hoặc corpus. Model KWS tiếng Anh và mã/notice có sẵn từ B48 không đổi.
- Mặc định không bật tự ngắt. Chỉ chế độ chạm mặt để nói trực tiếp ở màn hình trước, đã mở đường AEC thử nghiệm và có verifier sẵn sàng mới thử B49. Không áp dụng xác nhận B49 cho wake keyword thông thường/màn hình khóa.
- Không có runtime local: MethodChannel trả false, không nạp model ASR, không tự ngắt. Nếu chưa chuẩn bị AAR KWS-only thì chặn đường wake keyword trước khi mở mic. Chạm để ngắt vẫn là fallback.
- Build release Android vẫn bị khóa ở nhánh thử nghiệm như B48. Profile/release không có nguồn triển khai hay dependency ASR/KWS local. Không phân phối bản private.

## Luồng hai giai đoạn

1. AEC và VAD chỉ tạo ứng viên (12 phiếu trực tiếp 20 ms trong 32 frame). Không gọi ngắt tại bước này.
2. Giữ 100 ms trước onset, hạ gain AudioTrack đang phát xuống 30%, không pause queue hay đổi âm lượng hệ thống.
3. ASR offline từ PCM 16 kHz của mic hiện có; cửa sổ 1,4 s, RAM ứng viên tối đa 2,2 s, deadline 1,8 s. Không mở mic thứ hai, không gọi ASR qua mạng, không lưu WAV/transcript.
4. Có hai từ khác nhau hoặc từ chen ngang ngắn rõ (dừng/khoan/thôi/đợi) và không phải lời xác nhận đơn giản đã biết thì mới đủ điều kiện. Đây là heuristic từ vựng, **không** phải nhận diện chủ giọng/ý định hoàn chỉnh.
5. Reject/timeout/mất AEC/chạm tay/kết thúc câu/mất owner khôi phục gain cùng player và bỏ ứng viên/kết quả trễ; watchdog native 1,9 s, retry restore. Nhiễu liên tục chỉ tạo một ứng viên cho tới quiet. Chỉ kết quả xác nhận còn hiệu lực mới abort và flush, rồi giữ onset để nghe câu mới một lần.

## Build và kiểm thử checkout công khai (không model/AAR mới)

```bash
flutter pub get --enforce-lockfile
flutter analyze --no-fatal-infos --no-fatal-warnings
flutter test --exclude-tags live
flutter build apk --debug --no-pub
mkdir -p build/barge-lexical
javac -d build/barge-lexical android/app/src/main/java/com/lhht/ai_assistant/lockwake/RobotBargeLexical.java android/host-tests/RobotBargeLexicalSmoke.java
java -cp build/barge-lexical com.lhht.ai_assistant.lockwake.RobotBargeLexicalSmoke
```

Đường English KWS như B48 nếu chuẩn bị riêng bằng `python3 android/prepare_lock_wake_kws.py --download` và build debug (không đồng thời bật ASR B49). Nếu không cần KWS, checkout sạch không yêu cầu script này. Không có mã tải model lúc chạy.

## Opt-in local debug để kiểm tra tích hợp B49

Chỉ khi đã có quyền với đúng artifact thí nghiệm, chuẩn bị trong các đường dẫn được gitignore:

```
android/app/local-deps/barge/sherpa-onnx-b49.aar
android/app/local-deps/barge/assets/robot-barge-asr/
    encoder.int8.onnx
    decoder.int8.onnx
    joiner.int8.onnx
    tokens.txt
    LICENSE.apache2.txt
    README.md
```

Build sẽ từ chối sai SHA-256, thiếu hoặc thừa file asset. AAR local pin ARM64 của thử nghiệm B49, không kèm hướng dẫn tải binary chưa duyệt để phân phối. VietASR revision `fe418359e096585707032c023cb4c0b0ff67f43e`; model card công bố Apache-2.0. Dùng môi trường thử nghiệm với chuẩn bị local, ví dụ:

```bash
ROBOTAI_LOCAL_BARGE_DEBUG=true flutter build apk --debug --no-pub --target-platform=android-arm64 --dart-define=ROBOTAI_COMM_AEC_PROBE=true --dart-define=ROBOTAI_COMM_AEC_AUTO_CUT=true
```

PowerShell đặt `$env:ROBOTAI_LOCAL_BARGE_DEBUG='true'` trước khi build và bỏ biến sau build. Không dùng flag B40 cũ. Gradle chọn **một** AAR để không trùng runtime/class; local B49 chỉ kiểm tra direct face/communication, không dùng English KWS. B49 private đã thử trên điện thoại còn có wake riêng, nhưng wake đó không có trong source checkpoint này. APK build local không phải bản phát hành. Khi chuyển từ thử nghiệm local về public, bỏ biến môi trường, bỏ bản copy local-deps của thử nghiệm, chạy flutter clean và build từ checkout sạch; không phân phối APK incremental từ workspace đã chứa runtime/model chưa duyệt.

Thư viện Sherpa-ONNX v1.13.8 full static JNI đang dùng trong thử nghiệm có thành phần eSpeak/Piper; phải kiểm toán license của các thành phần liên kết, source/notice tương ứng. Hướng trước phát hành là dựng lại ASR-only từ source pin, tham khảo [script KWS ở tag v1.13.8](https://github.com/k2-fsa/sherpa-onnx/blob/v1.13.8/scripts/apk/build-apk-kws.sh) với SHERPA_ONNX_ENABLE_TTS=OFF và SHERPA_ONNX_ENABLE_SPEAKER_DIARIZATION=OFF. Lưu link map/danh sách object trước khi strip, kiểm license của các phần thực sự liên kết và đối chiếu SHA-256 thư viện trong APK; không chỉ kiểm DT_NEEDED vì eSpeak có thể liên kết tĩnh. Không xem top-level Apache-2.0 là đủ để phân phối. [Sherpa-ONNX](https://github.com/k2-fsa/sherpa-onnx/releases/tag/v1.13.8), [VietASR](https://huggingface.co/dangvansam/viet-asr).

## Bằng chứng bản private B49 trước checkpoint

- 378 test Flutter private PASS, 12 test tùy chọn/live bị skip; smoke flag direct face 1/1; Java lexical 19/19. Android ARM64 debug build thành công.
- Host: 26 fixture số không lời nói, 0 nhận nhầm. ESC-10 30 clip môi trường × 3 cửa sổ 1,4 s: 1/90 accept nhầm tiếng trẻ khóc; FLEURS lời tiếng Việt tự nhiên: 23/30 đủ tiêu chí ở 1,4 s. Không coi đây là bộ câu chen ngang hoặc tốc độ/hành vi mic điện thoại. Corpus không đóng gói.
- Thử trên điện thoại Android thật đã xác nhận **9 ứng viên**, gồm 2 lần accept/ngắt có lượt tiếp theo nhận STT và PCM trả lời, 5 lần ASR reject, 2 lần hủy vì phát hiện drain bình thường. Decode local 63–96 ms; warm khoảng 2,637 giây; từ ứng viên đến sẵn sàng ngắt khoảng 1,3 giây gồm cửa sổ xác nhận. Người dùng xác nhận tiếng ghế không gây ngắt trong lần này. Đây là trial giới hạn, chưa có tỉ lệ chính xác/false-cut tổng quát.
- Chưa nghiệm thu tiếng ồn dài, TV/người khác, câu đáp lời ngắn, mất đầu âm, pin/CPU dài hạn, các route thiết bị và kích thước trang 16 KiB toàn APK. Chưa xác nhận server abort ACK/turn ID; không coi cutoff cục bộ là lịch sử hội thoại đã được server cắt đúng.
- **Không merge baseline** cho đến khi có kết quả các ca này và giải quyết giấy phép/tài nguyên public.

## Kiểm chứng checkpoint source công khai

- Flutter: 358 test PASS, 12 test tùy chọn/live skip; nhóm lock wake 36/36; direct face flag 1/1; analyzer exit 0 (140 vấn đề nonfatal); Java lexical 19/19 fixture PASS.
- Android ARM64: checkout không local-deps build debug và profile thành công. Kiểm ZIP CRC, không có model wake private/ASR mới/JNI Sherpa hoặc ORT. Release Android vẫn bị khóa như B48.
- B49 explicit local debug build compile thành công; ZIP chỉ thêm sáu asset được pin và đúng JNI ARM64, không có wake private/KWS AAR. Không phân phối APK này. Biến môi trường opt-in khi thiếu artifact phải làm Gradle fail, đã kiểm chứng.
- English KWS-only debug build compile thành công, ZIP không có model ASR hoặc wake private. Các local artifact vừa dùng chỉ là bản copy tạm, không stage vào Git.
- Checkpoint không thay thế bản private đã chạy trên điện thoại; chưa test âm học bản public/source checkpoint.
