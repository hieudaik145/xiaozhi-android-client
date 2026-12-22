# RobotAI · Home giọng nói trước

## Sử dụng

- Mở app vào màn robot. Lần chạm đầu chỉ hiện **Tin nhắn** và **Cài đặt**; không bắt đầu/dừng mic hoặc thay phụ đề. Khi thanh đã hiện, chạm mặt robot để nghe tiếp hoặc dừng; chạm vùng trống để ẩn thanh. Có nhãn điều khiển cho trình đọc màn hình.
- Tin nhắn và Cài đặt mở màn riêng. Màn Tin nhắn vẫn có các hội thoại, tìm kiếm cũ và tìm trong nội dung tin nhắn lưu trên máy; hội thoại dịch vụ cũ chỉ đọc. Về robot luôn ở trạng thái nghỉ; không bật mic lại. Back ở màn đang thu âm dừng phiên; chỉ truyền Back bình thường khi trạng thái đã an toàn và thanh đã ẩn.
- Vào **Thiết lập Xiaozhi** để chọn hồ sơ dành riêng cho màn robot, kích hoạt OTA hoặc cấu hình WebSocket thủ công. Việc chọn hồ sơ, cấp quyền mic hoặc quay lại từ Cài đặt không tự mở mic. Tùy chọn **Tự nghe khi mở app** mặc định tắt. Nếu đã bật, chỉ lượt khởi tạo app ở tiền cảnh khi hồ sơ đã chọn còn hợp lệ và Android đã cấp quyền mới được tự nghe; app không hỏi quyền trong lúc tự mở. Chọn hồ sơ khác sẽ cần bật lại tùy chọn này. Nếu thay đổi địa chỉ, token hoặc định danh kết nối của hồ sơ đang chọn, app lưu tắt tự nghe trước khi ghi thay đổi hồ sơ. Nếu việc tắt không lưu được, app giữ nguyên cấu hình. Đổi tên đơn thuần không hủy tùy chọn.
- Cùng bảng màu Signal được dùng cho chat, kho chỉ đọc, tìm trong tin nhắn và ngữ cảnh mở từ màn Tin nhắn của robot. Không đổi tùy chọn giao diện toàn app hay luồng gửi/nhận; lối vào độc lập vẫn dùng giao diện cũ.

## An toàn và tài nguyên

- Màn robot sở hữu một phiên kết nối. Khi chạm nghỉ, mở trang khác, app xuống nền, mất quyền hoạt động do gián đoạn âm thanh, hoặc hồ sơ thay đổi, app hủy lượt đang mở, dừng recorder/phát và đóng WebSocket. Rời màn robot phải chờ dừng thành công; không dùng câu “Không thu âm” khi kết quả dừng chưa xác minh được. TTS vẫn theo cơ chế luân phiên cũ: “Không gửi tiếng” không đồng nghĩa mic phần cứng đã tắt.
- Không service nền, wake word, giữ kết nối khi nghỉ, vòng polling giọng nói ở trạng thái nghỉ hoặc ép màn hình lên tần số quét cao. Trạng thái nghỉ không chạy hoạt ảnh lặp. Flutter ServicesBinding nhận lifecycle chuẩn, không ghi đè handler của kênh lifecycle.
- **Chưa có hẹn giờ nghỉ do im lặng.** Số 30 giây là đề xuất thiết kế, không phải tính năng đã bật. Chưa có tín hiệu phân biệt đáng tin cậy giữa lời nói dài và thiếu STT cuối câu; không ngắt một lượt chỉ vì thiếu STT. Chưa đo pin, mic, audio routing hoặc WSS bằng thiết bị/máy chủ thật.
- Lịch sử chỉ bắt đầu khi nhận được STT người dùng hợp lệ trong phiên đang mở. Tin đầu được ghi cùng khi tạo hội thoại; các lượt sau dùng đúng hội thoại theo ID hồ sơ, không tự gán sang hồ sơ khác. Nếu không có STT, im lặng, hoặc chỉ có câu trả lời từ máy chủ, không tạo thread mới. TTS có thể hiện ở ô phụ đề khi có metadata nhưng chỉ lưu dưới lượt người dùng đã được chấp nhận. Không thêm log nội dung hay lưu tùy chọn giả.
- Kiểm trên Android thật trước khi chốt nghiệm thu: quyền mic/capture khi khóa máy, chuyển nền, Bluetooth/audio focus, vài lượt dài với server, chuyển từ voice sang Kiểm tra kết nối, và theo dõi pin/tần số CPU qua phiên nghỉ. Bản debug trên máy phát triển không thay thế nghiệm thu native.

