(function () {
  var BASE = "/app/qcloud-cert";
  var msg = document.getElementById("msg");
  var statusBox = document.getElementById("status");
  var logBox = document.getElementById("log");
  var currentLog = "cert";
  var busy = false;

  function say(text) { msg.textContent = text; }

  function parseStatus(text) {
    var result = {};
    text.split(/\r?\n/).forEach(function (line) {
      var i = line.indexOf(":");
      if (i > 0) result[line.slice(0, i).trim()] = line.slice(i + 1).trim();
    });
    return result;
  }

  function renderStatus(d) {
    if (!d.ok) {
      statusBox.innerHTML = '<div class="kv"><div class="k">状态</div><div class="v">' + (d.output || "获取失败") + "</div></div>";
      return;
    }
    var s = parseStatus(d.output);
    var days = s["证书剩余"] || "未知";
    var left = parseInt(days, 10);
    var cls = !isNaN(left) && left <= 30 ? "days-warn" : "days-ok";
    var items = [
      ["域名", s["域名"] || "-"],
      ["证书剩余", days, cls],
      ["系统路径", s["系统路径"] || "-"],
      ["证书目录", s["证书目录"] || "-"]
    ];
    statusBox.innerHTML = items.map(function (it) {
      return '<div class="kv"><div class="k">' + it[0] + '</div><div class="v ' + (it[2] || "") + '">' + (it[1] || "-") + "</div></div>";
    }).join("");
  }

  function loadStatus() {
    fetch(BASE + "/api/status").then(function (r) { return r.json(); })
      .then(renderStatus).catch(function (e) { say("状态获取失败：" + e.message); });
  }

  function loadLog() {
    fetch(BASE + "/api/logs?type=" + currentLog).then(function (r) { return r.json(); })
      .then(function (d) { logBox.textContent = d.content || "(空)"; logBox.scrollTop = logBox.scrollHeight; })
      .catch(function (e) { logBox.textContent = "日志获取失败：" + e.message; });
  }

  function action(url, btn, tip) {
    if (busy) return;
    busy = true; btn.disabled = true; say(tip);
    fetch(BASE + url, { method: "POST" })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        say(d.ok ? (d.message || "已触发") : ("失败：" + (d.error || "未知")));
        setTimeout(function () { loadLog(); loadStatus(); }, 800);
      })
      .catch(function (e) { say("请求失败：" + e.message); })
      .finally(function () { busy = false; btn.disabled = false; });
  }

  document.querySelectorAll(".tabs button").forEach(function (b) {
    b.addEventListener("click", function () {
      document.querySelectorAll(".tabs button").forEach(function (x) { x.classList.remove("on"); });
      b.classList.add("on"); currentLog = b.getAttribute("data-log"); loadLog();
    });
  });
  document.getElementById("refreshLog").addEventListener("click", loadLog);
  document.getElementById("btnRefreshStatus").addEventListener("click", loadStatus);
  document.getElementById("btnTest").addEventListener("click", function (e) {
    action("/api/test", e.target, "正在巡检…");
  });
  document.getElementById("btnRenew").addEventListener("click", function (e) {
    action("/api/renew", e.target, "正在强制续订…");
  });

  loadStatus(); loadLog();
  setInterval(function () { loadLog(); loadStatus(); }, 30000);
})();
