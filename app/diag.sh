#!/bin/bash
PKGVAR="${TRIM_PKGVAR:-/var/apps/qcloud-cert/var}"
APPDEST="${TRIM_APPDEST:-/var/apps/qcloud-cert/target}"

TARGETS="$PKGVAR/diag.txt"
SHARE="${TRIM_DATA_SHARE_PATHS%%:*}"
[ -n "$SHARE" ] && TARGETS="$TARGETS $SHARE/diag.txt"
[ -d "${APPDEST}/../share/certs" ] && TARGETS="$TARGETS ${APPDEST}/../share/certs/diag.txt"

{
  echo "===== 证书应用诊断 $(date '+%F %T') ====="
  echo "--- 环境变量 ---"
  echo "TRIM_APPDEST=$TRIM_APPDEST"
  echo "TRIM_PKGETC=$TRIM_PKGETC"
  echo "TRIM_PKGVAR=$TRIM_PKGVAR"
  echo "TRIM_DATA_SHARE_PATHS=$TRIM_DATA_SHARE_PATHS"
  echo "TRIM_RUN_USERNAME=$TRIM_RUN_USERNAME"
  echo "TRIM_USERNAME=$TRIM_USERNAME"
  echo "TRIM_SYS_VERSION=$TRIM_SYS_VERSION"
  echo "PATH=$PATH"
  echo "--- 权限分离状态 ---"
  ls -ld "$APPDEST" 2>&1
  echo "app.sock: $(ls -l "$APPDEST/app.sock" 2>/dev/null || echo '(无)')"
  echo "triggers: $(ls -ld "$PKGVAR/triggers" 2>/dev/null || echo '(无)')"
  echo "--- Python 探测 ---"
  for p in python3 python /var/apps/python312/target/bin/python3; do
    if command -v "$p" >/dev/null 2>&1; then
      echo "$p => $(command -v "$p") ; $($p --version 2>&1)"
    else
      echo "$p => NOT FOUND"
    fi
  done
  echo "--- 文件检查 ---"
  ls -la "$APPDEST/server.py" 2>&1
  ls -la "$APPDEST/certctl.sh" 2>&1
  echo "--- socket ---"
  ls -la "$APPDEST/app.sock" 2>&1
  echo "--- 进程 ---"
  ps aux | grep -E 'server.py|daemon.sh|certctl' | grep -v grep
  echo "--- PID 文件 ---"
  for f in "$PKGVAR/app.pid" "$PKGVAR/web.pid"; do
    echo -n "$f: "; cat "$f" 2>/dev/null || echo "(无)"
    echo
  done
  echo "--- web.log 尾部 ---"
  tail -20 "$PKGVAR/web.log" 2>/dev/null || echo "(无 web.log)"
  echo "--- info.log 尾部 ---"
  tail -20 "$PKGVAR/info.log" 2>/dev/null || echo "(无 info.log)"
  echo "--- cert.log 尾部 ---"
  tail -20 "$PKGVAR/cert.log" 2>/dev/null || echo "(无 cert.log)"
  echo "===== END ====="
} > "$PKGVAR/diag.txt" 2>&1

for t in $TARGETS; do
  [ "$t" = "$PKGVAR/diag.txt" ] && continue
  cp -f "$PKGVAR/diag.txt" "$t" 2>/dev/null || true
done
exit 0
