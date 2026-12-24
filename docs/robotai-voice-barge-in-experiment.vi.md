# Ngắt lời bằng giọng (b40 thử nghiệm)

Bản b39 giữ ngắt lời bằng chạm. Nhánh b40 không bật tự động ở release; chỉ debug build có `ROBOTAI_EXPERIMENTAL_BARGE_IN=true`. Không thay đổi thiết kế Home.

## Luồng
- Đang nghĩ: có thể dùng VAD của mic đã sở hữu sau endpoint, chỉ ở foreground. Đang nói: chỉ native wake service ở trạng thái HELD, app đang hiện và AEC Android xác nhận có quyền điều khiển + enabled trên đúng AudioRecord. Không mở mic thứ hai. Thiếu AEC hoặc app mất foreground: ngắt bằng chạm vẫn hoạt động.
- Held PCM đi vào nhánh VAD riêng tại máy (không đưa vào encoder/uplink); 12/18 frame direct speech, AC RMS >=200, pre-roll ngắn. Candidate -> `abort` và flush player b39 -> xác nhận lời nói tiếp sau khi loa dừng. Giữ tối đa 1,2s overlap trong RAM; chỉ chuyển lên server sau VAD lời nói mới; hết 1,2s chưa xác nhận thì xóa. Dừng phiên, mất foreground, đổi route, mất AEC hoặc lỗi detector không được tự mở mic hoặc gửi overlap.
- Mic thường (không qua native wake service) chỉ thử ngắt bằng giọng khi đang nghĩ, chưa hỗ trợ loa đang phát vì không có bằng chứng AEC trên recorder plugin.
- Log debug: `bargeAecReady`, `bargeAecUnavailable`, `bargeCandidate`, `bargeAbortReady`, `bargeConfirmed`, `bargeExpired`. Chỉ tên event, frame count, thời gian tương đối. Không lưu PCM/transcript/URL/token.

## Giới hạn và nghiệm thu
AEC enabled không chứng minh khử vọng tốt. AudioTrack của app dùng STREAM_MUSIC nên tùy thiết bị có thể không được AEC sử dụng làm tham chiếu. VAD không phân biệt người nói/TV/echo. B40 là thử nghiệm, không phát hành mặc định. Nếu tự ngắt vì tiếng robot thì phải tắt experimental và cải thiện AEC/near-end detector, không hạ ngưỡng bừa. Khi nói quá ngắn và dừng trước khi loa tắt, chỉ dừng câu cũ và đợi nói tiếp; không gửi câu rỗng. Nếu user nói câu mới rất chậm sau false trigger, phần overlap cũ đã hết hạn; một câu bắt đầu trong cửa sổ gần có thể còn residual echo. Cần đo thực tế.

Test HieuAgent với loa 30/60/90%, ít nhất 10 lần robot nói mà user im (không tự ngắt), 10 lần user nói chen một câu đủ dài và kiểm tra STT giữ từ đầu, 5 lần ngắt lúc nghĩ; lặp qua tai nghe/Bluetooth nếu dùng. Chỉ thử app foreground trước. Đo candidate->abort/local silence->mic ready, không claim chính xác qua test giả lập. Kiểm tra câu hỏi tiếp theo tham chiếu ngữ cảnh, không gọi từ khóa lại. Không có turn ID/abort ACK phía Xiaozhi nên vẫn cần kiểm tra server thực tế.
