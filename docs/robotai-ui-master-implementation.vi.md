# RobotAI UI Master v1.1: triển khai và kiểm chứng

## Phạm vi và nguồn thiết kế

Nguồn thiết kế đã duyệt có SHA-256 `4e21208bff4353ae43ef703f4d20aa284502251dd6fe029a814991367e9c345b`. Bản công khai [`robotai-ui-master-prototype.vi.html`](robotai-ui-master-prototype.vi.html) giữ layout, route ID và logic của v1.1; đổi tên hồ sơ fixture thành tên chung, cập nhật trạng thái triển khai và bổ sung hợp đồng hai cách kích hoạt độc lập (b31). SHA-256 bản công khai: `ca7a8199358f8758eb52ed8685176dd70ee0c82ccb6747f95401ffcdb26e3565`. Tài liệu này mô tả mã triển khai, không coi prototype mô phỏng là ảnh ứng dụng. Nhánh triển khai dựa trên đầu PR #8 `068afeb6a73652a48336d5f5aa30cdfc22a759e8`.

- Home ưu tiên giọng nói, khuôn mặt Signal Face và phụ đề thật từ STT/TTS. Chạm màn hình chỉ hiện/ẩn điều khiển, **không tự bật mic**.
- Tin nhắn, Cài đặt, hồ sơ, OTA, sửa/xóa và kiểm tra kết nối đều điều hướng toàn màn hình. Không dùng hộp thoại để điều hướng.
- Nền tối/sáng dùng chung token và thành phần; Home/gọi thoại giữ nền tối. Chữ lớn được cuộn; vùng chạm tối thiểu 48dp. Chế độ giảm chuyển động tôn trọng cả cài đặt hệ thống.
- Mở ứng dụng, chọn hồ sơ, cấp quyền, lưu cài đặt hoặc trở về Home không tự tạo phiên nghe. Cần thao tác bắt đầu rõ ràng. Khi không được hỗ trợ, nút mic bị vô hiệu hóa.
- OTA thành công lưu cấu hình an toàn, sau đó người dùng chọn **Dùng trên màn robot**. Không thay đổi token/địa chỉ để "sửa" lỗi kiểm chứng.

## Cài đặt hội thoại

| Cài đặt | Mặc định / giới hạn | Ý nghĩa |
|---|---|---|
| Chạm để nói | Luôn có trên khay Home | Độc lập với từ khóa; chạm khuôn mặt chỉ mở khay, không mở mic. |
| Cho phép gọi bằng từ khóa | Bật lựa chọn; chưa bật mic | Cần bấm **Bật chờ gọi** trên Home. Migrate `start=touch` thành tắt; `start=keyword` thành bật. Không phải công cụ sửa từ khóa tùy ý. |
| Sau khi trả lời | Nghe câu tiếp | Có thể đổi thành Chờ gọi lại (một lượt). |
| Chờ câu tiếp | 15 giây; chọn 5/10/15/30 | Chỉ bắt đầu sau khi bộ phát xác nhận **âm thanh đã phát hết**, không tính từ riêng `tts.stop`. |
| Gọi khi khóa màn | Tắt | Chỉ hiệu lực khi tùy chọn từ khóa bật và người dùng đã bật phiên chờ. Khi từ khóa tắt, hiển thị không hoạt động; không mất lựa chọn khóa màn đã lưu. |
| Âm báo sẵn sàng | Bật | Âm báo sau khi nhận từ khóa; tắt không thay đổi cửa sổ nhận lệnh. |
| Phụ đề | Bật | Chỉ nội dung STT/TTS được chấp nhận trong phiên hiện tại. Không đưa phụ đề vào thông báo khóa màn. |
| Giảm chuyển động | Tắt (vẫn theo hệ thống) | Có thể ép giảm chuyển động. Chờ từ khóa dùng biểu cảm tĩnh, khác trạng thái nghỉ tắt mic. |

Ba đồng hồ độc lập: phiên chờ từ khóa tối đa **10 phút** trong bản thử; lệnh đầu sau từ khóa tối đa **8 giây** để bắt đầu; cửa sổ nói tiếp theo cài đặt sau âm thanh phát hết. Bộ giới hạn lượt nói/mạng vẫn tồn tại để đóng an toàn khi phiên lỗi.

