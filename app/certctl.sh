#!/usr/bin/env bash

APPDIR="$(cd "$(dirname "$0")" && pwd)"
ACME_SH="$APPDIR/acme/acme.sh"
PKGETC="${TRIM_PKGETC:-$APPDIR/etc}"
PKGVAR="${TRIM_PKGVAR:-$APPDIR/var}"
CFGFILE="$PKGETC/config.conf"
CERT_HOME="$PKGVAR/acme"
STABLE="$PKGVAR/certs"
LOG="$PKGVAR/cert.log"
TEMPLOG="${TRIM_TEMP_LOGFILE:-/dev/null}"

export PATH=/var/apps/python312/target/bin:$PATH

log() { echo "[$(date '+%F %T')] $*" >> "$LOG"; }
usererr() { echo "$*" > "$TEMPLOG"; }
esc() { printf '%s' "${1:-}" | sed "s/'/'\\\\''/g"; }
mkdir -p "$PKGETC" "$PKGVAR" "$CERT_HOME" "$STABLE"

write_config() {
  mkdir -p "$PKGETC"
  local missing=""
  [ -n "${wizard_domains:-}" ]    || missing="$missing 域名"
  [ -n "${wizard_secret_id:-}" ]  || missing="$missing SecretId"
  [ -n "${wizard_secret_key:-}" ] || missing="$missing SecretKey"
  if [ -n "$missing" ]; then
    log "配置缺失：$missing（注入变量：domains=${wizard_domains:-<空>} secret_id=${wizard_secret_id:+有}）"
    usererr "配置项不能为空：$missing，请在应用设置中重新填写。"
    return 1
  fi
  cat > "$CFGFILE" <<EOF
wizard_domains='$(esc "${wizard_domains:-}")'
wizard_secret_id='$(esc "${wizard_secret_id:-}")'
wizard_secret_key='$(esc "${wizard_secret_key:-}")'
wizard_dns_provider='${wizard_dns_provider:-tencent}'
wizard_ca='${wizard_ca:-letsencrypt}'
wizard_keylen='${wizard_keylen:-2048}'
wizard_renew_days='${wizard_renew_days:-30}'
wizard_dp_id='$(esc "${wizard_dp_id:-}")'
wizard_dp_key='$(esc "${wizard_dp_key:-}")'
cert_interval_minutes='180'
EOF
  chmod 600 "$CFGFILE"
  log "配置已更新：$CFGFILE"
  return 0
}

load_config() {
  [ -f "$CFGFILE" ] || { log "缺少配置文件 $CFGFILE"; usererr "应用尚未完成初始化，请重新安装或配置。"; return 1; }
  source "$CFGFILE" 2>/dev/null
  PRIMARY="${wizard_domains%% *}"
  DOMAIN_DIR="$CERT_HOME/$PRIMARY"
  [ -n "$PRIMARY" ] || { log "域名为空"; return 1; }
}

export_dns_env() {
  case "${wizard_dns_provider:-tencent}" in
    tencent)
      export Tencent_SecretId="$wizard_secret_id" Tencent_SecretKey="$wizard_secret_key"
      DNS_FLAG="dns_tencent" ;;
    dp)
      export DP_Id="${wizard_dp_id:-}" DP_Key="${wizard_dp_key:-}"
      DNS_FLAG="dns_dp" ;;
    *) log "DNS 方式无效：${wizard_dns_provider}"; return 1 ;;
  esac
}

days_left() {
  local cert="$1" end epoch
  [ -f "$cert" ] || { echo -1; return; }
  end="$(openssl x509 -enddate -noout -in "$cert" 2>/dev/null | cut -d= -f2)"
  [ -n "$end" ] || { echo -1; return; }
  epoch="$(date -d "$end" +%s 2>/dev/null)"
  [ -n "$epoch" ] || { echo -1; return; }
  echo $(( (epoch - $(date +%s)) / 86400 ))
}

detect_paths() {
  local conf="/usr/trim/etc/network_gateway_cert.conf"
  if [ -n "${FN_CERT_DIR:-}" ]; then
    echo "${FN_CERT_DIR}/${PRIMARY}.crt|${FN_CERT_DIR}/${PRIMARY}.key"; return 0
  fi
  [ -r "$conf" ] || return 1
  python3 - "$conf" "$PRIMARY" <<'PY'
import json, sys
conf, primary = sys.argv[1], sys.argv[2]
try:
    data = json.load(open(conf, encoding="utf-8"))
except Exception:
    sys.exit(1)
def pick(host):
    for it in data:
        if it.get("host") == host and it.get("cert") and it.get("key"):
            return it
    return None
for h in (primary, "fnOS", "fallback"):
    it = pick(h)
    if it:
        print(it["cert"] + "|" + it["key"])
        sys.exit(0)
sys.exit(1)
PY
}

