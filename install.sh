#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# vps-proxy: One-command VLESS-Reality + Hysteria2 setup powered by sing-box
# Repository: https://github.com/nilgnemiew/vps-proxy
# ==============================================================================

REPO_RAW_URL="https://raw.githubusercontent.com/nilgnemiew/vps-proxy/main/install.sh"
INSTALL_DIR="/etc/sing-box"
EXPORT_DIR="${INSTALL_DIR}/exports"
META_FILE="${INSTALL_DIR}/meta.env"
USERS_FILE="${INSTALL_DIR}/users.json"
CONFIG_FILE="${INSTALL_DIR}/config.json"
HY2_CERT="${INSTALL_DIR}/hy2.crt"
HY2_KEY="${INSTALL_DIR}/hy2.key"
SINGBOX_BIN="/usr/local/bin/sing-box"
CLI_BIN="/usr/local/bin/vps-proxy"
SERVICE_FILE="/etc/systemd/system/sing-box.service"

# Defaults (can be overridden via environment variables during install)
DEFAULT_VLESS_PORT="${VLESS_PORT:-443}"
DEFAULT_HY2_PORT="${HY2_PORT:-8443}"
DEFAULT_SNI="${SNI:-www.microsoft.com}"
DEFAULT_HY2_SNI="${HY2_SNI:-bing.com}"
DEFAULT_NODE_PREFIX="${NODE_PREFIX:-MyVPS}"
DEFAULT_USER="${INIT_USER:-default}"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

log_info()  { echo -e "${CYAN}[INFO]${NC} $*"; }
log_ok()    { echo -e "${GREEN}[OK]${NC} $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*" >&2; }

require_root() {
  if [[ ${EUID} -ne 0 ]]; then
    log_error "请使用 root 权限运行，例如：sudo $0 $*"
    exit 1
  fi
}

validate_username() {
  local name="$1"
  if [[ ! "$name" =~ ^[a-zA-Z0-9._-]{1,32}$ ]]; then
    log_error "用户名仅支持 1-32 位字母、数字、点、下划线或短横线：'$name'"
    exit 1
  fi
}

validate_port() {
  local port="$1"
  if [[ ! "$port" =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then
    log_error "端口号无效：'$port'（需在 1-65535 之间）"
    exit 1
  fi
}

detect_arch() {
  local arch
  arch="$(uname -m)"
  case "$arch" in
    x86_64|amd64)  echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    armv7l)        echo "armv7" ;;
    *)
      log_error "不支持的 CPU 架构：$arch"
      exit 1
      ;;
  esac
}

install_dependencies() {
  log_info "安装基础依赖 (curl, jq, openssl, qrencode, tar)..."
  if command -v apt-get >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y >/dev/null
    apt-get install -y curl jq openssl qrencode tar ca-certificates iproute2 >/dev/null
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y epel-release >/dev/null 2>&1 || true
    dnf install -y curl jq openssl qrencode tar ca-certificates iproute >/dev/null
  elif command -v yum >/dev/null 2>&1; then
    yum install -y epel-release >/dev/null 2>&1 || true
    yum install -y curl jq openssl qrencode tar ca-certificates iproute >/dev/null
  else
    log_error "未识别的包管理器，请手动安装 curl jq openssl qrencode tar"
    exit 1
  fi
}

get_latest_singbox_version() {
  local final_url tag
  final_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/SagerNet/sing-box/releases/latest)"
  tag="${final_url##*/}"
  if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    log_error "无法解析 sing-box 最新版本号（获取结果：${tag}）"
    exit 1
  fi
  echo "${tag#v}"
}

install_singbox() {
  local arch version tarball url tmp_dir
  arch="$(detect_arch)"
  version="${SINGBOX_VERSION:-$(get_latest_singbox_version)}"
  tarball="sing-box-${version}-linux-${arch}.tar.gz"
  url="https://github.com/SagerNet/sing-box/releases/download/v${version}/${tarball}"

  log_info "下载 sing-box v${version} (linux-${arch})..."
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' RETURN

  curl -fsSL "$url" -o "${tmp_dir}/${tarball}"
  tar -xzf "${tmp_dir}/${tarball}" -C "$tmp_dir"
  install -m 755 "${tmp_dir}/sing-box-${version}-linux-${arch}/sing-box" "$SINGBOX_BIN"
  log_ok "已安装 sing-box v${version}"
}

