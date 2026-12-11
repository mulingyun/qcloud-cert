# -*- coding: utf-8 -*-
import json
import os
import subprocess
import sys
from http.server import BaseHTTPRequestHandler
import socketserver

APPDIR = os.path.dirname(os.path.abspath(__file__))
APPDEST = APPDIR
CERTCTL = os.path.join(APPDIR, "certctl.sh")
PKGVAR = os.environ.get("TRIM_PKGVAR", os.path.join(APPDEST, "var"))
PREFIX = "/app/qcloud-cert"

LOG_FILES = {
    "cert": os.path.join(PKGVAR, "cert.log"),
    "daemon": os.path.join(PKGVAR, "daemon.log"),
    "info": os.path.join(PKGVAR, "info.log"),
}


def run_cmd(args, timeout=60):
    try:
        p = subprocess.run(args, capture_output=True, timeout=timeout)
        out = (p.stdout or b"").decode("utf-8", errors="replace")
        err = (p.stderr or b"").decode("utf-8", errors="replace")
        return p.returncode, out + err
    except subprocess.TimeoutExpired:
        return 124, "命令超时"
    except Exception as e:
        return 1, str(e)


def cert_status():
    import re
    import datetime
    cfg = os.path.join(os.environ.get("TRIM_PKGETC", os.path.join(APPDEST, "etc")), "config.conf")
    domain, days, syspath, certdir = "-", "未知", "未探测到（请先在飞牛界面导入一次证书）", "-"
    if os.path.isfile(cfg):
        try:
            txt = open(cfg, encoding="utf-8", errors="replace").read()
            m = re.search(r"wizard_domains=['\"]([^'\"]*)['\"]", txt)
            if m and m.group(1):
                domain = m.group(1).split()[0]
        except Exception:
            pass
    stable = os.path.join(PKGVAR, "certs", "fullchain.pem")
    certdir = os.path.join(PKGVAR, "acme")
    if os.path.isfile(stable):
        rc, out = run_cmd(["openssl", "x509", "-enddate", "-noout", "-in", stable], timeout=15)
        if rc == 0 and "=" in out:
            try:
                end = datetime.datetime.strptime(out.split("=", 1)[1].strip(), "%b %d %H:%M:%S %Y %Z")
                days = str((end - datetime.datetime.utcnow()).days)
            except Exception:
                pass
    conf = "/usr/trim/etc/network_gateway_cert.conf"
    if os.path.isfile(conf):
        try:
            data = json.load(open(conf, encoding="utf-8"))
            host = domain if domain != "-" else "fnOS"
            for h in (host, "fnOS", "fallback"):
                found = next((x for x in data if x.get("host") == h and x.get("cert")), None)
                if found:
                    syspath = found["cert"]
                    break
        except Exception:
            pass
    lines = [
        "域名: " + domain,
        "证书剩余: " + days + " 天",
        "系统路径: " + syspath,
        "证书目录: " + certdir,
    ]
    return "\n".join(lines)


def tail(path, lines=200):
    if not os.path.isfile(path):
        return "(暂无日志)"
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            data = f.readlines()
        return "".join(data[-lines:]) or "(空)"
    except Exception as e:
        return "读取失败: %s" % e


