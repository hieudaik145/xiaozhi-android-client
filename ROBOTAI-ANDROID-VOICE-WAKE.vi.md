# RobotAI · Thử nghiệm Chờ nghe trên Android

## Sử dụng

1. Mở màn robot Android. Chọn hồ sơ Xiaozhi và cấp quyền mic nếu app yêu cầu. Hai thao tác này không tự bật Chờ nghe.
2. Ở trạng thái nghỉ, chọn **Chờ nghe**, đọc phần giải thích rồi **Bật Chờ nghe**. Mỗi lần bật là một quyết định rõ ràng; tính năng mặc định tắt và không lưu để tự bật lại.
3. Đợi **Đang bật chờ nghe…** chuyển sang **Mình đang chờ nghe.** rồi nói thẳng câu hỏi, không cần câu gọi. Ứng dụng phát hiện lời nói tại máy; không mở WebSocket hoặc mã hóa Opus khi không nhận thấy lời nói. Khi xác nhận có tiếng nói, app kết nối tới hồ sơ hiện tại và gửi câu đó. Nếu mạng chậm tới mức lượt hết hạn, bật lại và nói lại.
4. Sau phản hồi và khi loa đã phát hết, app đóng phiên mạng và quay về Chờ nghe. Lượt sau có thể là phiên máy chủ mới; chưa có bảo đảm máy chủ giữ ngữ cảnh giữa hai lượt thức.
5. Bấm **Tắt mic** để nghỉ thật. Nút hiển thị cả khi ẩn Tin nhắn và Cài đặt. Chuyển màn/app, khóa màn, đổi hồ sơ hoặc audio interruption dừng phiên; không tự bật khi quay lại. Tùy chọn cũ **Tự nghe khi mở app** và PTT là luồng riêng. Không bật wake mới trên iOS.

**Riêng tư:** Chờ nghe vẫn dùng mic thật và tiêu thụ điện. TV hoặc người ở cạnh có thể kích hoạt, và đoạn có tiếng nói của họ có thể được gửi đến máy chủ. Đây không phải nhận diện chủ nhân. Không lưu các buffer PCM ra đĩa, không log audio và không tự ghi bản chép lời của lượt wake vào lịch sử local; phụ đề vẫn hiện trong lượt. Máy chủ có thể có chính sách riêng. Tắt mic chặn mẫu mới, không thu hồi byte đã gửi.

## Hợp đồng kỹ thuật

