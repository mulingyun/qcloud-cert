# 腾讯云证书自动续订 · 飞牛 fnOS 原生应用

通过腾讯云 DNSPod API 自动签发与续订 Let's Encrypt 免费证书，并应用到飞牛 NAS 系统管理界面，全程无人值守。

打包产物：`qcloud-cert.fpk`（本地调试包，未签名）。

---

## 一、工作机制

```
安装向导（域名 / 腾讯云密钥 / 证书选项）
  → 写入应用配置目录（仅本机，权限 600）
  → 内置 acme.sh 通过 DNS-01 验证签发证书
  → 证书写入应用数据目录 + 共享目录 qcloud-cert/certs
  → 探测飞牛系统证书路径 → 覆盖 .crt/.key（含完整链）
  → 重载 trim_nginx / webdav / smbftpd
  → 守护进程每 3 小时巡检，到期自动续订并部署
```

- **DNS-01 验证**：不占用 80/443 端口，无需开放外网端口。
- **完整证书链**：部署 `fullchain.pem`，解决飞牛 APP / iOS / macOS 提示"证书不可信"。
- **自包含**：acme.sh 内置于应用包，无需在 NAS 上额外安装；证书与配置存于应用数据目录，卸载即清理。

---

## 二、安装步骤

### 1. 前置条件

- 域名解析托管在**腾讯云 DNSPod**（腾讯云买的域名默认即是）。
- 腾讯云**API 密钥**（SecretId / SecretKey），获取地址：https://console.cloud.tencent.com/cam/capi ，建议用子账号并只授予 DNSPod 域名解析读写权限。
- 本包为 `--nosign` 本地调试包，安装时系统会提示"未经验证的应用"，按提示确认即可。正式分发需申请开发者证书重新签名。

### 2. 安装

飞牛应用中心 → 手动安装 → 选择 `qcloud-cert.fpk`。

或使用命令行：

```bash
appcenter-cli install-fpk qcloud-cert.fpk
```

### 3. 填写安装向导

| 字段 | 说明 |
|------|------|
| 证书域名 | 如 `nas.example.com`，多个用空格分隔；第一个为主域名 |
| SecretId / SecretKey | 腾讯云 API 密钥 |
| DNS 验证方式 | 新版密钥选 `tencent`；老版 DNSPod Token 选 `dp` |
| 证书机构 | Let's Encrypt（推荐）/ ZeroSSL |
| 密钥类型 | RSA 2048（兼容性最好）/ ECC ec-256 |
| 续期提前天数 | 默认 30 天 |

安装后应用会自动签发证书。

### 4. 首次导入（关键，只需一次）

飞牛系统管理界面的证书必须先由用户在界面登记一次，应用才能找到系统证书的真实路径。

1. 打开飞牛「应用文件」，进入 **`qcloud-cert/certs`**，找到 `fullchain.pem` 与 `privkey.pem`。
   - 若该目录下没有，可通过 SSH 查看 `${TRIM_PKGVAR}/certs/`。
2. 飞牛网页 → **设置 → 安全性 → SSL 证书 → 导入证书**：
   - 证书内容：`fullchain.pem` 全部内容
   - 私钥内容：`privkey.pem` 全部内容
   - 保存并设为默认证书。
3. 之后应用的守护进程会自动探测到该证书路径并接管，**往后每次续订都自动替换，无需再手动导入**。

> 若在导入前应用已完成签发，下一轮巡检（≤3 小时）会自动探测并接管；也可在应用设置里点保存配置触发立即部署。

---

## 三、桌面入口（统一网关）

安装完成后，桌面会出现「证书续订」图标。打开即可看到：

- **证书状态**：域名、剩余天数、系统证书路径、证书目录。
- **运行日志**：续订日志 / 守护日志 / 系统日志，可切换、手动刷新，每 30 秒自动刷新。
- **操作按钮**：
  - 测试（巡检一次）：检查证书是否到期，到期才续订。
  - 立即续订并部署：强制重新签发并部署到飞牛系统。
  - 刷新状态。

