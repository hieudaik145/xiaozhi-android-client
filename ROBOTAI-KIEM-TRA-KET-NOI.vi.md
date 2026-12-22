# Kiểm tra kết nối Xiaozhi (Android debug 2.0.10+12)

Trong **Cài đặt → Xiaozhi**, chọn **Kiểm tra kết nối** ngay trên hồ sơ đã lưu. App thử một kết nối WebSocket, gửi `hello` chuẩn và kiểm tra gói `hello` trả về có phiên hợp lệ. Kiểm tra này không mở mic, gửi tin, kiểm tra ghép thiết bị, gọi OTA hoặc thay đổi hồ sơ. **Kết nối được không đồng nghĩa với chat hoặc thoại đã hoạt động.**

- App phân biệt địa chỉ không hợp lệ, HTTP từ chối trước khi mở WebSocket, máy chủ đóng WebSocket trước `hello` với mã từ chối hoặc vi phạm chính sách, lỗi TLS xác định được, yêu cầu hết thời gian và WebSocket đã mở nhưng thiếu hoặc sai gói `hello`. Nếu không xác định được nguyên nhân mạng, app báo không kết nối được thay vì đoán lỗi DNS. Kết quả bị từ chối không tự động suy ra rằng thiết bị chưa ghép.
- Bấm **Dừng kiểm tra** nếu không muốn đợi. Thời hạn mở kết nối và chờ `hello` dùng chung, không tự thử lại. App dọn kết nối khi đóng, đưa app xuống nền hoặc thay đổi hồ sơ; không hiển thị kết quả thuộc hồ sơ cũ.
- Nếu app đang mở hoặc kết thúc phiên Xiaozhi, hãy thoát cuộc trò chuyện/cuộc gọi rồi bấm kiểm tra lại; app không tự chạy lại. App không tạo kết nối kiểm tra thứ hai để tránh làm gián đoạn phiên đang chạy.
- Bản source công khai không đặt sẵn URL OTA. Đọc thông tin đã lưu để kiểm tra và không in địa chỉ, token, header, ID phiên, dữ liệu tự do hay lỗi thô ra log từ tính năng này.

## Khi kiểm tra trên máy Android

1. Chỉ dùng APK debug đã xác minh và cập nhật cùng package/chữ ký bằng `install -r`, không gỡ app hoặc xóa dữ liệu. Hồ sơ đã lưu được giữ.
2. Mở **Cài đặt → Xiaozhi → Kiểm tra kết nối** trên hồ sơ thử nghiệm. Kiểm tra câu xác nhận ghi rõ chưa thử ghép thiết bị hoặc chat/thoại.
3. Nếu muốn, thử nút dừng và mở lại. Không cần chụp/chép token hoặc thông tin nhận dạng, và không cần kích hoạt OTA lại chỉ để chạy kiểm tra.

Các kiểm thử phát triển chỉ dùng socket vòng lặp trên máy và dữ liệu tổng hợp. Chưa xác nhận trên điện thoại hoặc máy chủ thật từ bản này.