install_cli_shortcut() {
  local self="${BASH_SOURCE[0]:-}"
  if [[ -n "$self" && -f "$self" && "$(realpath "$self" 2>/dev/null || echo "$self")" != "$CLI_BIN" ]]; then
    install -m 755 "$self" "$CLI_BIN"
  elif [[ ! -x "$CLI_BIN" ]]; then
    curl -fsSL "$REPO_RAW_URL" -o "$CLI_BIN"
    chmod 755 "$CLI_BIN"
  fi
}

detect_public_ip() {
  local ip
  ip="$(curl -fsS4 --max-time 8 https://api.ipify.org 2>/dev/null || curl -fsS4 --max-time 8 https://ifconfig.me 2>/dev/null || true)"
  if [[ -z "$ip" ]]; then
    ip="$(curl -fsS6 --max-time 8 https://api64.ipify.org 2>/dev/null || true)"
  fi
  if [[ -z "$ip" ]]; then
    log_error "无法自动获取服务器公网 IP，可通过 SERVER_IP=你的IP 重新运行"
    exit 1
  fi
  echo "$ip"
}

check_port_available() {
  local proto="$1" port="$2"
  if command -v ss >/dev/null 2>&1; then
    local flag="-tln"
    [[ "$proto" == "udp" ]] && flag="-uln"
    if ss "$flag" | awk '{print $4}' | grep -Eq "(:|\])${port}$"; then
      log_warn "检测到 ${proto^^} 端口 ${port} 已被占用，如果启动失败请更换端口（如 VLESS_PORT=8443 HY2_PORT=9443）"
    fi
  fi
}

enable_bbr() {
  if ! sysctl net.ipv4.tcp_congestion_control 2>/dev/null | grep -q bbr; then
    log_info "开启 TCP BBR 拥塞控制..."
    cat >> /etc/sysctl.conf <<EOF

# Added by vps-proxy
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF
    sysctl -p >/dev/null 2>&1 || true
  fi
}

open_firewall_ports() {
  local vless_port="$1" hy2_port="$2"
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
    log_info "配置 UFW 放行端口 ${vless_port}/tcp 与 ${hy2_port}/udp..."
    ufw allow "${vless_port}/tcp" >/dev/null 2>&1 || true
    ufw allow "${hy2_port}/udp" >/dev/null 2>&1 || true
  elif command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld; then
    log_info "配置 firewalld 放行端口 ${vless_port}/tcp 与 ${hy2_port}/udp..."
    firewall-cmd --permanent --add-port="${vless_port}/tcp" >/dev/null 2>&1 || true
    firewall-cmd --permanent --add-port="${hy2_port}/udp" >/dev/null 2>&1 || true
    firewall-cmd --reload >/dev/null 2>&1 || true
  fi
}

generate_hy2_cert() {
  local sni="$1"
  openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$HY2_KEY" -out "$HY2_CERT" \
    -subj "/CN=${sni}" -days 3650 >/dev/null 2>&1
  chmod 600 "$HY2_KEY"
  chmod 644 "$HY2_CERT"
}

write_systemd_service() {
  cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=sing-box proxy service (managed by vps-proxy)
Documentation=https://sing-box.sagernet.org
After=network.target nss-lookup.target

[Service]
Type=simple
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
ExecStart=${SINGBOX_BIN} run -c ${CONFIG_FILE}
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=5s
LimitNOFILE=infinity

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable sing-box >/dev/null 2>&1
}

load_meta() {
  if [[ ! -f "$META_FILE" || ! -f "$USERS_FILE" ]]; then
    log_error "尚未初始化配置，请先执行安装：vps-proxy install"
    exit 1
  fi
  # shellcheck source=/dev/null
  source "$META_FILE"
}