## Luồng và ranh giới an toàn

`Mic tắt → thao tác bắt đầu → chờ từ khóa tại máy → âm báo → VAD lệnh đầu → kết nối/hello → gửi câu hỏi → xử lý → phát câu trả lời → xác nhận phát hết → chờ câu tiếp tại máy → VAD câu tiếp → listen.start trên cùng phiên`.

Nếu chọn một lượt hoặc cửa sổ nói tiếp hết hạn: đóng kết nối; chế độ từ khóa quay về chờ từ khóa, chế độ chạm tắt mic. Không nối lại ngầm một phiên lỗi. Tắt mic, đổi hồ sơ, rời sang Tin nhắn/Cài đặt và thu hồi ngữ cảnh hợp lệ hủy thế hệ capture trước khi chờ tác vụ bất đồng bộ hoàn tất.

- Chờ câu tiếp chỉ VAD tại máy và bộ đệm PCM giới hạn; **không mã hóa Opus hay gửi âm thanh chờ**. Mạng giữ cùng kết nối đã xác thực trong cửa sổ hữu hạn, không tạo `hello` mới mỗi câu.
- Bắt đầu nói sát hạn được thêm một lần tối đa 200ms để hoàn thành quyết định VAD; nhiễu không thể gia hạn vô hạn. Khi đã nhận giọng nói, không dùng hạn im lặng để cắt câu đang nói.
- Bàn giao về mic sau phát âm thanh được giới hạn 2 giây; lỗi hoặc ACK đến trễ đóng an toàn, không phục hồi capture cũ.
- Âm thanh/phần TTS đến trễ đóng lại cổng mic và yêu cầu hàng rào phát hết mới. Resume công khai yêu cầu bằng chứng drain đúng phiên và revision hiện tại.
- Foreground-only: lifecycle vô hiệu hóa thế hệ Dart ngay; native còn kiểm tra keyguard/màn hình và ngữ cảnh ở từng lần đọc/gửi frame. Biến Activity "visible" cũ không được ghi đè quyền không nghe khi khóa màn.
- PTT vẫn thủ công: giữ bắt đầu, thả kết thúc, kéo để hủy; trạng thái chờ mở mic/kết thúc riêng, không dùng waveform giả. Thao tác dừng bằng bàn phím trả focus về điều khiển khuôn mặt.
- Lịch sử cũ Dify/MiniMax vẫn chỉ đọc; tìm kiếm offline không mở mạng. Xóa hồ sơ không xóa hội thoại cũ hoặc thiết bị trên server.

## Ma trận ảnh kiểm chứng

`test/robotai_master_evidence_test.dart` dựng **widget Flutter sản phẩm thật**, với service/quyền/nội dung giả được đánh dấu trong fixture. Không chụp lại HTML rồi nhận là ảnh ứng dụng.

| Route Flutter | Biến thể |
|---|---|
| Boot | loading |
| Home | off, keyword, listening, thinking, speaking, follow, error, no-profile, mic-permission, off-controls, keyword-controls, speaking-controls |
| Quyền | request, denied, permanent |
| Tin nhắn | normal, empty, deleted |
| Quản lý hội thoại | normal |
| Chat | text, ptt, starting, recording, finishing, missing, empty |
| Gọi | listening, thinking, speaking, off, muted, error |
| Tìm lịch sử | results, empty, idle |
| Ngữ cảnh tin nhắn | normal |
| Lịch sử cũ | normal, empty |
| Cài đặt | normal |
| Giọng nói | continuous, single, lock-enabled, keyword-disabled |
| Giao diện | dark, light |
| Hồ sơ | normal, empty |
| Chi tiết hồ sơ | selected, unselected |
| Chọn hồ sơ | home, chat, empty |
| OTA | entry, waiting, success, error |
| Form hồ sơ | add, edit, invalid |
| Kiểm tra kết nối | running, hello, http-error, closed, timeout |
| Xác nhận xóa | profile, conversation, failed |

Tổng 20 route Flutter / 68 biến thể + 11 biến thể stress (sáng, 320dp, chữ 200%) + 2 ảnh hồ sơ/chi tiết hồ sơ sáng 390dp. **Route thứ 21 là thông báo/màn khóa của Android**: ảnh Flutter không chứng minh được giao diện OS này. Không gọi 81 PNG là kiểm chứng 21 route trên điện thoại.

