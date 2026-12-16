# COPD Monitoring Platform

Hệ thống IoT cảnh báo sớm suy hô hấp cho bệnh nhân COPD, phát triển từ đồ án tốt nghiệp
*"Xây dựng hệ thống cảnh báo sớm suy hô hấp cho bệnh nhân COPD"* (ĐH Thủy Lợi, 2026)
thành một nền tảng **container hoá, có CI/CD, chạy được trên Kubernetes, có giám sát và script vận hành**.

> Đồ án gốc: ESP32-S3 + cảm biến (Flex, MAX30102, NTC10K) → MQTT công khai → backend Node.js 1 file
> deploy tay trên Render → Supabase → app Flutter.
> Bản này giữ nguyên chức năng nghiệp vụ, tập trung vào phần **DevOps / vận hành / bảo mật hệ thống**.

## Kiến trúc

```mermaid
flowchart LR
  subgraph Edge["Thiết bị / người dùng"]
    ESP[ESP32-S3<br/>Flex · MAX30102 · NTC]
    SIM[Simulator<br/>giả lập ESP32]
    APP[App Flutter<br/>bệnh nhân · người nhà · bệnh viện]
  end
  subgraph Platform["Docker Compose / Kubernetes"]
    MQ[(Mosquitto<br/>user/pass + ACL)]
    NG[Nginx / Ingress<br/>rate limit · chặn /metrics]
    BE[Backend Node.js<br/>N replica · shared subscription]
    PG[(PostgreSQL 17)]
    PR[Prometheus] --> GF[Grafana]
    PR --> AM[Alertmanager]
  end
  ESP -- MQTT 1883 --> MQ
  SIM -- MQTT --> MQ
  MQ -- "$share/backend/copd/+/data" --> BE
  APP -- HTTPS --> NG --> BE --> PG
  PR -. scrape /metrics .-> BE
```

Chi tiết: [docs/architecture.md](docs/architecture.md)

## Những gì đã làm thêm so với đồ án

| Hạng mục | Đồ án gốc | Bản này |
|---|---|---|
| Đóng gói | Chạy `node index.js` | Dockerfile multi-stage, non-root, read-only FS, healthcheck, tini |
| Môi trường | Render + Supabase (SaaS) | Tự host toàn bộ: PostgreSQL, Mosquitto, Nginx bằng docker compose hoặc Kubernetes |
| CI/CD | Không có | GitHub Actions: lint → unit test → audit → gitleaks → Trivy → build → E2E → push GHCR → deploy có duyệt; kèm `Jenkinsfile`, `.gitlab-ci.yml` |
| Kubernetes | Không có | Kustomize base + overlay dev/prod, HPA, PDB, NetworkPolicy, Pod Security `restricted`, probe, rolling update zero-downtime |
| Giám sát | Không có | `/metrics` Prometheus, dashboard Grafana, 9 alert rule (backend down, mất MQTT, thiết bị im lặng, brute-force...) |
| Tự động hoá | Không có | Script bash + PowerShell: sinh secret, deploy có rollback, backup/restore DB, health check, cron/Task Scheduler; Ansible dựng & hardening VM Ubuntu |
| Kiểm thử | Không có | 17 unit/API test + E2E test toàn hệ thống (MQTT → DB → API) |
| Bảo mật | 8 lỗ hổng (xem dưới) | Đã vá, có test chứng minh: [docs/security.md](docs/security.md) |

### Lỗ hổng tìm thấy trong code gốc và đã vá

1. `/api/latest`, `/api/history`, `/api/alerts` **không cần đăng nhập** → ai biết `patient_id` cũng đọc được dữ liệu sức khoẻ.
2. Bất kỳ ai cũng **tự đăng ký được role `admin`**.
3. JWT secret có **giá trị mặc định viết cứng** trong code.
4. Mật khẩu băm **SHA-256 một vòng** → đổi sang scrypt.
5. Bệnh viện A **sửa được lịch hẹn của bệnh viện B**.
6. Thiết bị chưa gán thì dữ liệu được ghi vào **"bệnh nhân mới tạo gần nhất"** → sai hồ sơ y tế.
7. Dùng **MQTT broker công khai** (`broker.emqx.io`) không xác thực → ai cũng đọc/giả mạo được số đo.
8. **Mật khẩu WiFi, ThingSpeak API key viết cứng** trong firmware.

## Chạy thử trong 3 lệnh

Yêu cầu: Docker (Docker Desktop trên Windows/macOS).

```bash
./scripts/linux/gen-env.sh                                   # Windows: .\scripts\windows\New-EnvFile.ps1
docker compose --profile demo --profile monitoring up -d --build --wait
bash scripts/linux/e2e-test.sh                               # hoặc KEEP_RUNNING=1 để giữ hệ thống
```

| Địa chỉ | Dịch vụ |
|---|---|
| http://localhost:8080/health | API backend (qua Nginx) |
| mqtt://localhost:1883 | Mosquitto cho thiết bị |
| http://localhost:3001 | Grafana (user `admin`, mật khẩu trong `.env`) |
| http://localhost:9090 | Prometheus |
| http://localhost:9093 | Alertmanager |

Tạo tài khoản demo và gán thiết bị `COPD_01` cho bệnh nhân demo:

```bash
docker compose run --rm -e API_URL=http://nginx:8080 -e DEMO_PASSWORD=<DEMO_PASSWORD trong .env> backend node src/seed.js
```

App Flutter trỏ vào backend local: `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080` (Android emulator).

## Cấu trúc repo

```
backend/            API + MQTT ingestion (Node.js 22, PostgreSQL), test, Dockerfile, migrations SQL
simulator/          Giả lập ESP32 (kịch bản normal / deteriorating / flaky)
mobile/             App Flutter (API URL truyền lúc build)
firmware/           Code ESP32-S3 (Arduino), secret tách ra secrets.h
infra/
  nginx/            Reverse proxy
  mosquitto/        Broker MQTT có xác thực + ACL
  monitoring/       Prometheus, alert rules, Alertmanager, Grafana dashboard
  k8s/              Kustomize base + overlays/dev, overlays/prod
  ansible/          Dựng & hardening server Ubuntu
scripts/linux/      gen-env, deploy (rollback), backup/restore, healthcheck, e2e, cron
scripts/windows/    PowerShell: cài đặt Windows Server, sinh .env, backup, health check, Task Scheduler
.github/workflows/  CI + CD
Jenkinsfile, .gitlab-ci.yml
docs/               Kiến trúc, triển khai, runbook vận hành, bảo mật
```

## Tài liệu

- [Kiến trúc & quyết định thiết kế](docs/architecture.md)
- [Hướng dẫn triển khai (Compose, Kubernetes, Ansible, CI/CD)](docs/deployment.md)
- [Runbook vận hành & xử lý sự cố](docs/runbook.md)
- [Bảo mật](docs/security.md)

## Giới hạn

Hệ thống chỉ hỗ trợ theo dõi, **không phải thiết bị y tế** và không thay thế chẩn đoán của bác sĩ.
