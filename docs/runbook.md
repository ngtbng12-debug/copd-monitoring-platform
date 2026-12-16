# Runbook vận hành

Lệnh chẩn đoán nhanh:

```bash
./scripts/linux/healthcheck.sh
docker compose ps
docker compose logs --tail=100 backend
curl -s localhost:8080/health | jq
```

## backend-down
**Cảnh báo:** `BackendDown`. **Ảnh hưởng:** app không tải dữ liệu, dữ liệu MQTT không được lưu.
1. `docker compose ps backend` — trạng thái/health.
2. `docker compose logs --tail=200 backend` — tìm `Thiếu biến môi trường`, lỗi DB, OOM.
3. Thiếu config → sửa `.env` → `docker compose up -d backend`.
4. Lỗi sau khi deploy bản mới → `./scripts/linux/rollback.sh <tag trước>` (xem `.deploy-state`).
5. K8s: `kubectl -n copd describe pod -l app=backend`, `kubectl -n copd rollout undo deploy/backend`.

## postgres-down
1. `docker compose logs postgres` — thường gặp: hết dung lượng đĩa, file hỏng.
2. `df -h` — dọn: `docker system prune` (không có `-v`), xoá backup cũ.
3. Dữ liệu hỏng → dừng backend, `./scripts/linux/restore-db.sh backups/<file mới nhất>`.

## mqtt-disconnected
**Ảnh hưởng:** thiết bị vẫn gửi nhưng backend không nhận → mất dữ liệu đo.
1. `docker compose ps mosquitto`, `docker compose logs mosquitto` — tìm `not authorised`.
2. Sai mật khẩu → so `MQTT_BACKEND_PASSWORD` trong `.env`; đổi xong `docker compose up -d mosquitto backend`.
3. Backend tự kết nối lại mỗi 5 giây; xác nhận `curl localhost:8080/health` → `mqtt_connected: true`.

## device-silent
Thiết bị không gửi dữ liệu > 2 phút.
1. Kiểm tra nguồn/WiFi của ESP32 (OLED, Serial Monitor).
2. `docker compose logs mosquitto | grep -i device` — thiết bị có kết nối/bị từ chối?
3. Thiết bị gửi nhưng không có bản ghi → kiểm tra metric `copd_mqtt_messages_total{result="unassigned_device"}`: thiết bị chưa được gán bệnh nhân (bệnh nhân cần đăng nhập app hoặc bệnh viện gán thiết bị).

## high-error-rate / high-latency
1. Grafana → dashboard *COPD Platform Overview* → panel theo route để biết endpoint nào.
2. `docker stats` — CPU/RAM backend có chạm limit?
3. Truy vấn chậm: `docker compose exec postgres psql -U copd -c "SELECT query, calls, mean_exec_time FROM pg_stat_statements ORDER BY mean_exec_time DESC LIMIT 10"` (cần bật extension).
4. Tạm thời: K8s HPA tự scale; compose: `docker compose up -d --scale backend=3` (đã dùng shared subscription nên không trùng dữ liệu).

## brute-force
`BruteForceSuspected`: > 30 lần đăng nhập sai / 5 phút. Nginx và backend đều đã rate limit `/api/auth/`.
Tìm IP: `docker compose logs nginx | grep 'POST /api/auth/login' | awk '{print $1}' | sort | uniq -c | sort -rn | head`,
chặn ở firewall (`ufw deny from <ip>`).

## Backup / khôi phục

- Tự động: cron 02:00 (`scripts/linux/install-cron.sh`) hoặc Task Scheduler (`Register-ScheduledTasks.ps1`), giữ 7 ngày.
- Tay: `./scripts/linux/backup-db.sh`
- Khôi phục: `./scripts/linux/restore-db.sh backups/copd_YYYYMMDD_HHMMSS.sql.gz` (hỏi xác nhận, tạm dừng backend).
- Nên diễn tập khôi phục định kỳ trên máy khác và copy backup ra ngoài server (S3/NAS).

## Xoay vòng secret
1. Sinh giá trị mới, sửa `.env` (hoặc `secrets.env` của K8s).
2. `JWT_SECRET` đổi → mọi người dùng phải đăng nhập lại.
3. `MQTT_DEVICE_PASSWORD` đổi → phải nạp lại firmware với `secrets.h` mới.
4. `docker compose up -d` (hoặc `kubectl apply -k ...` — secretGenerator đổi tên secret nên pod tự rollout).