render_server_config() {
  load_meta

  local vless_users hy2_users
  vless_users="$(jq '[.[] | {name: .name, uuid: .uuid, flow: "xtls-rprx-vision"}]' "$USERS_FILE")"
  hy2_users="$(jq '[.[] | {name: .name, password: .hy2_password}]' "$USERS_FILE")"

  jq -n \
    --argjson vless_port "$VLESS_PORT" \
    --argjson hy2_port "$HY2_PORT" \
    --arg sni "$SNI" \
    --arg private_key "$PRIVATE_KEY" \
    --arg short_id "$SHORT_ID" \
    --arg hy2_cert "$HY2_CERT" \
    --arg hy2_key "$HY2_KEY" \
    --argjson vless_users "$vless_users" \
    --argjson hy2_users "$hy2_users" \
    '{
      log: {
        level: "warn",
        timestamp: true
      },
      inbounds: [
        {
          type: "vless",
          tag: "vless-in",
          listen: "::",
          listen_port: $vless_port,
          users: $vless_users,
          tls: {
            enabled: true,
            server_name: $sni,
            reality: {
              enabled: true,
              handshake: {
                server: $sni,
                server_port: 443
              },
              private_key: $private_key,
              short_id: [$short_id]
            }
          }
        },
        {
          type: "hysteria2",
          tag: "hy2-in",
          listen: "::",
          listen_port: $hy2_port,
          users: $hy2_users,
          tls: {
            enabled: true,
            alpn: ["h3"],
            certificate_path: $hy2_cert,
            key_path: $hy2_key
          }
        }
      ],
      outbounds: [
        {
          type: "direct",
          tag: "direct"
        }
      ],
      route: {
        rules: [
          { action: "sniff" },
          { protocol: "bittorrent", action: "reject" },
          { ip_is_private: true, action: "reject" }
        ],
        final: "direct"
      }
    }' > "$CONFIG_FILE"

  chmod 600 "$CONFIG_FILE"
  if ! "$SINGBOX_BIN" check -c "$CONFIG_FILE" >/dev/null 2>&1; then
    log_error "生成的 sing-box 配置校验失败，详细信息："
    "$SINGBOX_BIN" check -c "$CONFIG_FILE"
    exit 1
  fi
}

restart_service() {
  systemctl restart sing-box
  sleep 1
  if ! systemctl is-active --quiet sing-box; then
    log_error "sing-box 启动失败！最近日志如下："
    journalctl -u sing-box -n 20 --no-pager
    exit 1
  fi
}

format_link_host() {
  local ip="$1"
  if [[ "$ip" == *:* ]]; then
    echo "[${ip}]"
  else
    echo "$ip"
  fi
}

