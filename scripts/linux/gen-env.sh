#!/usr/bin/env bash
# Sinh file .env với secret ngẫu nhiên. Không ghi đè .env đã có (trừ khi --force).
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ -f .env && "${1:-}" != "--force" ]]; then
  echo ".env đã tồn tại, bỏ qua (dùng --force để tạo lại)"; exit 0
fi
rand() { openssl rand -hex "${1:-24}"; }
sed -e "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$(rand)/" \
    -e "s/^JWT_SECRET=.*/JWT_SECRET=$(rand 32)/" \
    -e "s/^MQTT_BACKEND_PASSWORD=.*/MQTT_BACKEND_PASSWORD=$(rand)/" \
    -e "s/^MQTT_DEVICE_PASSWORD=.*/MQTT_DEVICE_PASSWORD=$(rand)/" \
    -e "s/^GRAFANA_ADMIN_PASSWORD=.*/GRAFANA_ADMIN_PASSWORD=$(rand 12)/" \
    -e "s/^DEMO_PASSWORD=.*/DEMO_PASSWORD=$(rand 8)/" \
    .env.example > .env
chmod 600 .env
echo "Đã tạo .env (quyền 600)"
