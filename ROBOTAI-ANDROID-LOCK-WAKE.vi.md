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
flutter build apk --debug --no-pub --build-name=2.0.10 --build-number=25
```

Windows có thể dùng `py -3` thay `python3`. Dùng `--cache <thư mục đã chứa các input pin>` (không thêm `--download`) để chuẩn bị hoàn toàn offline. Script kiểm SHA-256 của từng APK/AAR upstream, lấy chỉ Kotlin classes/metadata đúng phiên bản và hai thư viện từ **APK KWS-only** mỗi ABI. Loại toàn bộ native binaries của AAR nhiều tính năng (có eSpeak/TTS), mọi DEX, assets hoặc resource của APK KWS. Kết quả AAR build-local có SHA-256 `733a861f807b9ba02e1debfbd37e986fb2baa77c2d11b3d2daac635852e406e5`; không commit AAR hoặc đưa APK lên release. Gradle từ chối digest khác và chỉ bật build debug cho thử nghiệm này. Từ checkpoint B49, checkout sạch có thể build debug không cần AAR; khi chưa chuẩn bị AAR, đường wake keyword không khả dụng và chặn trước khi mở mic. Nếu chọn ASR B49 local, không nạp đồng thời AAR KWS. Xem ROBOTAI-B49-BARGE-VERIFY.vi.md.

Nguồn và notices: [Sherpa v2.0.2 script KWS tắt TTS](https://github.com/k2-fsa/sherpa-onnx/blob/5d2bd37de78b223a2e8e00e25483d12c5b164299/scripts/apk/build-apk-kws.sh), [APK KWS v2.0.2 đã pin](https://huggingface.co/csukuangfj2/sherpa-onnx-apk/tree/41c194da6a291accc924ecda0118395c0565fab9/kws/2.0.2), [xác nhận giấy phép model của maintainer](https://github.com/k2-fsa/sherpa-onnx/issues/3802). Nguồn, model archive digest và notices xem `android/app/src/main/assets/robot-keyword-en/`. JNI và ONNX Runtime KWS có đủ arm64-v8a, armeabi-v7a, x86, x86_64. Căn lề ELF 16 KB của các thư viện KWS không biến Opus cũ thành tương thích 16 KB; không xem toàn APK là đã hỗ trợ thiết bị 16 KB.

## Chẩn đoán wake trên bản debug b24

Dùng cùng quy trình bên dưới với b25; b25 có thêm một dòng tổng hợp đầu vào mic.

Chỉ chạy khi được phép trên máy thử, với một thiết bị ADB. Mở app, lấy PID hiện tại và bắt đầu lọc **trước** khi bật chế độ; chạy một lượt rồi dừng bằng Ctrl+C. Không xóa logcat hoặc dữ liệu app. Nếu tiến trình khởi động lại, lấy PID mới. Không gửi bản logcat thô; chỉ chia sẻ các dòng đã lọc.

```powershell
$appPid = ([string](adb shell pidof -s com.lhht.ai_assistant.robotai.debug)).Trim()
if ($appPid -notmatch '^\d+$') { throw 'Mở RobotAI rồi lấy PID lại.' }
adb logcat --pid=$appPid -v raw -T 1 RobotAIWake:D flutter:I '*:S' |
  Select-String '^wake_diag scope=(foreground_entry|foreground|lock_entry|lock|lock_native|lock_turn) event=[a-z_]+ elapsed_ms=\d+( reason=[a-z_]+)?( frames=\d+)?( bytes=\d+)?( pcm_chunks=\d+)?( pcm_bytes=\d+)?( context_drops=\d+ kws_chunks=\d+ zero_chunks=\d+ quiet_chunks=\d+ signal_chunks=\d+ decode_steps=\d+ target_hits=\d+ other_hits=\d+ timed_resets=\d+ context_resets=\d+)?$' |
  ForEach-Object { $_.Line }
