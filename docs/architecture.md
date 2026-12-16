# Kiến trúc

## Luồng dữ liệu

```mermaid
sequenceDiagram
  participant D as ESP32-S3
  participant M as Mosquitto
  participant B as Backend (N replica)
  participant P as PostgreSQL
  participant A as App Flutter
  D->>M: PUBLISH copd/patient1/data (user "device", chỉ được ghi)
  M->>B: $share/backend/copd/+/data (mỗi bản tin chỉ tới 1 replica)
  B->>B: validate payload, chuẩn hoá số đo
  B->>P: tìm devices.device_id -> patient_id
  B->>P: INSERT sensor_data (+ alerts_log nếu có cảnh báo)
  A->>B: GET /api/my/latest (JWT)
  B->>P: SELECT ... WHERE patient_id = (được phép)
  B-->>A: số đo mới nhất
```

## Thành phần

| Thành phần | Công nghệ | Ghi chú vận hành |
|---|---|---|
| Backend | Node.js 22, Express, `pg`, `mqtt`, `prom-client` | Stateless → scale ngang. `/health` (liveness), `/ready` (readiness, kiểm tra DB), `/metrics`. Graceful shutdown khi SIGTERM. Log JSON 1 dòng. |
| Database | PostgreSQL 17 | Schema quản lý bằng migration SQL đánh số (`backend/migrations`), chạy qua `schema_migrations` + advisory lock. |
| Broker | Eclipse Mosquitto 2 | Không cho kết nối ẩn danh. ACL: thiết bị chỉ ghi, backend chỉ đọc. |
| Reverse proxy | Nginx (compose) / ingress-nginx (K8s) | Rate limit, chặn `/metrics`, header bảo mật, điểm gắn TLS. |
| Giám sát | Prometheus, Grafana, Alertmanager, postgres-exporter | Dashboard + alert provision sẵn bằng file. |

## Quyết định thiết kế

**Bỏ Supabase, tự host PostgreSQL.** Đồ án gọi Supabase qua SDK. Bản này dùng `pg` trực tiếp
sau một tầng repository (`backend/src/repo.js`), để: (1) chạy được on-premise/trung tâm dữ liệu khách hàng,
(2) kiểm soát backup/restore, (3) route không phụ thuộc DB nên test được bằng repo giả lập.

**Shared subscription MQTT.** Đồ án chạy 1 tiến trình. Khi chạy nhiều replica, nếu mỗi replica đều subscribe
`copd/+/data` thì mỗi bản tin bị lưu N lần. `MQTT_SHARED_GROUP` chuyển sang `$share/<group>/...` để broker
chia bản tin cho các replica → scale ngang được, có HPA.

**Migration chạy trước app.** Compose: service `migrate` chạy xong (`service_completed_successfully`) rồi
backend mới khởi động. K8s: initContainer; advisory lock bảo đảm nhiều pod cùng lúc không chạy trùng.

**Tách liveness / readiness.** DB chậm không làm K8s restart backend (liveness chỉ kiểm tra process),
nhưng pod bị rút khỏi Service cho tới khi DB trở lại (readiness).

**Mạng.** Compose có 2 network: `edge` (nginx, backend, mosquitto) và `data` (`internal: true`, chỉ
postgres + backend + exporter) → DB không có cổng public và không ra được internet. K8s dùng NetworkPolicy
default-deny tương đương.

## Schema

`hospitals`, `patients`, `hospital_patient_links`, `app_users`, `devices`, `sensor_data`, `alerts_log`,
`appointments`, `app_activity_logs` — suy ra từ code gốc, thêm khoá chính/ngoại, ràng buộc CHECK cho role và
trạng thái lịch hẹn, index `(patient_id, timestamp DESC)` cho truy vấn lịch sử.