## Render Flutter tái tạo

Kiểm thử nội bộ có opt-in: chạy `test/voice_home_render_evidence_test.dart` với ba tùy chọn `--dart-define`: `ROBOTAI_HOME_EVIDENCE_DIR` trỏ đến thư mục riêng đã tồn tại, `ROBOTAI_HOME_EVIDENCE_FONT` trỏ đến font hỗ trợ tiếng Việt và `ROBOTAI_HOME_EVIDENCE_ICONS` trỏ đến `materialicons-regular.otf` trong Flutter SDK. Fixture render UI Flutter thật nhưng dùng service giả, không đọc hồ sơ thật, mic, Android hoặc máy chủ. Máy CI thông thường không ghi ảnh.

## Giữ để nói trong Tin nhắn

- **Giữ để nói** hoặc chọn **Chạm để nói**. Chỉ khi thấy **Đang thu âm** mới có thể nói; nhả tay trong lúc **Đang mở mic** sẽ hủy. Nếu dùng cách chạm, chọn **Kết thúc lượt nói** hoặc **Hủy**. Có thao tác chạm riêng để không cần mô phỏng một cử chỉ giữ bằng trình đọc màn hình.
- Khi đang giữ, vuốt lên để đánh dấu hủy, rồi thả. Về màn trước, đổi hồ sơ, xuống nền hoặc chuyển sang bàn phím giữa lượt đều chặn khởi động mic muộn và không tạo lượt gửi mới. Nếu thu rồi, các khung đã truyền trước lệnh hủy không thể thu hồi. Kết thúc khi chưa có khung âm thanh đưa vào WebSocket sẽ hủy lượt rỗng.
- Bản chép lời STT của lượt đã gửi có thể xuất hiện sau khi chuyển sang bàn phím. App chỉ nhận một bản trong cửa sổ cục bộ tối đa 20 giây, đóng khi có lượt mới, đổi màn, hồ sơ hoặc kết nối. Giao thức không có ID lượt cho STT, nên không thể luôn phân biệt gói rất muộn không có dấu hiệu nhận dạng.
- `test/chat_push_to_talk_test.dart` tái tạo ảnh PTT với cùng ba tùy chọn font/thư mục ở trên. Kiểm thử Flutter dùng recorder giả; cần xác nhận âm thanh/chuyển trạng thái và TalkBack trên Android thật trước nghiệm thu.

## Biểu tượng Signal và khởi động Android

- Mark RobotAI là visor hình học hai mắt cyan trên nền navy, không có chữ bên trong. Android dùng PNG theo mật độ ở bản cũ, adaptive icon ở API 26+ và lớp đơn sắc ở API 33+ nếu launcher bật hỗ trợ. Tên dưới icon vẫn là **AI-LHHT**; package và khóa ký không đổi.
- Android 24–30 và 31+ dùng cùng mark với các tài nguyên phù hợp cho splash của mỗi phiên bản. Flutter dùng cùng ngôn ngữ thị giác lúc khởi tạo Home, không thêm hiệu ứng lặp. Spinner chức năng ở các màn khác không đổi.
- Previews launcher là tài nguyên lấy từ APK và áp mask trung tính để so sánh; không phải ảnh launcher sau khi cài. Nên kiểm tra cold start và icon thường/themed trên thiết bị Android ở bước nghiệm thu.