cmd_issue() {
  export_dns_env || return 1
  mkdir -p "$CERT_HOME" "$STABLE"
  local -a dc; local d
  for d in $wizard_domains; do dc+=("-d" "$d"); done
  log "签发/续订：$wizard_domains (DNS=$DNS_FLAG, CA=${wizard_ca}, KEY=${wizard_keylen})"
  bash "$ACME_SH" --issue "${dc[@]}" --dns "$DNS_FLAG" \
    --server "${wizard_ca}" --keylength "${wizard_keylen}" \
    --config-home "$CERT_HOME" >> "$LOG" 2>&1 || true
  local cert_src key_src
  cert_src="$DOMAIN_DIR/fullchain.cer"; [ -f "$cert_src" ] || cert_src="$DOMAIN_DIR/fullchain.pem"
  key_src="$DOMAIN_DIR/$PRIMARY.key";   [ -f "$key_src" ] || key_src="$DOMAIN_DIR/privkey.pem"
  if [ ! -f "$cert_src" ] || [ ! -f "$key_src" ]; then
    log "签发失败且无现存证书（详见 $LOG）"; return 1
  fi
  cp -f "$cert_src" "$STABLE/fullchain.pem" || { log "证书复制失败：$cert_src"; return 1; }
  cp -f "$key_src" "$STABLE/privkey.pem"   || { log "私钥复制失败：$key_src"; return 1; }
  chmod 644 "$STABLE/fullchain.pem"; chmod 600 "$STABLE/privkey.pem"
  local share="${TRIM_DATA_SHARE_PATHS%%:*}"
  if [ -n "$share" ] && [ -d "$share" ]; then
    cp -f "$STABLE/fullchain.pem" "$share/fullchain.pem" 2>/dev/null || true
    cp -f "$STABLE/privkey.pem"   "$share/privkey.pem" 2>/dev/null || true
    chmod 644 "$share/fullchain.pem" 2>/dev/null || true
    chmod 600 "$share/privkey.pem" 2>/dev/null || true
  fi
  log "证书就绪，剩余 $(days_left "$STABLE/fullchain.pem") 天"
}

cmd_deploy() {
  local paths c k
  paths="$(detect_paths)" || {
    log "未探测到飞牛证书路径。请先在飞牛「设置 → 安全性 → SSL证书」手动导入一次证书，之后本应用会自动接管续期。"
    return 1
  }
  c="${paths%%|*}"; k="${paths##*|}"
  [ -f "$STABLE/fullchain.pem" ] || { log "无证书可部署，请先签发"; return 1; }
  local bdir="$PKGVAR/backup/$(date +%Y%m%d_%H%M%S)"
  mkdir -p "$bdir"
  [ -f "$c" ] && cp -f "$c" "$bdir/old.crt" 2>/dev/null || true
  [ -f "$k" ] && cp -f "$k" "$bdir/old.key" 2>/dev/null || true
  cp -f "$STABLE/fullchain.pem" "$c" || { log "写入证书失败：$c"; return 1; }
  cp -f "$STABLE/privkey.pem"   "$k" || { log "写入私钥失败：$k"; return 1; }
  chmod 644 "$c"; chmod 600 "$k"
  local s
  for s in trim_nginx.service webdav.service smbftpd.service; do
    systemctl reload "$s" >/dev/null 2>&1 && log "重载 $s 成功" || log "重载 $s 失败（可忽略）"
  done
  log "部署完成：$c （剩余 $(days_left "$c") 天）"
}

cmd_check() {
  load_config || return 1
  local left
  left="$(days_left "$STABLE/fullchain.pem")"
  log "巡检：剩余 $left 天（阈值 ${wizard_renew_days:-30}）"
  if [ "$left" -lt 0 ] || [ "$left" -le "${wizard_renew_days:-30}" ]; then
    log "触发续订"
    cmd_issue || return 1
  fi
  cmd_deploy || true
}

cmd_status() {
  load_config || return 1
  local left
  left="$(days_left "$STABLE/fullchain.pem")"
  echo "域名: $wizard_domains"
  echo "证书剩余: $left 天"
  echo "稳定目录: $STABLE"
  echo "证书目录: $CERT_HOME"
  echo "系统路径: $(detect_paths 2>/dev/null || echo '未探测到（请先在飞牛界面导入一次证书）')"
}

# 由 root daemon 调用：把证书状态写成不含任何密钥的公开 JSON，
# 供非 root 的页面服务读取，避免页面进程接触权限 600 的配置文件与系统文件。
cmd_publish_status() {
  load_config || return 1
  local left syspath domain
  left="$(days_left "$STABLE/fullchain.pem")"
  domain="${wizard_domains%% *}"
  syspath="$(detect_paths 2>/dev/null | cut -d'|' -f1)"
  [ -n "$syspath" ] || syspath="未探测到（请先在飞牛界面导入一次证书）"
  local out="$PKGVAR/public_status.json"
  # 用 json.dumps 转义，避免路径/域名中的引号或反斜杠破坏 JSON
  python3 - "$out" "$domain" "$left" "$syspath" "$CERT_HOME" <<'PY' || return 1
import json, sys
out, domain, days, syspath, certdir = sys.argv[1:6]
data = {"domain": domain, "days": days, "syspath": syspath, "certdir": certdir}
with open(out, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False)
PY
  chmod 644 "$out" 2>/dev/null || true
  return 0
}

case "${1:-}" in
  write-config)   write_config ;;
  issue)          load_config && cmd_issue ;;
  check)          cmd_check ;;
  deploy)         load_config && cmd_deploy ;;
  detect)         load_config && detect_paths ;;
  status)         cmd_status ;;
  publish-status) cmd_publish_status ;;
  *) echo "usage: certctl.sh {write-config|issue|check|deploy|detect|status|publish-status}"; exit 1 ;;
esac
