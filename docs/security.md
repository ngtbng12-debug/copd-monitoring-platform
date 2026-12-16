# Bảo mật

## Lỗ hổng trong code gốc và cách xử lý

| # | Lỗ hổng | Mức độ | Xử lý | Test chứng minh |
|---|---|---|---|---|
| 1 | `GET /api/latest`, `/api/history`, `/api/alerts` trả dữ liệu sức khoẻ **không cần đăng nhập** | Nghiêm trọng | Gỡ endpoint; mọi API dữ liệu đi qua `requireAuth` + kiểm tra quyền theo bệnh nhân | `api.test.js` "API dữ liệu bệnh nhân bắt buộc đăng nhập", e2e bước 2 |
| 2 | Đăng ký với `role: "admin"` được chấp nhận | Nghiêm trọng | Chỉ cho đăng ký `patient`, `family`, `hospital` | "không thể tự đăng ký quyền admin" |
| 3 | `APP_JWT_SECRET` có giá trị mặc định trong code | Cao | Bắt buộc `JWT_SECRET` ≥ 32 ký tự, thiếu thì không khởi động; dùng `jsonwebtoken` HS256 | `security.test.js` |
| 4 | Mật khẩu băm SHA-256 một vòng | Cao | scrypt (N=16384) + salt ngẫu nhiên, so sánh `timingSafeEqual`; độ dài tối thiểu 8 | `security.test.js` |
| 5 | Bệnh viện cập nhật được lịch hẹn của bệnh viện khác | Trung bình | Giới hạn `UPDATE ... WHERE hospital_id = <của user>` | "bệnh viện chỉ cập nhật được lịch hẹn của mình" |
| 6 | Thiết bị chưa gán → ghi dữ liệu vào "bệnh nhân mới nhất" | Cao (toàn vẹn dữ liệu y tế) | Bỏ fallback; chỉ ghi khi thiết bị được gán hoặc `DEFAULT_PATIENT_ID` cấu hình tường minh | "thiết bị chưa gán thì không ghi dữ liệu" |
| 7 | MQTT broker công khai, không xác thực | Nghiêm trọng | Mosquitto riêng, `allow_anonymous false`, ACL theo user | e2e bước 2 (publish ẩn danh bị từ chối) |
| 8 | Mật khẩu WiFi, API key viết cứng trong firmware | Cao | Tách ra `secrets.h` (gitignore), gitleaks trong CI | job `secrets-scan` |
| 9 | Kiểm tra "mật khẩu đã có người dùng" quét toàn bộ user | Trung bình (lộ thông tin + DoS) | Gỡ bỏ | — |
| 10 | Lỗi DB (`error.message`) trả thẳng cho client | Thấp | Error handler chung, trả `INTERNAL_ERROR`, log chi tiết phía server | — |
| 11 | Quyền lấy từ token nếu DB lỗi | Trung bình | Luôn đọc user từ DB; token chỉ chứa `user_id`, `email`, `role` | — |
| 12 | Không giới hạn số lần thử đăng nhập | Trung bình | Rate limit 2 lớp: Nginx + `express-rate-limit`; metric + alert brute-force | — |

## Phòng thủ nhiều lớp

- **Mạng:** DB nằm trên network `internal`, không có port public; K8s NetworkPolicy default-deny;
  Ansible bật ufw (chỉ 22/80/443/1883), fail2ban, SSH chỉ dùng key.
- **Container:** user không phải root, `read_only` root FS, `cap_drop: ALL`, `no-new-privileges`,
  giới hạn CPU/RAM; K8s Pod Security `restricted`, `seccompProfile: RuntimeDefault`.
- **Ứng dụng:** helmet, CORS cấu hình được, giới hạn body 100 KB, validate payload MQTT và tham số.
- **Chuỗi cung ứng:** `npm audit`, Trivy (image + IaC), gitleaks, image pin version, Dependabot cập nhật dependency hằng tuần.
- **Bí mật:** chỉ nằm trong `.env` (chmod 600) / K8s Secret; script sinh ngẫu nhiên; không có giá trị mặc định dùng được.
- **Kiểm toán:** `app_activity_logs` ghi đăng nhập, xem lịch sử, SOS, gán thiết bị, cập nhật lịch hẹn.

## Việc nên làm tiếp

- TLS cho MQTT (cổng 8883) và HTTPS (cert-manager / certbot).
- Refresh token + thu hồi token khi đăng xuất.
- Mã hoá backup và lưu off-site.
