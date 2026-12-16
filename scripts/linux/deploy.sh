#!/usr/bin/env bash
# Deploy 1 phiên bản image lên server chạy docker compose, tự rollback nếu health check thất bại.
#   ./scripts/linux/deploy.sh v2.0.1
source "$(dirname "$0")/lib.sh"
TAG=${1:?Cách dùng: deploy.sh <image-tag>}
load_env
STATE="$ROOT/.deploy-state"
PREV=$(cat "$STATE" 2>/dev/null || echo "${BACKEND_TAG:-}")

log "Backup DB trước khi deploy"
"$ROOT/scripts/linux/backup-db.sh"

log "Pull image ${BACKEND_IMAGE}:${TAG}"
BACKEND_TAG=$TAG compose pull backend migrate

log "Chạy migration"
BACKEND_TAG=$TAG compose run --rm migrate

log "Khởi động backend phiên bản $TAG"
BACKEND_TAG=$TAG compose up -d --no-build --wait backend nginx || true

if wait_http "http://localhost:${HTTP_PORT:-8080}/ready" 60; then
  echo "$TAG" > "$STATE"
  log "Deploy $TAG thành công (trước đó: ${PREV:-không có})"
else
  warn "Health check thất bại -> rollback về ${PREV:-?}"
  [[ -n "$PREV" ]] || die "Không có phiên bản trước để rollback"
  BACKEND_TAG=$PREV compose up -d --no-build --wait backend nginx
  die "Đã rollback về $PREV. Xem log: docker compose logs backend"
fi
