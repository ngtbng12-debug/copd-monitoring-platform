#!/usr/bin/env bash
# Quay về 1 phiên bản cụ thể:  ./scripts/linux/rollback.sh v2.0.0
source "$(dirname "$0")/lib.sh"
TAG=${1:?Cách dùng: rollback.sh <image-tag>}
load_env
BACKEND_TAG=$TAG compose up -d --no-build --wait backend nginx
echo "$TAG" > "$ROOT/.deploy-state"
log "Đã chuyển backend về $TAG"
