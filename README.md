# vps-proxy

一行命令在 Linux VPS 上搭建 **VLESS-Reality + Hysteria2** 双协议代理节点（基于单个 [sing-box](https://sing-box.sagernet.org/) 核心），无需域名与 SSL 证书，安装完成即可扫码或复制链接导入各类客户端。

## 特性

- **双协议冗余**：同时提供 **VLESS-Reality**（TCP 稳，适合全场景）与 **Hysteria2**（UDP 抗丢包，晚高峰/弱网更快），单核运行占用极低。
- **零域名门槛**：Reality 借用真实站点 TLS 握手，Hysteria2 自动签发自签证书，开箱即用。
- **多客户端直接导入**：自动输出通用分享链接、终端二维码、合并 Base64、完整 **Clash Verge / Mihomo YAML**（含自动测速与国内直连分流）以及 **sing-box JSON**。
- **多用户隔离**：支持 `vps-proxy add <用户名>` / `del <用户名>`，每人独立 UUID 与 Hysteria2 密码，互不影响。
- **内置防护与优化**：自动开启 TCP BBR、配置 UFW/firewalld 防火墙、屏蔽内网 IP 与 BT/P2P 流量。

## 一键安装

在 VPS 上使用 `root` 执行：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/nilgnemiew/vps-proxy/main/install.sh)
```

> 如需自定义端口或伪装域名，可在命令前加环境变量：
> ```bash
> VLESS_PORT=8443 HY2_PORT=9443 SNI=www.microsoft.com NODE_PREFIX=MyVPS \
>   bash <(curl -fsSL https://raw.githubusercontent.com/nilgnemiew/vps-proxy/main/install.sh)
> ```

## 客户端导入方式

脚本执行完成后，终端会直接输出所有导入信息，并保存到 `/etc/sing-box/exports/`：

| 客户端 | 推荐导入方式 |
| --- | --- |
| **Shadowrocket / V2Box / v2rayNG / Hiddify（手机）** | 打开 App 扫一扫终端打印的 **VLESS-Reality** 和 **Hysteria2** 二维码 |
| **v2rayN / Hiddify / Nekoray（电脑）** | 复制 `vless://...` 和 `hysteria2://...` 链接，在软件内直接粘贴导入 |
| **Clash Verge Rev / Mihomo / FlClash** | 下载 `/etc/sing-box/exports/<用户名>-clash.yaml` 并直接拖入客户端 |
| **sing-box / SFI / SFA** | 导入 `/etc/sing-box/exports/<用户名>-singbox.json` |

> **云厂商安全组提醒**：如果 VPS 托管在 AWS、GCP、Oracle Cloud、阿里云国际等平台，请记得在云控制台安全组放行 `TCP 443`（VLESS）与 `UDP 8443`（Hysteria2）（或你自定义的端口）。

## 常用管理命令

安装完成后会自动注册全局命令 `vps-proxy`：

```bash
vps-proxy show [用户名]       # 查看分享链接、二维码和导出文件路径
vps-proxy add alice           # 给朋友新增独立账号并立即输出二维码
vps-proxy del alice           # 删除指定账号并立即生效
vps-proxy list                # 列出所有用户
vps-proxy status              # 查看服务运行状态、端口与核心版本
vps-proxy update              # 更新 sing-box 到最新稳定版
vps-proxy uninstall           # 彻底卸载并清理所有配置
```

## 注意事项

- 支持 Debian / Ubuntu / CentOS / Rocky / AlmaLinux（`amd64` / `arm64` / `armv7`）。
- 请遵守服务器所在地区及当地法律法规与 VPS 服务商的使用条款（ToS）。
