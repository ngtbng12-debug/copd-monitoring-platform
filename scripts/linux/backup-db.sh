#!/usr/bin/env bash
# Backup PostgreSQL (pg_dump nén), giữ RETENTION_DAYS ngày. Gắn vào cron: 0 2 * * * /opt/copd/scripts/linux/backup-db.sh
source "$(dirname "$0")/lib.sh"
load_env
DIR="${BACKUP_DIR:-$ROOT/backups}"
RETENTION_DAYS="${RETENTION_DAYS:-7}"
mkdir -p "$DIR"
FILE="$DIR/copd_$(date +%Y%m%d_%H%M%S).sql.gz"

compose exec -T postgres pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --clean --if-exists | gzip -9 > "$FILE.tmp"
gzip -t "$FILE.tmp" || die "File backup hỏng"
mv "$FILE.tmp" "$FILE"
chmod 600 "$FILE"
log "Backup: $FILE ($(du -h "$FILE" | cut -f1))"

find "$DIR" -name 'copd_*.sql.gz' -type f -mtime +"$RETENTION_DAYS" -print -delete | sed 's/^/Xoá backup cũ: /'