## Cách chạy kiểm chứng

```sh
flutter pub get --offline
flutter analyze --no-fatal-infos --no-fatal-warnings
flutter test --exclude-tags live --reporter expanded
flutter test test/robotai_master_evidence_test.dart \
  --dart-define=ROBOTAI_MASTER_EVIDENCE_DIR=<output-directory> \
  --dart-define=ROBOTAI_HOME_EVIDENCE_FONT=<Vietnamese-font-file> \
  --dart-define=ROBOTAI_HOME_EVIDENCE_ICONS=<MaterialIcons-Regular.otf>
flutter build apk --debug
```

Phải nạp font tiếng Việt cho cả AppBar, snackbar và boot; test mặc định Ahem không đủ để so sánh thị giác. Harness kiểm tra trạng thái đúng trước khi chụp, đặc biệt OTA success phải lưu hồ sơ thật trong kho giả và chọn đúng hồ sơ.

Test loopback kiểm tra nhiều câu trên một socket/session, không upload khi im lặng, drain thật của bộ phát giả, hạn nói tiếp, lời nói sát hạn, TTS đến muộn, dừng phiên, ACK treo/trễ, và lifecycle. Đây không phải phép đo pin, đánh giá tỷ lệ nhận sai từ khóa, hay thử server sản xuất.

## Giới hạn phải giữ rõ

- Cùng socket/session đã được kiểm tra bằng localhost; **chưa chứng minh server thật giữ ngữ cảnh hội thoại qua nhiều câu**. Backend có thể áp dụng chính sách riêng. Khi socket đóng, không tuyên bố nối lại giữ nguyên ngữ cảnh.
- Không tuyên bố đã kiểm tra âm thanh vật lý, khóa màn/notification OS, thiết bị 16KB, pin hoặc TalkBack vật lý chỉ từ unit/widget test.
- `ROBOTAI_WAKE_PHRASE` chỉ đổi nhãn theo mô hình đóng gói: mặc định công khai `Hey Robot`. Bản thử riêng có thể dùng nhãn khác sau khi đóng gói đúng mô hình và xác minh. Không suy ra chỉ đổi nhãn là nhận được từ khóa mới.
- Mô hình/asset có giấy phép chỉ nghiên cứu hoặc phi thương mại phải ở ngoài mã nguồn/APK công khai. Không gộp tệp trọng số, ghi âm, token, địa chỉ riêng hoặc APK vào PR.
- Cần kiểm tra lại trên handset với người dùng sẵn sàng trước khi ghi nhận nghiệm thu end-to-end. Không tự kích microphone hoặc server thật để tạo bằng chứng.

## Nhật ký QA

Bản đầu có ảnh AppBar dùng Ahem và fixture OTA success không hợp lệ. Các ảnh đó là **bằng chứng sơ bộ đã bị loại khỏi bộ so sánh cuối**, không được dùng để tuyên bố khớp mockup. Các bản sửa bổ sung font, assertion OTA, biểu cảm chờ từ khóa và regression vòng đời. Kết quả cuối phải gắn với đúng commit, lệnh, log và thư mục ảnh đã kiểm tra; xem ghi chú PR kèm bản build tương ứng.

### Mốc kiểm chứng trước định dạng cuối

Mã nguồn chức năng `48f3061` (patch 16) đã được chạy bằng Flutter 3.29.2 / Dart 3.7.2 trên Windows:

- Analyzer: không có lỗi biên dịch; dùng `--no-fatal-infos --no-fatal-warnings`, **không có nghĩa mọi cảnh báo lint đã được sửa**.
- Toàn bộ suite offline với `--exclude-tags live` và bật tất cả bộ ảnh: **322/322 đạt, không có test bị bỏ qua** trong lần chạy này. Không gọi OTA hoặc server thật.
- **119 PNG Flutter thực tế**: 75 master, 28 Home, 4 Call bổ sung, 5 PTT, 6 Settings, 1 ngày hội thoại. Không phải 119 màn hình độc lập; nhiều ảnh là biến thể hoặc kiểm tra hồi quy.
- Thư mục master đã thêm hai ảnh hồ sơ/chi tiết hồ sơ sáng 390dp; Call 320dp/chữ 200% có thanh điều khiển cố định và assertion vùng chạm nằm trong viewport.
- APK ARM64 debug đã build thành công ở mốc sớm hơn (patch 10), **không dùng kết quả đó thay cho build cuối**. Sau định dạng, cần chạy lại kiểm tra/build trên commit cuối và đính kèm receipt vào PR.

