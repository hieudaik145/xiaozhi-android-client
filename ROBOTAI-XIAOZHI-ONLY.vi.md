# RobotAI Android v1: chỉ Xiaozhi (2.0.9+11)

**Tạo chat, gửi tin và gọi thoại chỉ có Xiaozhi.** Cài đặt còn hai mục Chung và Xiaozhi. Hỗ trợ kích hoạt OTA và WebSocket thủ công.

## Kết nối máy chủ của bạn

- Vào **Cài đặt → Xiaozhi → Kích hoạt qua OTA**, nhập URL HTTPS do quản trị viên cung cấp. Bản source công khai không đặt sẵn máy chủ. Khi có mã, nhập mã trên trang quản trị của chính máy chủ rồi quay lại app để lưu hồ sơ.
- Nếu đã có địa chỉ WebSocket hợp lệ, dùng **Thêm dịch vụ**. Nếu cần token, nhập trong app và dùng WSS. Không thêm token, địa chỉ nội bộ hay dữ liệu kiểm thử thật vào Git.
- Bản build riêng có thể điền trước địa chỉ bằng `--dart-define=ROBOTAI_XIAOZHI_OTA_URL=<https-ota-endpoint>`. Không dùng giá trị riêng tư trong CI chạy công khai.

## Lịch sử Dify và MiniMax

- Hai dịch vụ đã dừng trong app: không có cài đặt, tạo mới, nhập tin, gửi ảnh, thử lại hay đặt lại ngữ cảnh. Chat cũ không chuyển sang Xiaozhi. Tên và nội dung cũ vẫn tìm và mở được từ Tin nhắn; màn hình ghi rõ **Cuộc trò chuyện cũ chỉ đọc**.
- Ảnh đã lưu được mở từ file cục bộ. Nếu thiếu file, app hiển thị thông báo và không tải lại từ mạng.
- Giữ kiểu `dify`/`minimax` và tham chiếu hồ sơ để đọc được lịch sử. Mở chat cũ không sửa bản ghi, đánh dấu đã đọc, xóa hay đổi ghim. Thao tác trên chat Xiaozhi không chuẩn hóa lại JSON của hàng lưu trữ cũ.
- Nâng cấp không tra cứu, chuyển đổi hoặc xóa hồ sơ hay khóa Dify/MiniMax. Không cần xuất khóa hoặc xóa dữ liệu.

## Kiểm thử

Kiểm thử offline dùng kho mẫu chứa Xiaozhi, Dify và MiniMax: tìm chat lưu trữ, đọc ảnh cục bộ, xử lý ảnh đã mất, mở lại app, thêm/ghim chat Xiaozhi và đối chiếu nguyên văn các bản ghi cũ. Fixture chặn truy cập khóa cũ và mọi HTTP trong luồng đọc lịch sử. Xem [lệnh kiểm tra](ROBOTAI-BASELINE.vi.md#kiểm-tra-mã-nguồn-hiện-tại). iOS/macOS chưa được kiểm thử thiết bị.
