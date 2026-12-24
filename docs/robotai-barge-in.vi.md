# Ngắt lời trên Home (b39)

- Khi đang nhận diện, nghĩ hoặc phát câu trả lời (sau khi lượt nói cũ đã gửi xong), chạm mặt robot để ngắt. Chạm vùng nền vẫn chỉ hiện/ẩn điều khiển.
- Dừng phát tại máy (vô hiệu hóa hàng đợi cũ, giải phóng player), gửi `abort` trên WebSocket hiện tại, giữ mic chặn uplink; sau xác nhận dừng và khoảng đệm 120 ms mở chờ câu mới. Không cần gọi lại từ khóa.
- Chỉ khi VAD chấp nhận câu mới mới gửi `listen.start` và PCM, sau đó `listen.stop`. Loại bỏ phản hồi cũ, kể cả binary/tts.stop/STT, cho tới STT không rỗng sau khi câu mới đã gửi. Protocol hiện không có turn ID/abort ACK nên STT/TTS cũ đến sau STT mới vẫn không thể phân biệt tuyệt đối; cần kiểm thử HieuAgent riêng. Không khẳng định server đã hủy chỉ vì client gửi abort.
- Stop, chuyển màn, đổi cấu hình, mất kết nối: hủy thế hệ hiện tại, không mở lại mic muộn. Native lock wake giữ một recorder; hold -> followup, không tạo recorder thứ hai.
- VAD thông thường không chạy để tự ngắt trong lúc phát loa. Ngắt bằng giọng cần đo AEC trên thiết bị và từng đường audio; chưa bật trong b39.

## Kiểm thử
Fixture WebSocket loopback: đang nghĩ/đang nói, một abort duy nhất khi nhấn lặp, dữ liệu cũ bị bỏ, không uplink lúc chờ, câu sửa cùng session, lock controller chuyển hold/followup. Các test không chứng minh thời gian im loa thật hoặc HieuAgent chấp nhận abort trong mọi trạng thái. Kịch bản máy thật: hỏi câu dài, chạm ngắt khi nói và khi nghĩ, đợi Mời bạn nói tiếp rồi nói "Không, ý mình là Đà Nẵng"; đối chiếu STT, phản hồi và hỏi tiếp tham chiếu ngữ cảnh. Đo khoảng chạm -> loa im, chạm -> mic sẵn sàng, STT -> TTS. Không ghi audio/transcript/token tự động.
