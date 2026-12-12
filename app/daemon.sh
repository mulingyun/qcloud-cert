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

echo "[$(date '+%F %T')] 守护启动（root 特权进程），检查间隔 ${interval} 分钟，任务轮询 5 秒" >> "$LOG"
last_check=0
while true; do
  # 处理来自页面服务（非 root）的一次性任务请求
  for act in test renew; do
    trig="$PKGVAR/triggers/$act"
    [ -f "$trig" ] || continue
    rm -f "$trig"
    case "$act" in
      test)
        echo "[$(date '+%F %T')] 收到页面请求：巡检一次" >> "$LOG"
        bash "$CTL" check >> "$LOG" 2>&1 || true
        ;;
      renew)
        echo "[$(date '+%F %T')] 收到页面请求：强制续订并部署" >> "$LOG"
        bash "$CTL" issue >> "$LOG" 2>&1 && bash "$CTL" deploy >> "$LOG" 2>&1 || true
        ;;
    esac
    bash "$CTL" publish-status >> "$LOG" 2>&1 || true
    last_check="$(date +%s)"
  done
  # 定时巡检：按 interval 分钟，而非每 5 秒
  now="$(date +%s)"
  if [ $(( now - last_check )) -ge "$seconds" ]; then
    bash "$CTL" check >> "$LOG" 2>&1 || true
    bash "$CTL" publish-status >> "$LOG" 2>&1 || true
    last_check="$now"
  fi
  sleep 5
done
