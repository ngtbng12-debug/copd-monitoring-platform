#!/usr/bin/env bash
# Khôi phục DB từ file backup:  ./scripts/linux/restore-db.sh backups/copd_20260101_020000.sql.gz
source "$(dirname "$0")/lib.sh"
FILE=${1:?Cách dùng: restore-db.sh <file.sql.gz>}
[[ -f "$FILE" ]] || die "Không thấy $FILE"
load_env
read -r -p "Ghi đè DB '$POSTGRES_DB' bằng $FILE? Gõ YES để tiếp tục: " ok
[[ "$ok" == "YES" ]] || die "Đã huỷ"
log "Dừng backend để không ghi dữ liệu mới trong lúc restore"
compose stop backend
gunzip -c "$FILE" | compose exec -T postgres psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null
compose start backend
log "Khôi phục xong"