页面经飞牛统一网关访问（`/app/qcloud-cert`），复用 NAS 登录态；操作按钮仅管理员可用。入口图标在 `app/ui/images/`，页面文件在 `app/ui/`，后端为 `app/server.py`（监听 `app.sock`，Python 标准库实现，无额外依赖）。

---

## 三·补、修改配置

应用设置页可重新填写域名、密钥等，保存后自动重新签发并部署。

---

## 四、常见问题

**Q：打开图标显示 Bad Gateway，随后应用自动停用？**
网关已通、但后端 Web 服务未就绪或 Socket 无权限。v1.0.2 已修复：Socket 创建后设为 `666`（网关进程需写权限连接）、Python 解释器自动探测、Web 进程崩溃时 status 会自愈重启，且不再因 Web 抖动判定应用停止。若仍异常，SSH 查看 `${TRIM_PKGVAR}/web.log` 与 `info.log`。

**Q：安装时报"无法安装 / 执行脚本出错且原因未知"？**
本版本已修复该问题。原因是旧版安装回调在首次签发失败时返回了非零码，导致飞牛判定安装失败。现在签发改为后台异步执行，安装本身必定成功。若仍遇到，SSH 查看 `${TRIM_PKGVAR}/cert.log` 与安装提示信息。

**Q：安装提示"证书首次签发失败"？**
看日志 `${TRIM_PKGVAR}/cert.log`。常见原因：域名未解析到本机、域名不在 DNSPod、密钥无 DNSPod 权限、`AuthFailure.SecretIdNotFound` 表示密钥填错。

**Q：部署后浏览器仍显示旧证书？**
确认已在飞牛界面导入过一次（见第 4 步）。应用重载 `trim_nginx.service`；个别情况需清浏览器缓存或重新登录。

**Q：手机/Mac 提示证书链不完整？**
确认导入的是 `fullchain.pem`（含中间证书），不是单独的叶证书。

**Q：如何查看证书状态与日志？**
- 日志：`${TRIM_PKGVAR}/cert.log`、`${TRIM_PKGVAR}/daemon.log`
- 状态：SSH 执行 `bash ${TRIM_APPDEST}/certctl.sh status`

---

## 五、目录结构

```text
qcloud-cert/
├── manifest              # 应用元数据
├── config/
│   ├── privilege         # run-as=root（需写 /usr/trim 与 reload systemd）
│   └── resource          # data-share：qcloud-cert/certs（供用户取证书）
├── wizard/
│   ├── install           # 安装向导
│   └── config            # 配置向导
├── cmd/                  # 生命周期脚本
│   ├── install_callback  # 写配置 + 首次签发
│   ├── main              # 启停守护进程 + Web 服务
│   ├── config_callback   # 改配置后重签+部署
│   └── upgrade_callback  # 升级后巡检
├── app/
│   ├── certctl.sh        # 内部主程序
│   ├── daemon.sh         # 守护循环
│   ├── server.py         # 统一网关后端（app.sock）
│   ├── ui/               # 桌面入口页面（index.html / app.js / config / images）
│   └── acme/             # 内置 acme.sh + 腾讯云 DNS 插件
├── ICON.PNG / ICON_256.PNG
└── qcloud-cert.fpk       # 打包产物
```

## 六、重新构建

在 Windows 上（本目录同级有 `fnpack.exe`）：

```bash
cd qcloud-cert
../fnpack.exe build --nosign
```

正式发布：`../fnpack.exe cert import -key developer.key -crt developer.crt` 导入开发者证书后，去掉 `--nosign` 重新打包。

## 七、安全说明

- 应用以 root 运行：因为需要写 `/usr/trim/var/trim_connect/ssls/` 并 reload systemd 服务。应用无网络监听、无 Web 入口，攻击面小。
- 密钥仅存于应用配置目录 `${TRIM_PKGETC}/config.conf`，权限 600，不写入日志。
- 建议使用最小权限的子账号 API 密钥。
