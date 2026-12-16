#!/usr/bin/env bash
# Kiểm tra sức khoẻ toàn hệ thống. Exit 0 = khoẻ. Dùng cho cron/monitoring/CD.
source "$(dirname "$0")/lib.sh"
load_env
API="http://localhost:${HTTP_PORT:-8080}"
fail=0

for svc in postgres mosquitto backend nginx; do
  state=$(compose ps --format '{{.Health}}' "$svc" 2>/dev/null || true)
  if [[ "$state" == "healthy" ]]; then log "✔ $svc: healthy"; else warn "✘ $svc: ${state:-không chạy}"; fail=1; fi
done

if body=$(curl -fsS "$API/health"); then
  mqtt=$(echo "$body" | json_get mqtt_connected)
  log "✔ API /health OK (mqtt_connected=$mqtt)"
  [[ "$mqtt" == "true" ]] || { warn "Backend chưa kết nối MQTT"; fail=1; }
else
  warn "✘ API $API/health không phản hồi"; fail=1
fi
curl -fsS "$API/ready" >/dev/null && log "✔ API /ready (DB OK)" || { warn "✘ /ready lỗi (DB?)"; fail=1; }

disk=$(df -P "$ROOT" | awk 'NR==2 {gsub("%","",$5); print $5}')
(( disk < 85 )) && log "✔ Disk ${disk}%" || { warn "Disk đầy ${disk}%"; fail=1; }

exit $fail