export_user_files() {
  local name="$1"
  load_meta

  local user_json uuid hy2_password link_host vless_name hy2_name vless_link hy2_link sub_b64
  user_json="$(jq -e --arg n "$name" '.[] | select(.name == $n)' "$USERS_FILE" 2>/dev/null || true)"
  if [[ -z "$user_json" ]]; then
    log_error "未找到用户：${name}"
    exit 1
  fi

  uuid="$(echo "$user_json" | jq -r '.uuid')"
  hy2_password="$(echo "$user_json" | jq -r '.hy2_password')"
  link_host="$(format_link_host "$SERVER_IP")"

  vless_name="${NODE_PREFIX}-${name}-VLESS"
  hy2_name="${NODE_PREFIX}-${name}-HY2"

  vless_link="vless://${uuid}@${link_host}:${VLESS_PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${SNI}&fp=chrome&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&type=tcp#${vless_name}"
  hy2_link="hysteria2://${hy2_password}@${link_host}:${HY2_PORT}/?sni=${HY2_SNI}&insecure=1&alpn=h3#${hy2_name}"
  sub_b64="$(printf '%s\n%s\n' "$vless_link" "$hy2_link" | base64 | tr -d '\n')"

  mkdir -p "$EXPORT_DIR"
  chmod 700 "$EXPORT_DIR"

  # 1. Plain links & summary
  cat > "${EXPORT_DIR}/${name}-links.txt" <<EOF
==================== 用户: ${name} ====================
[1] VLESS-Reality（TCP 稳，适合全场景）
${vless_link}

[2] Hysteria2（UDP 抗丢包，晚高峰/弱网更快）
${hy2_link}

[3] 合并 Base64（部分客户端可一次性导入双节点）
${sub_b64}
=======================================================
EOF
  chmod 600 "${EXPORT_DIR}/${name}-links.txt"

  # 2. Full Clash Verge / Mihomo YAML profile
  cat > "${EXPORT_DIR}/${name}-clash.yaml" <<EOF
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: true

dns:
  enable: true
  enhanced-mode: fake-ip
  nameserver:
    - 223.5.5.5
    - 119.29.29.29
  fallback:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query

proxies:
  - name: ${vless_name}
    type: vless
    server: ${SERVER_IP}
    port: ${VLESS_PORT}
    uuid: ${uuid}
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: ${SNI}
    client-fingerprint: chrome
    reality-opts:
      public-key: ${PUBLIC_KEY}
      short-id: ${SHORT_ID}

  - name: ${hy2_name}
    type: hysteria2
    server: ${SERVER_IP}
    port: ${HY2_PORT}
    password: ${hy2_password}
    sni: ${HY2_SNI}
    skip-cert-verify: true
    alpn:
      - h3

proxy-groups:
  - name: 节点选择
    type: select
    proxies:
      - 自动测速
      - ${vless_name}
      - ${hy2_name}
      - DIRECT
  - name: 自动测速
    type: url-test
    proxies:
      - ${vless_name}
      - ${hy2_name}
    url: https://www.gstatic.com/generate_204
    interval: 300
    tolerance: 50

rules:
  - GEOIP,PRIVATE,DIRECT,no-resolve
  - GEOIP,CN,DIRECT
  - MATCH,节点选择
EOF
  chmod 600 "${EXPORT_DIR}/${name}-clash.yaml"

  # 3. sing-box client JSON (SFI / SFA / desktop sing-box)
  jq -n \
    --arg server "$SERVER_IP" \
    --argjson vless_port "$VLESS_PORT" \
    --argjson hy2_port "$HY2_PORT" \
    --arg uuid "$uuid" \
    --arg sni "$SNI" \
    --arg pbk "$PUBLIC_KEY" \
    --arg sid "$SHORT_ID" \
    --arg hy2_pw "$hy2_password" \
    --arg hy2_sni "$HY2_SNI" \
    --arg vless_tag "$vless_name" \
    --arg hy2_tag "$hy2_name" \
    '{
      log: { level: "warn" },
      inbounds: [
        {
          type: "mixed",
          tag: "mixed-in",
          listen: "127.0.0.1",
          listen_port: 2080
        }
      ],
      outbounds: [
        {
          type: "selector",
          tag: "proxy",
          outbounds: ["auto", $vless_tag, $hy2_tag, "direct"],
          default: "auto"
        },
        {
          type: "urltest",
          tag: "auto",
          outbounds: [$vless_tag, $hy2_tag],
          url: "https://www.gstatic.com/generate_204",
          interval: "5m"
        },
        {
          type: "vless",
          tag: $vless_tag,
          server: $server,
          server_port: $vless_port,
          uuid: $uuid,
          flow: "xtls-rprx-vision",
          tls: {
            enabled: true,
            server_name: $sni,
            utls: { enabled: true, fingerprint: "chrome" },
            reality: {
              enabled: true,
              public_key: $pbk,
              short_id: $sid
            }
          }
        },
        {
          type: "hysteria2",
          tag: $hy2_tag,
          server: $server,
          server_port: $hy2_port,
          password: $hy2_pw,
          tls: {
            enabled: true,
            server_name: $hy2_sni,
            insecure: true,
            alpn: ["h3"]
          }
        },
        {
          type: "direct",
          tag: "direct"
        }
      ],
      route: {
        rules: [
          { ip_is_private: true, outbound: "direct" }
        ],
        final: "proxy"
      }
    }' > "${EXPORT_DIR}/${name}-singbox.json"
  chmod 600 "${EXPORT_DIR}/${name}-singbox.json"
}

print_user_info() {
  local name="$1"
  export_user_files "$name"

  local vless_link hy2_link
  vless_link="$(sed -n '3p' "${EXPORT_DIR}/${name}-links.txt")"
  hy2_link="$(sed -n '6p' "${EXPORT_DIR}/${name}-links.txt")"

  echo ""
  cat "${EXPORT_DIR}/${name}-links.txt"
  echo ""
  echo -e "${GREEN}【扫码导入 - VLESS-Reality】${NC}"
  qrencode -t ANSIUTF8 "$vless_link"
  echo ""
  echo -e "${GREEN}【扫码导入 - Hysteria2】${NC}"
  qrencode -t ANSIUTF8 "$hy2_link"
  echo ""
  echo -e "${CYAN}已生成的客户端配置文件：${NC}"
  echo "  • 文本链接:       ${EXPORT_DIR}/${name}-links.txt"
  echo "  • Clash Verge:    ${EXPORT_DIR}/${name}-clash.yaml"
  echo "  • sing-box JSON:  ${EXPORT_DIR}/${name}-singbox.json"
  echo ""
  echo -e "${YELLOW}提示：${NC}如果使用云厂商 VPS（AWS / GCP / Oracle / 阿里云等），请在云控制台安全组放行："
  echo "  • TCP ${VLESS_PORT} (VLESS-Reality)"
  echo "  • UDP ${HY2_PORT} (Hysteria2)"
  echo ""
  echo "常用管理命令：vps-proxy show | add <名> | del <名> | list | status | update | uninstall"
}