class Handler(BaseHTTPRequestHandler):
    server_version = "qcloud-cert/1.0"

    def _send(self, code, body, ctype="application/json; charset=utf-8"):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False)
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _ok(self, data):
        self._send(200, data)

    def log_message(self, fmt, *args):
        pass

    def _is_admin(self):
        return self.headers.get("X-Trim-Isadmin", "").lower() == "true"

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path in (PREFIX, PREFIX + "/", "/"):
            self._serve_index()
            return
        if path == PREFIX + "/api/status":
            self._ok({"ok": True, "output": cert_status()})
            return
        if path == PREFIX + "/api/logs":
            from urllib.parse import urlparse, parse_qs
            qs = parse_qs(urlparse(self.path).query)
            kind = qs.get("type", ["cert"])[0]
            if kind not in LOG_FILES:
                kind = "cert"
            self._ok({"ok": True, "type": kind, "content": tail(LOG_FILES[kind])})
            return
        if path == PREFIX + "/app.js":
            js = os.path.join(APPDIR, "ui", "app.js")
            if os.path.isfile(js):
                with open(js, "rb") as f:
                    self._send(200, f.read(), "application/javascript; charset=utf-8")
            else:
                self._send(404, "not found", "text/plain; charset=utf-8")
            return
        if path.startswith(PREFIX + "/images/"):
            name = os.path.basename(path[len(PREFIX + "/images/"):])
            img = os.path.join(APPDIR, "ui", "images", name)
            if name and os.path.isfile(img):
                ctype = "image/jpeg" if name.lower().endswith((".jpg", ".jpeg")) else "image/png"
                with open(img, "rb") as f:
                    self._send(200, f.read(), ctype)
            else:
                self._send(404, "not found", "text/plain; charset=utf-8")
            return
        self._send(404, {"ok": False, "error": "not found"})

    def do_POST(self):
        path = self.path.split("?", 1)[0]
        actions = {
            PREFIX + "/api/test": (["bash", CERTCTL, "check"], "已触发一次证书巡检，结果见运行日志。"),
            PREFIX + "/api/renew": (["bash", "-c", "bash '%s' issue && bash '%s' deploy" % (CERTCTL, CERTCTL)],
                                    "已触发强制续订并部署，结果见运行日志。"),
        }
        if path in actions:
            if not self._is_admin():
                self._send(403, {"ok": False, "error": "仅管理员可执行此操作"})
                return
            cmd, message = actions[path]
            try:
                subprocess.Popen(cmd, stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL, start_new_session=True)
                self._ok({"ok": True, "message": message})
            except Exception as e:
                self._send(500, {"ok": False, "error": str(e)})
            return
        self._send(404, {"ok": False, "error": "not found"})

    def _serve_index(self):
        index = os.path.join(APPDIR, "ui", "index.html")
        if not os.path.isfile(index):
            self._send(500, "页面文件缺失", "text/plain; charset=utf-8")
            return
        with open(index, "rb") as f:
            self._send(200, f.read(), "text/html; charset=utf-8")


if hasattr(socketserver, "UnixStreamServer"):
    class AppServer(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
        daemon_threads = True
        allow_reuse_address = True

    def make_server():
        sock = os.path.join(APPDEST, "app.sock")
        try:
            if os.path.exists(sock):
                os.unlink(sock)
        except OSError:
            pass
        srv = AppServer(sock, Handler)
        try:
            os.chmod(sock, 0o666)
        except OSError:
            pass
        return srv
else:
    class AppServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
        daemon_threads = True
        allow_reuse_address = True

    def make_server():
        port = int(os.environ.get("TRIM_TEST_PORT", "8899"))
        return AppServer(("127.0.0.1", port), Handler)


def main():
    import traceback
    import time
    logf = os.path.join(PKGVAR, "web.log")
    shares = [p for p in os.environ.get("TRIM_DATA_SHARE_PATHS", "").split(":") if p]
    share_log = os.path.join(shares[0], "web.log") if shares else None

    def wlog(msg):
        line = "[%s] %s\n" % (time.strftime("%F %T"), msg)
        for path in (logf, share_log):
            if not path:
                continue
            try:
                with open(path, "a", encoding="utf-8") as f:
                    f.write(line)
            except Exception:
                pass

    wlog("Web server starting, python=%s" % sys.executable)
    try:
        srv = make_server()
        wlog("Web server started, socket=%s" % str(getattr(srv, "server_address", "?")))
        with srv:
            srv.serve_forever()
    except Exception:
        wlog("Web server fatal:\n" + traceback.format_exc())
        raise


if __name__ == "__main__":
    main()
