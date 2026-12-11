#!/usr/bin/env bash
set -u
APPDIR="$(cd "$(dirname "$0")" && pwd)"
CTL="$APPDIR/certctl.sh"
PKGETC="${TRIM_PKGETC:-$APPDIR/etc}"
PKGVAR="${TRIM_PKGVAR:-$APPDIR/var}"
LOG="$PKGVAR/daemon.log"

interval=180
if [ -f "$PKGETC/config.conf" ]; then
  source "$PKGETC/config.conf" 2>/dev/null || true
  interval="${cert_interval_minutes:-180}"
fi
case "$interval" in
  ''|*[!0-9]*) interval=180 ;;
esac
[ "$interval" -ge 5 ] 2>/dev/null || interval=5
seconds=$(( interval * 60 ))

echo "[$(date '+%F %T')] 守护启动，检查间隔 ${interval} 分钟" >> "$LOG"
while true; do
  bash "$CTL" check >> "$LOG" 2>&1 || true
  sleep "$seconds"
done