- `VoiceHomeController` giữ foreground/generation, quyền mic và xác nhận teardown. `AndroidVoiceWakePort` giữ một capture lease và một wire riêng cho lượt thức; `AudioUtil` không cho capture Home/chat/call truyền thống mượn hoặc dừng mic đang thuộc wake. Không có quyền mới, foreground service, wake lock hoặc mic background. Native VAD Android dùng một C ABI nhỏ và `record` hiện có, không tạo recorder thứ hai; xem notices dưới `android/app/src/main/cpp`.
- PCM16 LE mono 16 kHz, frame VAD 320 mẫu (20 ms); ba frame ghép thành 960 mẫu Opus (60 ms). WebRTC VAD xử lý tại chỗ. Khi vừa mở recorder, 20 khung PCM đầu (400 ms) bị bỏ qua hoàn toàn, không đưa vào VAD hay giữ để gửi. Không đủ PCM trong 2 giây thì app dừng mic, không kết nối. Sau đó cần ít nhất 6 trong 9 khung gần nhất vừa được VAD nhận là giọng nói vừa có tín hiệu dao động (RMS bỏ thành phần DC từ 24/32768); khung hiện tại cũng phải đạt. Trong 6 khung đạt cần ít nhất 4 khung được WebRTC nhận là giọng nói trực tiếp, không chỉ là phần kéo dài tín hiệu của VAD. Ring giữ tối đa 15 khung (300 ms), chuyển tối đa 13 khung (260 ms) sát đầu câu vào handoff để bù thời gian xác nhận. Các ngưỡng này giảm kích nhầm do nhiễu ngắn, không bảo đảm loại hết tạp âm kéo dài hoặc TV. Cổng nhận câu lệnh sau âm báo hoặc chạm khi đang chờ dùng mic đã chạy. Từ b34, cần 4 khung giọng nói trực tiếp trong 6 khung gần nhất, khung hiện tại cũng là tiếng nói trực tiếp có AC RMS tối thiểu 24/32768; hangover hoặc DC không được tính. Pre-roll tăng lên 13 khung (260 ms) để giữ đầu câu. Chỉ gọi từ khóa mà chưa nói câu hỏi thì không mở socket; hết cửa sổ câu lệnh quay lại chờ.
- Handoff giới hạn 250 khung (5 giây / 160 KB PCM); deadline lạnh tổng 4 giây gồm mở socket, hello và mở đường phát. Chỉ sau hello hợp lệ + `listen.start` mới mã hóa/đẩy backlog theo thứ tự, có nhịp bắt kịp tối đa khoảng 3× realtime khi còn backlog. Không dùng `listen.detect` giả. Hết hạn, đầy bộ đệm, mất input hay hủy thì bỏ mẫu chưa gửi và đóng phiên, không retry ngầm. Lượt capture âm thanh sau trigger có đuôi im lặng thử 1,5 giây và giới hạn 15 giây đầu vào; giữ phần đầu đang chờ handshake trong cùng lượt. Khi backlog đã được gửi hết, màn hình hiện **Đang đợi phản hồi**; không tiếp tục nhận một lượt nói mới trong lúc đó. Đây không phải cấu hình VAD máy chủ đã nghiệm thu.
- Trong TTS, cấm uplink và bỏ mẫu khỏi đường thu; cuối TTS đợi con trỏ playback native và acoustic tail. Không gửi lại `listen.start` sau khi drain trọn lượt; đóng wire, xóa queue và đặt lại VAD, giữ recorder duy nhất để chờ câu tiếp. Không thấy kết thúc phản hồi trong 60 giây hoặc không xác nhận được drain sẽ thoát; không coi đó là im lặng. Màn khóa, lifecycle, ngừng stream, profile và lỗi focus có đường hủy.
- Cài đặt NDK 27.0.12077973 và CMake 3.22.1 để build. Kiểm APK thử b22: cả bốn ABI của VAD có ELF load segment 16 KB và APK qua kiểm tra ZIP alignment; **libopus hiện có vẫn có ELF load segment 4 KB**. Vì vậy không coi cả APK là hỗ trợ máy 16 KB.

## Kiểm tra native VAD trên máy phát triển

Chạy từ gốc repo với CMake 3.22.1+, Ninja và GCC/Clang host (Windows: MinGW-w64 GCC trên PATH):

```sh
cmake -S android/app/src/main/cpp -B build/vad-host -G Ninja -DROBOTAI_VAD_HOST_SMOKE=ON
cmake --build build/vad-host
ctest --test-dir build/vad-host --output-on-failure
```

Test dùng cùng mã C và danh sách nguồn WebRTC như bản Android, so sánh với API công khai trên một VAD độc lập, kiểm tra reset và tái hiện nhiễu ngắn bằng PCM tổng hợp. Không cần mic, mạng hoặc tệp ghi âm.

## Nghiệm thu trên máy thật còn thiếu

1. **Câu đầu và phiên mạng:** dùng chính hồ sơ muốn thử, người dùng kiểm soát mic. Mỗi điều kiện Wi‑Fi tốt/yếu thử ít nhất 20 câu tiếng Việt ngắn và 10 câu dài, có âm đầu nhỏ và ngắt quãng. Ghi tỉ lệ bỏ sót/cụt âm đầu, trigger → hello → lượt gửi → âm đầu trả lời (p50/p95 nếu mẫu đủ), timeout, ngữ cảnh sau phiên mới. Kiểm thêm mất mạng sau trigger rồi phục hồi không phát lại câu cũ.
2. **Nguồn kích hoạt:** ít nhất 10 phút/điều kiện im lặng, quạt, TV và người nói xa; và 20 lượt TTS với loa thường/Bluetooth. Ghi nhầm mỗi giờ, bỏ sót và liệu robot có tự đánh thức bởi chính TTS không. VAD không thể phân biệt lời TV với người nói.
3. **Quyền và thiết bị:** xác nhận ngừng khi Back, Tin nhắn, Cài đặt, Recents, khóa màn, cuộc gọi, thay route Bluetooth, thu hồi quyền/tắt mic OS. Xác nhận không mở lại khi Resume, hệ thống chỉ báo mic khớp trong Chờ nghe, PTT chạy sau khi tắt, và trạng thái không tạo transcript local. Kiểm Android page-size 16 KB riêng.
4. **Năng lượng:** trên cùng handset, khóa độ sáng/tần số quét, cùng Wi‑Fi/âm lượng và nhiệt độ đầu tương đương. Chạy xen kẽ, lặp ít nhất ba phiên 20 phút mỗi chế độ: Nghỉ thật / Chờ nghe không có tiếng / hội thoại chủ động theo kịch bản giống nhau. Dùng Android Power Profiler/Perfetto hoặc thiết bị đo nếu có; nếu thiếu rail chỉ báo CPU, thời gian mic, byte mạng và nhiệt độ như đại lượng thay thế. Không suy ra phần trăm pin từ test giả lập.