cmd_install() {
  require_root "$@"
  local force=0
  if [[ "${1:-}" == "--force" ]]; then
    force=1
  fi

  if [[ -f "$META_FILE" && "$force" -eq 0 ]]; then
    log_warn "检测到已安装 vps-proxy，跳过重复初始化（如需重装请加 --force）。"
    install_cli_shortcut
    local first_user
    first_user="$(jq -r '.[0].name // empty' "$USERS_FILE")"
    if [[ -n "$first_user" ]]; then
      print_user_info "$first_user"
    fi
    return 0
  fi

  validate_port "$DEFAULT_VLESS_PORT"
  validate_port "$DEFAULT_HY2_PORT"
  validate_username "$DEFAULT_USER"

  install_dependencies
  install_singbox
  install_cli_shortcut

  mkdir -p "$INSTALL_DIR" "$EXPORT_DIR"
  chmod 700 "$INSTALL_DIR" "$EXPORT_DIR"

  check_port_available tcp "$DEFAULT_VLESS_PORT"
  check_port_available udp "$DEFAULT_HY2_PORT"

  log_info "生成 Reality 密钥对与 Hysteria2 自签证书..."
  local keypair private_key public_key short_id server_ip uuid hy2_password
  keypair="$("$SINGBOX_BIN" generate reality-keypair)"
  private_key="$(echo "$keypair" | awk -F':' '/PrivateKey/ {gsub(/ /,"",$2); print $2}' | tr -d '\r\n')"
  public_key="$(echo "$keypair" | awk -F':' '/PublicKey/ {gsub(/ /,"",$2); print $2}' | tr -d '\r\n')"
  short_id="$("$SINGBOX_BIN" generate rand --hex 8)"
  server_ip="${SERVER_IP:-$(detect_public_ip)}"

  generate_hy2_cert "$DEFAULT_HY2_SNI"

  cat > "$META_FILE" <<EOF
SERVER_IP='${server_ip}'
VLESS_PORT='${DEFAULT_VLESS_PORT}'
HY2_PORT='${DEFAULT_HY2_PORT}'
SNI='${DEFAULT_SNI}'
HY2_SNI='${DEFAULT_HY2_SNI}'
NODE_PREFIX='${DEFAULT_NODE_PREFIX}'
PRIVATE_KEY='${private_key}'
PUBLIC_KEY='${public_key}'
SHORT_ID='${short_id}'
EOF
  chmod 600 "$META_FILE"

  uuid="$("$SINGBOX_BIN" generate uuid)"
  hy2_password="$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 24)"

  jq -n \
    --arg name "$DEFAULT_USER" \
    --arg uuid "$uuid" \
    --arg hy2_password "$hy2_password" \
    '[{name: $name, uuid: $uuid, hy2_password: $hy2_password}]' > "$USERS_FILE"
  chmod 600 "$USERS_FILE"

  render_server_config
  enable_bbr
  open_firewall_ports "$DEFAULT_VLESS_PORT" "$DEFAULT_HY2_PORT"
  write_systemd_service
  restart_service

  log_ok "部署完成！已安装快捷管理命令：vps-proxy"
  print_user_info "$DEFAULT_USER"
}

cmd_add() {
  require_root "$@"
  load_meta
  local name="${1:-}"
  if [[ -z "$name" ]]; then
    log_error "请指定用户名，例如：vps-proxy add alice"
    exit 1
  fi
  validate_username "$name"

  if jq -e --arg n "$name" '.[] | select(.name == $n)' "$USERS_FILE" >/dev/null 2>&1; then
    log_error "用户 '${name}' 已存在，可用 vps-proxy show ${name} 查看其配置"
    exit 1
  fi

  local uuid hy2_password tmp_file
  uuid="$("$SINGBOX_BIN" generate uuid)"
  hy2_password="$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 24)"

  tmp_file="$(mktemp)"
  jq --arg name "$name" --arg uuid "$uuid" --arg pw "$hy2_password" \
    '. + [{name: $name, uuid: $uuid, hy2_password: $pw}]' "$USERS_FILE" > "$tmp_file"
  mv "$tmp_file" "$USERS_FILE"
  chmod 600 "$USERS_FILE"

  render_server_config
  restart_service
  log_ok "已添加用户：${name}"
  print_user_info "$name"
}

