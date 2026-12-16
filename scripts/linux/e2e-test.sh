#!/usr/bin/env bash
# Kiểm thử đầu-cuối: dựng toàn hệ thống -> seed tài khoản -> giả lập ESP32 gửi MQTT -> đọc lại qua API.
# Dùng trong CI và chạy tay được: KEEP_RUNNING=1 để giữ hệ thống sau khi test.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
[[ -f .env ]] || bash scripts/linux/gen-env.sh
load_env
API="http://${API_HOST:-localhost}:${HTTP_PORT:-8080}"
cleanup() { [[ "${KEEP_RUNNING:-0}" == "1" ]] || compose --profile demo down -v >/dev/null 2>&1 || true; }
trap cleanup EXIT

log "1. Dựng hệ thống"
compose up -d --build --wait postgres mosquitto backend nginx

log "2. Kiểm tra bảo mật cơ bản"
[[ $(curl -s -o /dev/null -w '%{http_code}' "$API/api/my/latest") == 401 ]] || die "API dữ liệu không yêu cầu đăng nhập"
[[ $(curl -s -o /dev/null -w '%{http_code}' "$API/metrics") == 404 ]] || die "/metrics bị public qua Nginx"
if compose exec -T mosquitto mosquitto_pub -h localhost -t copd/x/data -m '{}' 2>/dev/null; then
  die "MQTT cho phép publish không cần mật khẩu"
fi
log "   ✔ 401 khi chưa đăng nhập, /metrics bị chặn, MQTT từ chối kết nối ẩn danh"

log "3. Seed tài khoản demo qua API"
SEED=$(compose run --rm --no-deps -e API_URL=http://nginx:8080 -e DEMO_PASSWORD="$DEMO_PASSWORD" backend node src/seed.js | tail -1)
echo "   $SEED"

log "4. Chạy giả lập ESP32 trong 20 giây"
compose --profile demo up -d --build simulator
sleep 20

log "5. Đăng nhập bằng tài khoản bệnh nhân và đọc dữ liệu"
TOKEN=$(curl -fsS -H 'Content-Type: application/json' -d "{\"email\":\"patient@demo.local\",\"password\":\"$DEMO_PASSWORD\"}" "$API/api/auth/login" | json_get token)
[[ -n "$TOKEN" ]] || die "Không đăng nhập được"
LATEST=$(curl -fsS -H "Authorization: Bearer $TOKEN" "$API/api/my/latest")
SPO2=$(echo "$LATEST" | json_get spo2)
COUNT=$(curl -fsS -H "Authorization: Bearer $TOKEN" "$API/api/my/history?limit=500" | json_get length)
log "   SpO2 mới nhất=$SPO2, số bản ghi=$COUNT"
[[ "$COUNT" -ge 5 ]] || die "Dữ liệu MQTT không được lưu (chỉ có $COUNT bản ghi)"

log "6. Kiểm tra metrics nội bộ"
compose exec -T backend wget -qO- http://127.0.0.1:3000/metrics | grep -q 'copd_mqtt_messages_total{result="saved"}' || die "Không thấy metric saved"

log "E2E PASS ✅"