Đây là thử nghiệm foreground Android; không phải kết quả thử mic thật, máy chủ thật, wake từ màn khóa, hay đo pin. Tham chiếu: [WebRTC VAD](https://webrtc.googlesource.com/src/+/refs/heads/main/common_audio/vad/include/webrtc_vad.h), [Android Power Profiler](https://developer.android.com/studio/profile/power-profiler), [Android 16 KB](https://developer.android.com/guide/practices/page-sizes).

## Kết thúc câu hỏi do client quyết định (b33)

- Home wake, chạm để nói trên Home và lượt nói tiếp dùng VAD cục bộ. Khi bắt đầu lượt, wire gửi `listen.start` với `mode=manual` (cùng giao thức kết thúc chủ động như giữ để nói trong Chat); state machine nội bộ vẫn là auto để giữ phụ đề, đóng uplink khi TTS, đợi drain và nghe câu tiếp trên cùng phiên.
- Sau 75 khung yên lặng hoặc giới hạn 750 khung, khoá đầu vào; gửi hết khung Opus hoàn chỉnh theo thứ tự rồi gửi đúng một `listen.stop` của cùng phiên. Không tự gửi lại khi đã huỷ hoặc chưa có dữ liệu. Lượt mới chỉ mở sau VAD mới và playback drain đã xác nhận. Không chỉnh ngưỡng VAD, không thay model từ khoá.
- Log `input_sealed -> input_drained -> listen_stop_queued -> stt_accepted -> first_reply_packet` tách quyết định đầu cuối ở client và phản hồi server. Queued không chứng minh server đã nhận. Đo trên máy chủ thật vẫn cần kiểm thử.
- Chat giữ để nói và Call auto thông thường không đổi mode. Test loopback thử server chỉ trả lời sau stop, hai lượt liên tiếp cùng socket, hủy trước endpoint, và đường post-keyword native giả.

### B35: loại câu ảo ngắn và trạng thái chờ ASR

- B34 vẫn có đoạn nhiễu được VAD nhận trực tiếp ngay cả khi người dùng cho biết chưa nói. B35 yêu cầu 10 khung trực tiếp có tín hiệu AC trong 18 khung gần nhất (200 ms / 360 ms, khung hiện tại trực tiếp), áp dụng post-keyword, chạm khi đang armed và câu tiếp. Pre-roll 20 khung (400 ms), ring tối đa 22 khung để giữ đầu câu; foreground VAD cũ không đổi.
- Khi queue đã drain và gửi endpoint, UI hiện Đang nhận diện, chưa phải Đang nghĩ. Khi nhận STT không rỗng mới hiện Đang nghĩ; nếu TTS đến trước thì chuyển Đang trả lời. Sau 10 giây không STT hoặc TTS, hủy wire và trở lại trạng thái chờ, ghi recognition_timeout. Không khẳng định ASR đã nhận hay server đã xử lý chỉ vì listen.stop được xếp thành công.
- Đây là tuning và giới hạn UX có test fixture, chưa phải bằng chứng thiết bị thật hoặc tỷ lệ kích nhầm đã đạt. Đo lại câu ngắn, tiếng nói ngay sau cue, gọi lại, tap khi armed và tiếng nền trước khi merge.
