# Hướng dẫn triển khai

## 1. Docker Compose (1 máy: laptop, VM, server on-premise)

```bash
./scripts/linux/gen-env.sh                          # sinh .env với secret ngẫu nhiên (chmod 600)
docker compose up -d --build --wait                 # postgres, mosquitto, migrate, backend, nginx
docker compose --profile demo up -d                 # + simulator ESP32
docker compose --profile monitoring up -d           # + prometheus, grafana, alertmanager
./scripts/linux/healthcheck.sh
```

Windows (Docker Desktop hoặc Windows Server):

```powershell
.\scripts\windows\Install-Prerequisites.ps1        # Administrator: bật WSL2/Hyper-V, mở firewall
.\scripts\windows\Start-Platform.ps1 -Demo -Monitoring
.\scripts\windows\Register-ScheduledTasks.ps1      # backup 02:00 + health check 5 phút
```

### Nối thiết bị ESP32 thật

1. `cp firmware/copd_monitor/secrets.example.h firmware/copd_monitor/secrets.h`
2. Điền WiFi, `SECRET_MQTT_SERVER` = IP máy chạy compose, user/pass = `MQTT_DEVICE_USER` / `MQTT_DEVICE_PASSWORD` trong `.env`.
3. Nạp bằng Arduino IDE (board ESP32-S3 Dev Module) hoặc `arduino-cli compile --fqbn esp32:esp32:esp32s3 firmware/copd_monitor`.

## 2. Kubernetes

Thử trên Docker Desktop (Settings → Kubernetes → Enable), kind hoặc minikube:

```bash
# ingress controller (1 lần)
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.12.0/deploy/static/provider/cloud/deploy.yaml

cp infra/k8s/overlays/dev/secrets.env.example infra/k8s/overlays/dev/secrets.env   # rồi đổi mật khẩu
kubectl apply -k infra/k8s/overlays/dev
kubectl -n copd rollout status deploy/backend
curl http://copd.localtest.me/health
```

Thiết bị kết nối MQTT qua NodePort `31883` (dev) hoặc LoadBalancer (prod).

Cập nhật phiên bản không downtime: `kubectl -n copd set image deploy/backend backend=ghcr.io/ngtbng12-debug/copd-backend:v2.0.1`
(maxUnavailable=0, readiness probe, preStop). Quay lại: `kubectl -n copd rollout undo deploy/backend`.

Giám sát trong cluster: cài `kube-prometheus-stack` (Helm); pod backend đã có annotation `prometheus.io/scrape`.

## 3. Server Linux mới bằng Ansible

```bash
cd infra/ansible
cp inventory.example.ini inventory.ini   # sửa IP, user, admin_ssh_allow_cidr
ansible-galaxy collection install -r requirements.yml
ansible-playbook site.yml
```

Playbook: hardening (SSH chỉ dùng key, ufw, fail2ban, sysctl, auto security update) → cài Docker →
clone repo, sinh `.env`, `docker compose up`, cài cron backup + health check, chạy health check.

## 4. CI/CD

| Pipeline | Kích hoạt | Việc làm |
|---|---|---|
| `.github/workflows/ci.yml` | push, PR | lint, unit test, npm audit, gitleaks, Trivy config, kubeconform, build image, Trivy image, **E2E compose**, Flutter analyze/test/build web, compile firmware; push image `main` lên GHCR |
| `.github/workflows/cd.yml` | tag `v*.*.*` | build image version → deploy SSH qua `scripts/linux/deploy.sh` (environment `production` cần duyệt tay; tự rollback nếu health check lỗi) |
| `Jenkinsfile` | Jenkins multibranch | tương đương, có bước `input` duyệt deploy |
| `.gitlab-ci.yml` | GitLab | tương đương, deploy `when: manual` |

Bật deploy tự động trên GitHub: Settings → Environments → tạo `production` (Required reviewers);
Variables `DEPLOY_ENABLED=true`; Secrets `DEPLOY_HOST`, `DEPLOY_USER`, `DEPLOY_SSH_KEY`.

Phát hành: `git tag v2.0.0 && git push origin v2.0.0`.
