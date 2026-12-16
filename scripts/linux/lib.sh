#!/usr/bin/env bash
# Hàm dùng chung cho các script vận hành.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
log()  { printf '\033[1;34m[%s]\033[0m %s\n' "$(date '+%F %T')" "$*"; }
warn() { printf '\033[1;33m[%s] WARN\033[0m %s\n' "$(date '+%F %T')" "$*" >&2; }
die()  { printf '\033[1;31m[%s] ERROR\033[0m %s\n' "$(date '+%F %T')" "$*" >&2; exit 1; }
load_env() {
  [[ -f "$ROOT/.env" ]] || die "Chưa có .env — chạy scripts/linux/gen-env.sh"
  set -a; source "$ROOT/.env"; set +a
}
compose() { docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml" "$@"; }
# Lấy 1 trường từ JSON trên stdin (không cần jq)
json_get() { node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const v=process.argv[1].split(".").reduce((o,k)=>o?.[k],JSON.parse(s||"null"));console.log(v??"")})' "$1"; }
wait_http() { # wait_http URL TIMEOUT_SECONDS
  local url=$1 timeout=${2:-60} i=0
  until curl -fsS "$url" >/dev/null 2>&1; do
    (( i++ >= timeout )) && return 1
    sleep 1
  done
}