```

| Cần tìm | Dấu mốc gợi ý |
|---|---|
| Chờ nghe có thật sự bật? | `foreground_entry`: `arm_blocked` với `permission_denied`, hoặc `foreground`: `recorder_ready`. Với màn khóa, `lock_entry` cho biết lý do bị chặn trước khi có dịch vụ; chỉ `lock_native recorder_ready` xác nhận native đã mở AudioRecord. |
| Đã qua từ khóa và âm báo chưa? | `lock_native keyword_accepted → cue_requested → command_open`; `command_expired` khi cửa sổ hết hạn. `command_pcm_total` là tổng chunk chiếm qua cầu native, không phải byte gửi mạng. `lock post_cue_summary` là PCM đã vào cầu Dart; `lock_turn vad_accepted` xác nhận qua VAD sau âm báo. |
| Kẹt ở đâu trên đường tới server? | `dial_start → socket_opened → hello_accepted → listen_start_queued`; nếu lỗi, đọc `connection_failed reason=…` hoặc `failed reason=cold_timeout`. `queued` và `uplink_summary` nói về việc socket **trên máy** nhận dữ liệu, không chứng minh server nhận. Có thể có TTS trước khi app chủ động xếp `listen_stop_queued`. |
| TTS tới chưa và có qua player không? | `tts_start`/`tts_sentence`/`tts_stop` thuộc giao thức. `audio_queued`/`player_feed_summary` chỉ có sau khi plugin nhận PCM đã giải mã; `reply_drained` là hàng đợi được báo đã chạy hết cho lượt hiện tại. Không dấu nào trong số này chứng minh loa phát ra tiếng hoặc câu nghe rõ. |
| Ai dừng và mic đã thả chưa? | So `stop_requested reason=…` với `recorder_release` và `stop_finished` (`lock_native`). `notification_stop` dành cho nút thông báo; quyền, audio focus, route, thời hạn và watchdog có lý do riêng. `lock stop_confirmed` yêu cầu ACK native và các tác vụ wire đã dừng. `lock_turn recorder_ready/released` chỉ là adapter PCM, không phải một mic thứ hai. |

`elapsed_ms` đếm đơn điệu từ lúc bắt đầu của **từng scope**, không phải giờ đồng hồ; không lấy hiệu giữa hai scope để suy ra độ trễ. Dùng thứ tự các dòng và hiệu trong cùng scope. Các trường số là tổng giới hạn theo lượt/dịch vụ, không có bản ghi theo frame, âm thanh, transcript, URL, token, định danh, hoặc nội dung lỗi. Kotlin dùng `BuildConfig.DEBUG`; Dart dùng `kDebugMode`. Dấu `cue_requested` là đã yêu cầu phát bíp, không phải đo được tiếng bíp.

### Khi không nghe tiếng bíp (b25)

Bắt đầu lọc log rồi bật chế độ. Thử câu gọi, sau đó chọn **Dừng mic** để thấy đúng một dòng `lock_native armed_input_total` khi worker thoát. Nó tổng hợp đầu vào lúc chờ câu gọi trong cả lần bật, không ghi âm, không có thời điểm từng mẫu, không phân biệt người hoặc từ đang nói.

- `kws_chunks` là số đoạn PCM được đưa vào đường KWS; `zero_chunks` toàn số 0; `quiet_chunks` khác 0 nhưng RMS dưới khoảng −45 dBFS; `signal_chunks` từ mức đó trở lên. Đây **không** phải phát hiện tiếng nói. Nếu mọi đoạn đều 0/yên, chỉ kết luận đường KWS nhận tín hiệu rất nhỏ trong lần thử, không kết luận người dùng nói sai. `context_drops` đếm đoạn loại theo điều kiện màn/phiên, trong đó có thể có một đoạn ngay lúc chuyển trạng thái.
- Nếu `signal_chunks` và `decode_steps` tăng mà `target_hits=0`, luồng native có tín hiệu và bộ dò đã chạy nhưng không ra nhãn đúng, chưa đủ để biết do chất lượng âm, ngõ vào, mô hình hay cách khớp. `other_hits` chỉ gộp số lần nhãn cạnh tranh; không tiết lộ nhãn nào. `timed_resets` là lần đạt giới hạn 30 giây của stream; `context_resets` gồm khởi tạo luồng logic và các lần đổi ngữ cảnh. Các tổng được giới hạn; không gửi đi đâu.
- b25 không đổi model, graph, ngưỡng, luật cạnh tranh, nhịp lấy mẫu hay hành vi mở kết nối. Bản thân `AudioRecord` báo đã mở hay chưa bị Android mute không chứng minh bộ dò nhận được câu gọi.

## Kết quả có và còn thiếu

- Decoder Sherpa **2.0.2** trên host: **12/12** câu gọi tổng hợp đúng, **0/49** kích hoạt sai trong mẫu đã dựng; gồm hai giọng tổng hợp, tốc độ giữ lại để kiểm chéo, Hey Robert/Rabbit/Rowboat, Hello Robot, lời thường, im lặng và noise/mix giả. Không suy ra tỉ lệ nhận đúng/sai trong phòng thật từ tập nhỏ này.
- Kiểm tra chéo cùng model/graph b24 bằng eSpeak NG (gói `espeak-ng@1.0.2`): giọng `en-us` nói đúng cụm chữ nhận **2/3** tốc độ; giọng tổng hợp `vi`, `vi-vn-x-central`, `vi-vn-x-south` ở 135/165/195 từ/phút cho kết quả nhận **0/9** với nguyên văn và **0/36** với bốn cách viết phỏng theo âm. Sau cả 45 mẫu này không có cả nhãn đích lẫn nhãn cạnh tranh. Bộ kiểm chéo 76 mẫu âm tính không có lần nhận nhầm trong điều kiện mẫu sạch. Đây là tín hiệu về giới hạn của mô hình tiếng Anh, không phải mẫu đại diện người Việt nói tiếng Anh hoặc bằng chứng về mic của một máy cụ thể.
- Test cầu nối Dart/loopback kiểm không dial khi chỉ có từ khóa hoặc PCM trước cue, gửi Opus sau câu hỏi, giữ native trước TTS, thay phiên sau drain. STOP trong dial hủy wire muộn và vẫn chờ ACK giải phóng mic; khởi động app không giành mic khi chưa xác nhận native dừng. Ảnh Flutter dùng trạng thái mô phỏng, không phải ảnh thông báo hay màn khóa Android.
- Khi được phép thử máy thật: lặp các ca cấp/từ chối mic/thông báo, chặn channel, màn khóa, Recents/force-stop, mở app khác, nút Dừng ở màn khóa khi đang dial & trả lời, đổi hồ sơ, gọi đến, Bluetooth, pin và lỗi WSS. Kiểm không có byte upstream cho im lặng, câu thường, câu gọi đơn lẻ hoặc tone của app. Đo riêng 5–8 phút trong mỗi chế độ Nghỉ thật/armed/đang xử lý với cùng máy/nhiệt/màn/route, dùng trace/power nếu hỗ trợ; chưa có phần trăm pin để công bố.


### Đo độ trễ theo lượt hỏi (chẩn đoán debug)

- Bắt đầu một số thứ tự lượt cục bộ khi VAD chấp nhận câu hỏi hoặc câu hỏi tiếp theo. Các marker của một lượt sử dụng cùng đồng hồ monotonic, kể cả PCM đã được plugin nhận ở luồng gọi từ khóa. Không ghi nội dung, URL, token, session ID hoặc âm thanh.
- `last_direct_speech_ms` trong `stt_accepted`/`input_sealed` là mốc nhận diện giọng trực tiếp cuối cùng tại VAD trên máy, nếu có. Đây chỉ là xấp xỉ đầu vào; không phải lúc người dùng thực sự ngừng nói, cũng không phải khi ASR trên server bắt đầu.
- `dial_start → hello_accepted` đo kết nối lạnh; `playback_focus_ready` xác nhận lấy focus ban đầu. `stt_accepted → first_reply_packet` gồm các khâu backend/mạng đến gói audio đầu tiên, không phải riêng LLM. `first_reply_packet → first_pcm_accepted` đo đến PCM được plugin nhận, không chứng minh âm thanh đã phát ra loa. So sánh trong cùng scope và số lượt; nếu thiếu marker, ghi chưa đo.
- `input_sealed` có lý do `silence_tail` hoặc `input_limit`. Giữ nguyên ngưỡng đuôi im lặng 75 khung và giới hạn 750 khung, không xem đóng đầu vào cục bộ là `listen.stop` hoặc thời điểm server hoàn tất STT.
- Gói trễ sau mốc drain không được mở lượt đo mới. Do giao thức không có ID riêng mỗi lượt, chưa thể phân biệt gói trễ đến sau khi đã chấp nhận câu hỏi mới. Cần thời gian server tương ứng để phân rã STT, LLM và TTS.

## Kết thúc câu hỏi do client quyết định (b33)

- Home wake, chạm để nói trên Home và lượt nói tiếp dùng VAD cục bộ. Khi bắt đầu lượt, wire gửi `listen.start` với `mode=manual` (cùng giao thức kết thúc chủ động như giữ để nói trong Chat); state machine nội bộ vẫn là auto để giữ phụ đề, đóng uplink khi TTS, đợi drain và nghe câu tiếp trên cùng phiên.
- Sau 75 khung yên lặng hoặc giới hạn 750 khung, khoá đầu vào; gửi hết khung Opus hoàn chỉnh theo thứ tự rồi gửi đúng một `listen.stop` của cùng phiên. Không tự gửi lại khi đã huỷ hoặc chưa có dữ liệu. Lượt mới chỉ mở sau VAD mới và playback drain đã xác nhận. Không chỉnh ngưỡng VAD, không thay model từ khoá.
- Log `input_sealed -> input_drained -> listen_stop_queued -> stt_accepted -> first_reply_packet` tách quyết định đầu cuối ở client và phản hồi server. Queued không chứng minh server đã nhận. Đo trên máy chủ thật vẫn cần kiểm thử.
- Chat giữ để nói và Call auto thông thường không đổi mode. Test loopback thử server chỉ trả lời sau stop, hai lượt liên tiếp cùng socket, hủy trước endpoint, và đường post-keyword native giả.

### B34: cổng hậu âm báo yêu cầu giọng nói trực tiếp

Cổng nhận câu lệnh sau âm báo hoặc chạm khi đang chờ dùng mic đã chạy. Từ b34, cần 4 khung giọng nói trực tiếp trong 6 khung gần nhất, khung hiện tại cũng là tiếng nói trực tiếp có AC RMS tối thiểu 24/32768; hangover hoặc DC không được tính. Pre-roll tăng lên 13 khung (260 ms) để giữ đầu câu. Chỉ gọi từ khóa mà chưa nói câu hỏi thì không mở socket; hết cửa sổ câu lệnh quay lại chờ.

### B35: loại câu ảo ngắn và trạng thái chờ ASR

- B34 vẫn có đoạn nhiễu được VAD nhận trực tiếp ngay cả khi người dùng cho biết chưa nói. B35 yêu cầu 10 khung trực tiếp có tín hiệu AC trong 18 khung gần nhất (200 ms / 360 ms, khung hiện tại trực tiếp), áp dụng post-keyword, chạm khi đang armed và câu tiếp. Pre-roll 20 khung (400 ms), ring tối đa 22 khung để giữ đầu câu; foreground VAD cũ không đổi.
- Khi queue đã drain và gửi endpoint, UI hiện Đang nhận diện, chưa phải Đang nghĩ. Khi nhận STT không rỗng mới hiện Đang nghĩ; nếu TTS đến trước thì chuyển Đang trả lời. Sau 10 giây không STT hoặc TTS, hủy wire và trở lại trạng thái chờ, ghi recognition_timeout. Không khẳng định ASR đã nhận hay server đã xử lý chỉ vì listen.stop được xếp thành công.
- Đây là tuning và giới hạn UX có test fixture, chưa phải bằng chứng thiết bị thật hoặc tỷ lệ kích nhầm đã đạt. Đo lại câu ngắn, tiếng nói ngay sau cue, gọi lại, tap khi armed và tiếng nền trước khi merge.