cmd_del() {
  require_root "$@"
  load_meta
  local name="${1:-}"
  if [[ -z "$name" ]]; then
    log_error "请指定要删除的用户名，例如：vps-proxy del alice"
    exit 1
  fi
  validate_username "$name"

  if ! jq -e --arg n "$name" '.[] | select(.name == $n)' "$USERS_FILE" >/dev/null 2>&1; then
    log_error "用户 '${name}' 不存在"
    exit 1
  fi

  local count
  count="$(jq 'length' "$USERS_FILE")"
  if (( count <= 1 )); then
    log_error "至少需要保留 1 个用户；如需彻底清除请运行 vps-proxy uninstall"
    exit 1
  fi

  local tmp_file
  tmp_file="$(mktemp)"
  jq --arg n "$name" '[.[] | select(.name != $n)]' "$USERS_FILE" > "$tmp_file"
  mv "$tmp_file" "$USERS_FILE"
  chmod 600 "$USERS_FILE"

  rm -f "${EXPORT_DIR}/${name}-links.txt" "${EXPORT_DIR}/${name}-clash.yaml" "${EXPORT_DIR}/${name}-singbox.json"

  render_server_config
  restart_service
  log_ok "已删除用户 '${name}' 并立即生效"
}

cmd_list() {
  require_root "$@"
  load_meta
  echo "当前用户列表："
  jq -r '.[] | "  - \(.name) (UUID: \(.uuid))"' "$USERS_FILE"
}

cmd_show() {
  require_root "$@"
  load_meta
  local name="${1:-}"
  if [[ -z "$name" ]]; then
    name="$(jq -r '.[0].name // empty' "$USERS_FILE")"
  fi
  if [[ -z "$name" ]]; then
    log_error "当前没有任何用户"
    exit 1
  fi
  print_user_info "$name"
}

cmd_status() {
  require_root "$@"
  load_meta
  echo "服务状态："
  systemctl status sing-box --no-pager -l | head -n 15 || true
  echo ""
  echo "监听信息："
  echo "  • 服务器 IP:      ${SERVER_IP}"
  echo "  • VLESS-Reality:  TCP ${VLESS_PORT} (SNI: ${SNI})"
  echo "  • Hysteria2:      UDP ${HY2_PORT} (SNI: ${HY2_SNI})"
  echo "  • sing-box 版本:  $("$SINGBOX_BIN" version | head -n 1)"
}

cmd_update() {
  require_root "$@"
  install_singbox
  if [[ -f "$CONFIG_FILE" ]]; then
    restart_service
  fi
  log_ok "sing-box 已更新并重启完成"
}

cmd_uninstall() {
  require_root "$@"
  log_warn "正在卸载 vps-proxy 及 sing-box..."
  systemctl stop sing-box >/dev/null 2>&1 || true
  systemctl disable sing-box >/dev/null 2>&1 || true
  rm -f "$SERVICE_FILE" "$SINGBOX_BIN" "$CLI_BIN"
  rm -rf "$INSTALL_DIR"
  systemctl daemon-reload >/dev/null 2>&1 || true
  log_ok "卸载完成"
}

print_usage() {
  cat <<EOF
vps-proxy — 一键部署与管理 VLESS-Reality + Hysteria2 双协议代理

用法:
  vps-proxy install [--force]   安装并初始化双协议节点（默认命令）
  vps-proxy show [用户名]       查看分享链接、二维码及导出文件路径
  vps-proxy add <用户名>        新增独立用户（独立 UUID 与 HY2 密码）
  vps-proxy del <用户名>        删除指定用户并立即生效
  vps-proxy list                列出所有用户
  vps-proxy status              查看服务状态与端口信息
  vps-proxy update              更新 sing-box 核心到最新稳定版
  vps-proxy uninstall           彻底卸载并清理所有文件

自定义环境变量（安装时可选）:
  VLESS_PORT=443 HY2_PORT=8443 SNI=www.microsoft.com NODE_PREFIX=MyVPS
EOF
}

main() {
  local cmd="${1:-install}"
  shift || true
  case "$cmd" in
    install)   cmd_install "$@" ;;
    add)       cmd_add "$@" ;;
    del|rm)    cmd_del "$@" ;;
    list|ls)   cmd_list "$@" ;;
    show)      cmd_show "$@" ;;
    status)    cmd_status "$@" ;;
    update)    cmd_update "$@" ;;
    uninstall) cmd_uninstall "$@" ;;
    -h|--help|help) print_usage ;;
    *)
      log_error "未知子命令：$cmd"
      print_usage
      exit 1
      ;;
  esac
}

if [[ -z "${BASH_SOURCE[0]:-}" || "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
