#!/usr/bin/env bash
# Cài cron: backup DB 02:00 hằng ngày, health check mỗi 5 phút (ghi log + syslog khi lỗi).
source "$(dirname "$0")/lib.sh"
TMP=$(mktemp)
crontab -l 2>/dev/null | grep -v 'copd-monitoring' > "$TMP" || true
cat >> "$TMP" <<CRON
0 2 * * * $ROOT/scripts/linux/backup-db.sh >> /var/log/copd-backup.log 2>&1 # copd-monitoring
*/5 * * * * $ROOT/scripts/linux/healthcheck.sh >/dev/null 2>&1 || logger -t copd "healthcheck FAILED" # copd-monitoring
CRON
crontab "$TMP"
rm -f "$TMP"
log "Đã cài cron:"; crontab -l | grep copd-monitoring
