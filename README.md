# vps-proxy

一行命令在多款 Linux VPS 上搭建 **VLESS-Reality + Hysteria2** 双协议代理节点（基于单个 [sing-box](https://sing-box.sagernet.org/) 静态核心），免域名免证书，并自带**多客户端自适应订阅链接**，安装完成即可给 iOS / Android / Windows / macOS / Linux 各平台客户端直接导入使用。

## 特性

- **多系统服务端支持**：自动适配主流 Linux 发行版及 `systemd` / `OpenRC` 服务管理，采用无 CGO 静态二进制，兼容 glibc 与 musl（Alpine）。
- **一个订阅链接通吃全平台客户端**：内置轻量级订阅服务（默认 TCP `2096`），根据客户端 `User-Agent` 自动返回最匹配的格式：
  - Clash / Mihomo / FlClash / Stash → 完整 YAML（含测速组与国内直连分流）
  - sing-box（SFI / SFA / SFM / 桌面端） → 完整 JSON 配置（含 TUN 与国内直连规则集）
  - Shadowrocket / v2rayNG / v2rayN / V2Box / Hiddify / Karing → 通用 Base64 节点列表
  - 也支持在订阅链接后手动拼接 `?target=clash` / `?target=singbox` / `?target=base64` / `?target=links`
- **双协议冗余**：同时提供 **VLESS-Reality**（TCP 稳，适合全场景）与 **Hysteria2**（UDP 抗丢包，晚高峰/弱网更快），单核运行占用极低。
- **多用户隔离**：支持 `vps-proxy add <用户名>` / `del <用户名>` / `reset-sub [用户名]`，每人独立 UUID、Hysteria2 密码与独立订阅 Token，互不影响。
- **安全与优化**：自动开启 TCP BBR（`/etc/sysctl.d/99-vps-proxy.conf`）、配置 UFW/firewalld、屏蔽内网 IP 与 BT/P2P 流量；128-bit 随机订阅 Token、恒定时间校验、不记录访问日志，导入后还可用 `vps-proxy sub off` 随时关闭订阅端口。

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

### 自定义安装环境变量（可选）

可在命令前加环境变量覆盖默认端口或关闭订阅服务：

```bash
VLESS_PORT=8443 HY2_PORT=9443 SUB_PORT=2096 ENABLE_SUB=1 \
  SNI=www.microsoft.com HY2_SNI=bing.com NODE_PREFIX=MyVPS INIT_USER=default \
  bash <(curl -fsSL https://raw.githubusercontent.com/nilgnemiew/vps-proxy/main/install.sh)
```

- 不想启用 HTTP 订阅服务时，传入 `ENABLE_SUB=0`（或 `SUB_PORT=0`），脚本仍会在本地生成所有客户端文件与二维码。

---

## 云厂商安全组提醒

如果 VPS 托管在 AWS、GCP、Oracle Cloud、阿里云国际、腾讯云轻量等平台，请在云控制台安全组放行以下端口（或你自定义的对应端口）：

- `TCP 443` — VLESS-Reality 节点端口
- `UDP 8443` — Hysteria2 节点端口
- `TCP 2096` — 多客户端自适应订阅链接端口（若不需要远程订阅，可执行 `vps-proxy sub off` 关闭）

---

## 常用管理命令

安装完成后会自动注册全局命令 `vps-proxy`：

```bash
vps-proxy show [用户名]       # 查看自适应订阅链接、二维码和导出文件路径
vps-proxy add alice           # 给朋友新增独立账号并立即输出订阅链接与二维码
vps-proxy del alice           # 删除指定账号并立即生效
vps-proxy reset-sub [用户名]  # 重置指定用户的订阅 Token（旧订阅链接立即失效）
vps-proxy sub <on|off|status> # 开启、关闭或查看订阅 HTTP 服务状态
vps-proxy list                # 列出所有用户及订阅链接
vps-proxy status              # 查看系统环境、服务运行状态、端口与核心版本
vps-proxy update              # 更新 sing-box 核心并刷新所有用户导出配置
vps-proxy uninstall           # 彻底卸载并清理所有文件与服务
```

导出文件本地保存在 `/etc/sing-box/exports/` 下：
- `<用户名>-sub.txt`：纯 Base64 订阅内容
- `<用户名>-links.raw`：纯文本单行节点链接
- `<用户名>-links.txt`：订阅链接与单节点汇总
- `<用户名>-clash.yaml`：完整 Clash Verge / Mihomo 配置
- `<用户名>-singbox.json`：完整 sing-box 客户端配置

## 安全性说明

- 订阅链接路径使用 128-bit（32 位十六进制）高熵随机 Token，服务端采用 `hmac.compare_digest` 恒定时间校验。
- 订阅 HTTP 服务默认禁用路径/Token 日志记录、隐藏 `Server` 响应头并禁止缓存，防止订阅地址泄露到系统日志。
- 若某个朋友的订阅链接不小心泄露，可执行 `vps-proxy reset-sub <用户名>` 一键作废旧链接并生成新链接，不影响其他用户或已有节点密钥。
- 请遵守服务器所在地区及当地法律法规与 VPS 服务商的使用条款（ToS）。