Bật toàn bộ bộ ảnh bằng các `--dart-define` thư mục riêng: `ROBOTAI_MASTER_EVIDENCE_DIR`, `ROBOTAI_HOME_EVIDENCE_DIR`, `ROBOTAI_CALL_EVIDENCE_DIR`, `ROBOTAI_PTT_EVIDENCE_DIR`, `ROBOTAI_SETTINGS_EVIDENCE_DIR`, `ROBOTAI_DATE_EVIDENCE_DIR`. Dùng font tiếng Việt và font biểu tượng cho `ROBOTAI_HOME_EVIDENCE_FONT`, `ROBOTAI_HOME_EVIDENCE_ICONS`, `ROBOTAI_CALL_EVIDENCE_FONT`, `ROBOTAI_CALL_EVIDENCE_ICONS`. Không đặt `ROBOTAI_XIAOZHI_OTA_URL` trong lần kiểm tra offline.

Mốc này không thay thế nghiệm thu trên điện thoại: notification Android, microphone/loa thật, khóa màn, ngữ cảnh nhiều lượt trên server, pin, TalkBack và 16KB vẫn phải ghi riêng kết quả hoặc trạng thái chưa kiểm chứng.

## Hai cách kích hoạt độc lập (b31)

- **Chạm để nói** luôn xuất hiện trong khay ẩn của Home. Chạm khuôn mặt chỉ hiện/ẩn khay. **Bật chờ gọi** là nút riêng, chỉ hiện khi tùy chọn từ khóa bật và mic đang tắt. Khi mic hoạt động, có nút **Dừng mic** riêng. Trong lúc đang xử lý/phát/chuyển trạng thái, nút nói vẫn hiện nhưng vô hiệu hóa để tránh hai lượt chồng nhau.
- Từ nghỉ: chạm mở recorder foreground hiện có; dùng cùng cài đặt nghe tiếp 5/10/15/30s, nhưng kết thúc về mic tắt. Tùy chọn từ khóa bật không tự chuyển phiên thủ công thành always-listening.
- Từ chờ từ khóa: chạm gửi `manualCommand` có request ID đến service đang sở hữu mic. Native chỉ chấp nhận khi ARMED, Activity có focus/visible, màn bật và chưa khóa, quyền/context/recorder còn hợp lệ. Chuyển thẳng COMMAND; không mở recorder thứ hai, không chờ tiếng báo 340ms. Một frame 20ms đang đọc tại biên chuyển trạng thái bị loại vì generation cũ, không tải đệm âm thanh trước thao tác.
- Chỉ báo **Mời bạn nói** xuất hiện sau khi sự kiện sở hữu đúng request đến và pipeline đã sẵn sàng. ACK và event được chờ tối đa 2s, có thể đến khác thứ tự. Stop, lifecycle mất foreground trong lúc bàn giao, callback cũ hoặc sự kiện trùng không mở lượt mới. Nếu từ khóa thắng cuộc đua trước, giữ đúng một lượt từ khóa hợp lệ.
- Cả hai cách đi qua VAD, handshake, buffer giới hạn, cổng upload và continuous-follow-up đã có; không đổi threshold, model, timing markers hay backend. Chờ im lặng vẫn không mở socket/gửi PCM. Thủ công trong phiên native kết thúc sẽ quay về phiên chờ từ khóa đã được bật trước đó.
- Test JVM `android/host-tests/RobotManualCommandGuardSmoke.kt` chạy predicate sản phẩm, không phải Android OS/AudioRecord thật. Test Flutter gồm migration, mounted Home, permission pending, native token/duplicate/race/lifecycle và loopback. Bộ master bổ sung 4 trạng thái + 2 ảnh Home 320dp/200% (81 ảnh tổng khi bật đầy đủ); cần xem ảnh thực tế trước khi nghiệm thu.
