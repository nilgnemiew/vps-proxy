# vps-proxy

一行命令在多款 Linux VPS 上搭建 **VLESS-Reality + Hysteria2** 双协议代理节点（基于单个 [sing-box](https://sing-box.sagernet.org/) 静态核心），免域名免证书，并自带**多客户端自适应订阅链接**，安装完成即可给 iOS / Android / Windows / macOS / Linux 各平台客户端直接导入使用。

## 特性

- **极简端口设计 & 冲突自动兜底**：
  - 默认 **VLESS-Reality (`TCP 443`) 与 Hysteria2 (`UDP 443`) 共用 443 端口**（模仿标准 HTTPS + HTTP/3，代理只需开放 1 个端口）；未显式指定 `HY2_PORT` 时会自动与 `VLESS_PORT` 对齐，完美适配 NAT VPS 单端口场景。
  - 安装前自动检测端口占用：若默认端口被 Nginx/Caddy 等占用，**自动切换至空闲备用端口**；若手动指定了端口且被占用，则直接提示占用进程名称并退出。
- **多系统服务端支持**：自动适配主流 Linux 发行版及 `systemd` / `OpenRC` 服务管理，采用无 CGO 静态二进制，兼容 glibc 与 musl（Alpine）。
- **一个订阅链接通吃全平台客户端**：内置轻量级订阅服务（默认 TCP `2096`），根据客户端 `User-Agent` 自动返回最匹配的格式：
  - Clash / Mihomo / FlClash / Stash → 完整 YAML（含测速组与国内直连分流）
  - sing-box（SFI / SFA / SFM / 桌面端） → 完整 JSON 配置（含 TUN 与国内直连规则集）
  - Shadowrocket / v2rayNG / v2rayN / V2Box / Hiddify / Karing → 通用 Base64 节点列表
  - 也支持在订阅链接后手动拼接 `?target=clash` / `?target=singbox` / `?target=sr-conf` / `?target=base64` / `?target=links`
- **双协议冗余**：同时提供 **VLESS-Reality**（TCP 稳，适合全场景）与 **Hysteria2**（UDP 抗丢包，晚高峰/弱网更快），单核运行占用极低。
- **多用户隔离**：支持 `vps-proxy add <用户名>` / `del <用户名>` / `reset-sub [用户名]`，每人独立 UUID、Hysteria2 密码与独立订阅 Token，互不影响。
- **完整防火墙与网络优化**：自动开启 TCP BBR（`/etc/sysctl.d/99-vps-proxy.conf`），自动配置 UFW / firewalld 以及 Oracle Cloud 等系统的 `iptables`/`ip6tables` 放行规则，屏蔽内网 IP 与 BT/P2P 流量；支持 `vps-proxy port` 热切换端口与 `vps-proxy check` 一键连通性自检。

---

## 系统与客户端支持矩阵

### 1. VPS 服务端系统支持

| 发行版 | 包管理器 | 初始化系统 | 架构 |
| --- | --- | --- | --- |
| **Debian / Ubuntu** | `apt-get` | `systemd` | `amd64` / `arm64` / `armv7` |
| **CentOS / Rocky / AlmaLinux / Fedora / RHEL / Oracle Linux** | `dnf` / `yum` | `systemd` | `amd64` / `arm64` / `armv7` |
| **Alpine Linux** | `apk` | `OpenRC` | `amd64` / `arm64` / `armv7` |
| **Arch Linux** | `pacman` | `systemd` | `amd64` / `arm64` |
| **openSUSE / SLES** | `zypper` | `systemd` | `amd64` / `arm64` |

### 2. 客户端全平台支持

所有平台客户端都可以**直接粘贴同一条自适应订阅链接**（`http://<服务器IP>:2096/sub/<Token>`）：

| 客户端平台 | 推荐客户端软件 | 自动返回格式 |
| --- | --- | --- |
| **iOS / iPadOS** | Shadowrocket / V2Box / Karing / Stash / sing-box (SFI) | Base64 / Clash YAML / sing-box JSON |
| **Android** | v2rayNG / Hiddify / FlClash / Clash Meta / sing-box (SFA) | Base64 / Clash YAML / sing-box JSON |
| **Windows** | Clash Verge Rev / v2rayN / FlClash / Hiddify / sing-box | Clash YAML / Base64 / sing-box JSON |
| **macOS** | Clash Verge Rev / Mihomo Party / Stash / sing-box (SFM) / Hiddify | Clash YAML / Base64 / sing-box JSON |
| **Linux 桌面端** | Clash Verge Rev / FlClash / NekoRay / sing-box | Clash YAML / Base64 / sing-box JSON |

> 提示：如果不希望长期暴露订阅端口，或者朋友用完手机/电脑已导入成功，可在 VPS 上执行 `vps-proxy sub off` 关闭订阅服务，已有节点连接不受任何影响；需要加新朋友时再执行 `vps-proxy sub on`。

---

## 一键安装

### Debian / Ubuntu / CentOS / Rocky / Alma / Fedora / Arch / openSUSE

在 VPS 上使用 `root` 执行：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/nilgnemiew/vps-proxy/main/install.sh)
```

### Alpine Linux

Alpine 默认没有预装 `bash` 和 `curl`，先装这两个基础工具再运行同一个脚本即可：

```sh
apk add --no-cache bash curl && bash <(curl -fsSL https://raw.githubusercontent.com/nilgnemiew/vps-proxy/main/install.sh)
```

---

## 常见端口组合预设

| 场景 | 实际占用端口 | 安装命令 |
| --- | --- | --- |
| **1. 默认双端口方案（推荐）** | `443 (TCP+UDP)` + `2096 (TCP 订阅)` | 直接运行默认一键命令即可 |
| **2. 云主机仅开放 80/443（如 Lightsail）** | `443 (TCP+UDP)` + `80 (TCP 订阅，链接自动省略 :80)` | `SUB_PORT=80 bash <(curl -fsSL https://raw.githubusercontent.com/nilgnemiew/vps-proxy/main/install.sh)` |
| **3. NAT VPS 单端口方案** | `20001 (TCP+UDP 共用，关闭订阅)` | `VLESS_PORT=20001 ENABLE_SUB=0 bash <(curl -fsSL https://raw.githubusercontent.com/nilgnemiew/vps-proxy/main/install.sh)` |

其他可选环境变量：
```bash
VLESS_PORT=443 HY2_PORT=443 SUB_PORT=2096 ENABLE_SUB=1 \
  SNI=www.microsoft.com HY2_SNI=bing.com NODE_PREFIX=MyVPS INIT_USER=default \
  bash <(curl -fsSL https://raw.githubusercontent.com/nilgnemiew/vps-proxy/main/install.sh)
```

---

## 防火墙与云厂商安全组提醒

- **本机防火墙**：脚本会自动配置 `UFW`、`firewalld`，并针对 Oracle Cloud Ubuntu/Debian 等带有默认 `REJECT`/`DROP` 策略的 `iptables` / `ip6tables` 自动在 `INPUT` 链首位插入放行规则并尝试持久化；若使用 `nftables` 会给出明确提示。
- **云厂商安全组**：脚本无法自动操作 AWS、GCP、Oracle Cloud、阿里云国际、腾讯云轻量等云控制台安全组，请确保外部防火墙已放行：

| 用途 | 协议与默认端口 | 说明 |
| --- | --- | --- |
| VLESS-Reality + Hysteria2 节点 | `TCP + UDP 443` | 默认双协议共用 443 |
| 多客户端自适应订阅 | `TCP 2096` | 如使用 `SUB_PORT=80` 则放行 `TCP 80`；导入后可 `vps-proxy sub off` 关闭 |

如安装后连不上，直接在 VPS 上运行 `vps-proxy check`，可一键自检服务状态、监听端口、本机回环订阅、防火墙规则及外部验证命令。

---

## 常用管理命令

安装完成后会自动注册全局命令 `vps-proxy`：

```bash
vps-proxy show [用户名]                  # 查看自适应订阅链接、二维码和导出文件路径
vps-proxy add alice                      # 给朋友新增独立账号并立即输出订阅链接与二维码
vps-proxy del alice                      # 删除指定账号并立即生效
vps-proxy port                           # 查看当前各端口与监听状态
vps-proxy port proxy 20001               # 同时热切换 VLESS+Hysteria2 共用端口（订阅刷新即生效）
vps-proxy port vless 8443                # 仅修改 VLESS-Reality TCP 端口
vps-proxy port hy2 9443                  # 仅修改 Hysteria2 UDP 端口
vps-proxy port sub 8080                  # 修改订阅 HTTP 服务端口
vps-proxy check                          # 自检端口监听、本机回环、防火墙与安全组放行清单
vps-proxy reset-sub [用户名]             # 重置指定用户的订阅 Token（旧订阅链接立即失效）
vps-proxy sub <on [端口]|off|status>     # 开启（可指定端口）、关闭或查看订阅 HTTP 服务状态
vps-proxy list                           # 列出所有用户及订阅链接
vps-proxy status                         # 查看系统环境、服务运行状态、端口与核心版本
vps-proxy update                         # 更新 sing-box 核心并刷新所有用户导出配置
vps-proxy uninstall                      # 彻底卸载并清理所有文件与服务
```

导出文件本地保存在 `/etc/sing-box/exports/` 下：
- `<用户名>-sub.txt`：纯 Base64 订阅内容
- `<用户名>-links.raw`：纯文本单行节点链接
- `<用户名>-links.txt`：订阅链接与单节点汇总
- `<用户名>-clash.yaml`：完整 Clash Verge / Mihomo / FlClash / Stash 配置（含完整离线绕过大陆规则）
- `<用户名>-singbox.json`：完整 sing-box 客户端配置（含官方 `.srs` 绕过大陆与 AI 规则集）
- `<用户名>-shadowrocket.conf`：Shadowrocket 配套绕过大陆规则配置

---

## 绕过大陆分流规则说明

除 v2ray 系纯节点订阅外，其他客户端配置均已开箱内置「**绕过局域网与大陆**」分流及防 DNS 污染策略：

- **Clash / Mihomo / FlClash / Stash（自动识别或 `?target=clash`）**：
  - 内置国内 DoH + 海外 DoH 与 `fallback-filter` 防 DNS 污染配置，提供 `节点选择`、`自动测速`、`AI 服务`、`全球直连`、`兜底分流` 五个策略组。
  - **完全离线内置规则**：覆盖局域网与私有 IP 段、AI 服务、Google/GitHub/Telegram 等常见海外服务与 Telegram IP 段（优先于 `GEOIP,CN` 匹配以防 DNS 污染）、`.cn` 与国内常见应用及 Apple/Windows/Steam 国内 CDN 直连、以及 `GEOIP,CN` 兜底直连；不依赖外部 `GEOSITE` 文件或远程规则下载，Stash 与各类 Mihomo 内核首次导入即可直接启用。
- **sing-box（SFI / SFA / SFM / 桌面端，自动识别或 `?target=singbox`）**：
  - 内置官方 SagerNet 二进制规则集 `geosite-private`、`geosite-cn`、`geosite-apple@cn`、`geosite-microsoft@cn`、`geosite-steam@cn`、`geoip-cn`（国内/局域网直连）以及 `geosite-openai`、`geosite-anthropic`（独立 `ai` 分组）、`geosite-geolocation-!cn`、Telegram IP 段（代理），支持 `clash_mode` 直连/全局模式切换，远程 `.srs` 文件全部通过代理下载并本地缓存。
- **Shadowrocket（iOS）**：
  - 在小火箭「首页」粘贴订阅链接导入双节点后，可在小火箭「配置」页面添加 `<你的订阅链接>?target=sr-conf`，一键导入配套的 `[General]` + `[Rule]` 绕过大陆分流配置。
- **v2ray 系客户端（v2rayN / v2rayNG / V2Box / Hiddify / Karing）**：
  - 导入订阅链接后，直接在客户端设置内开启自带的「绕过局域网和大陆」路由模式即可。

## 安全性说明

- 订阅链接路径使用 128-bit（32 位十六进制）高熵随机 Token，服务端采用 `hmac.compare_digest` 恒定时间校验。
- 订阅 HTTP 服务默认禁用路径/Token 日志记录、隐藏 `Server` 响应头并禁止缓存，防止订阅地址泄露到系统日志。
- 若某个朋友的订阅链接不小心泄露，可执行 `vps-proxy reset-sub <用户名>` 一键作废旧链接并生成新链接，不影响其他用户或已有节点密钥。
- 请遵守服务器所在地区及当地法律法规与 VPS 服务商的使用条款（ToS）。
