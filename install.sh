#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# vps-proxy: One-command VLESS-Reality + Hysteria2 setup powered by sing-box
# Repository: https://github.com/nilgnemiew/vps-proxy
# ==============================================================================

REPO_RAW_URL="https://raw.githubusercontent.com/nilgnemiew/vps-proxy/main/install.sh"
INSTALL_DIR="/etc/sing-box"
EXPORT_DIR="${INSTALL_DIR}/exports"
LIB_DIR="/usr/local/lib/vps-proxy"
SUB_SERVER_SCRIPT="${LIB_DIR}/sub-server.py"
META_FILE="${INSTALL_DIR}/meta.env"
USERS_FILE="${INSTALL_DIR}/users.json"
CONFIG_FILE="${INSTALL_DIR}/config.json"
HY2_CERT="${INSTALL_DIR}/hy2.crt"
HY2_KEY="${INSTALL_DIR}/hy2.key"
SINGBOX_BIN="/usr/local/bin/sing-box"
CLI_BIN="/usr/local/bin/vps-proxy"
SYSCTL_FILE="/etc/sysctl.d/99-vps-proxy.conf"
SINGBOX_SYSTEMD_FILE="/etc/systemd/system/sing-box.service"
SUB_SYSTEMD_FILE="/etc/systemd/system/vps-proxy-sub.service"
SINGBOX_OPENRC_FILE="/etc/init.d/sing-box"
SUB_OPENRC_FILE="/etc/init.d/vps-proxy-sub"

# Defaults (can be overridden via environment variables during install)
DEFAULT_VLESS_PORT="${VLESS_PORT:-443}"
DEFAULT_HY2_PORT="${HY2_PORT:-8443}"
DEFAULT_SUB_PORT="${SUB_PORT:-2096}"
DEFAULT_ENABLE_SUB="${ENABLE_SUB:-1}"
DEFAULT_SNI="${SNI:-www.microsoft.com}"
DEFAULT_HY2_SNI="${HY2_SNI:-bing.com}"
DEFAULT_NODE_PREFIX="${NODE_PREFIX:-MyVPS}"
DEFAULT_USER="${INIT_USER:-default}"

if [[ "$DEFAULT_SUB_PORT" == "0" ]]; then
  DEFAULT_ENABLE_SUB="0"
fi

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

detect_os_name() {
  if [[ -r /etc/os-release ]]; then
    (
      # shellcheck source=/dev/null
      . /etc/os-release
      printf '%s\n' "${PRETTY_NAME:-$(uname -sr)}"
    )
  else
    uname -sr
  fi
}

detect_init_system() {
  if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
    echo "systemd"
  elif command -v rc-service >/dev/null 2>&1 && command -v rc-update >/dev/null 2>&1; then
    echo "openrc"
  else
    log_error "未检测到 systemd 或 OpenRC，无法注册后台服务"
    exit 1
  fi
}

install_dependencies() {
  log_info "安装基础依赖 (curl, jq, openssl, tar, python3, qrencode)..."
  if command -v apt-get >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y >/dev/null
    apt-get install -y curl jq openssl tar ca-certificates iproute2 python3 >/dev/null
    apt-get install -y qrencode >/dev/null 2>&1 || true
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y epel-release >/dev/null 2>&1 || true
    dnf install -y curl jq openssl tar ca-certificates iproute python3 >/dev/null
    dnf install -y qrencode >/dev/null 2>&1 || true
  elif command -v yum >/dev/null 2>&1; then
    yum install -y epel-release >/dev/null 2>&1 || true
    yum install -y curl jq openssl tar ca-certificates iproute python3 >/dev/null
    yum install -y qrencode >/dev/null 2>&1 || true
  elif command -v apk >/dev/null 2>&1; then
    apk add --no-cache bash coreutils curl jq openssl tar ca-certificates iproute2 python3 >/dev/null
    apk add --no-cache libqrencode-tools >/dev/null 2>&1 || true
  elif command -v pacman >/dev/null 2>&1; then
    pacman -Sy --noconfirm --needed curl jq openssl tar ca-certificates iproute2 python >/dev/null
    pacman -S --noconfirm --needed qrencode >/dev/null 2>&1 || true
  elif command -v zypper >/dev/null 2>&1; then
    zypper --non-interactive install curl jq openssl tar ca-certificates iproute2 python3 >/dev/null
    zypper --non-interactive install qrencode >/dev/null 2>&1 || true
  else
    log_error "未识别的包管理器（支持 apt/dnf/yum/apk/pacman/zypper），请手动安装 curl jq openssl tar python3"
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
      log_warn "检测到 ${proto^^} 端口 ${port} 已被占用，如果启动失败请更换端口（如 VLESS_PORT=8443 HY2_PORT=9443 SUB_PORT=2096）"
    fi
  fi
}

enable_bbr() {
  if ! sysctl net.ipv4.tcp_congestion_control 2>/dev/null | grep -q bbr; then
    log_info "开启 TCP BBR 拥塞控制..."
    mkdir -p /etc/sysctl.d
    cat > "$SYSCTL_FILE" <<EOF
# Added by vps-proxy
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF
    sysctl -p "$SYSCTL_FILE" >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1 || true
  fi
}

open_firewall_ports() {
  local vless_port="$1" hy2_port="$2" sub_port="${3:-}"
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
    log_info "配置 UFW 放行端口..."
    ufw allow "${vless_port}/tcp" >/dev/null 2>&1 || true
    ufw allow "${hy2_port}/udp" >/dev/null 2>&1 || true
    if [[ -n "$sub_port" && "$sub_port" != "0" ]]; then
      ufw allow "${sub_port}/tcp" >/dev/null 2>&1 || true
    fi
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    log_info "配置 firewalld 放行端口..."
    firewall-cmd --permanent --add-port="${vless_port}/tcp" >/dev/null 2>&1 || true
    firewall-cmd --permanent --add-port="${hy2_port}/udp" >/dev/null 2>&1 || true
    if [[ -n "$sub_port" && "$sub_port" != "0" ]]; then
      firewall-cmd --permanent --add-port="${sub_port}/tcp" >/dev/null 2>&1 || true
    fi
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

write_sub_server_script() {
  mkdir -p "$LIB_DIR"
  chmod 755 "$LIB_DIR"
  cat > "$SUB_SERVER_SCRIPT" <<'PYEOF'
#!/usr/bin/env python3
"""Lightweight multi-client adaptive subscription HTTP server for vps-proxy."""

import base64
import hmac
import http.server
import json
import os
import re
import signal
import socket
import socketserver
import sys
import threading
import urllib.parse

META_FILE = os.environ.get("VPS_PROXY_META_FILE", "/etc/sing-box/meta.env")
USERS_FILE = os.environ.get("VPS_PROXY_USERS_FILE", "/etc/sing-box/users.json")
EXPORT_DIR = os.environ.get("VPS_PROXY_EXPORT_DIR", "/etc/sing-box/exports")
ENV_SUB_PORT = os.environ.get("VPS_PROXY_SUB_PORT", "")
ENV_BIND_HOST = os.environ.get("VPS_PROXY_BIND_HOST", "")

USERNAME_RE = re.compile(r"^[a-zA-Z0-9._-]{1,32}$")
TOKEN_RE = re.compile(r"^[A-Za-z0-9_-]{16,128}$")


def read_meta():
    meta = {}
    try:
        with open(META_FILE, "r", encoding="utf-8") as fh:
            for raw in fh:
                line = raw.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                k, v = line.split("=", 1)
                k = k.strip()
                v = v.strip()
                if len(v) >= 2 and ((v[0] == "'" and v[-1] == "'") or (v[0] == '"' and v[-1] == '"')):
                    v = v[1:-1]
                meta[k] = v
    except OSError:
        pass
    return meta


def load_users():
    try:
        with open(USERS_FILE, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        if isinstance(data, list):
            return data
    except (OSError, ValueError):
        pass
    return []


def detect_target(query_params, user_agent):
    explicit = ""
    for key in ("target", "flag"):
        vals = query_params.get(key)
        if vals and vals[0].strip():
            explicit = vals[0].strip().lower()
            break

    if explicit:
        if explicit in ("clash", "mihomo", "stash", "yaml"):
            return "clash"
        if explicit in ("singbox", "sing-box", "sfi", "sfa", "sfm", "json"):
            return "singbox"
        if explicit in ("links", "plain", "uri", "txt"):
            return "links"
        if explicit in ("base64", "v2ray", "v2rayn", "shadowrocket", "sub", "raw"):
            return "base64"

    ua = (user_agent or "").lower()
    if any(k in ua for k in ("clash", "mihomo", "stash", "flclash", "nyanpasu")):
        return "clash"
    # Match Hiddify / Karing before sing-box because their UAs can include "sing-box"
    if any(k in ua for k in ("hiddify", "karing")):
        return "base64"
    if "sing-box" in ua or ua.startswith(("sfi/", "sfa/", "sfm/")):
        return "singbox"
    return "base64"


class SubHandler(http.server.BaseHTTPRequestHandler):
    server_version = ""
    sys_version = ""

    def version_string(self):
        return ""

    def send_header(self, keyword, value):
        if keyword.lower() == "server":
            return
        super().send_header(keyword, value)

    def log_message(self, fmt, *args):
        # Never log subscription paths or tokens
        return

    def setup(self):
        super().setup()
        self.request.settimeout(10)

    def _send_not_found(self):
        self.send_response(404)
        self.send_header("Content-Length", "0")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()

    def _handle(self, send_body):
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        if path.endswith("/") and len(path) > 1:
            path = path[:-1]

        if not path.startswith("/sub/"):
            self._send_not_found()
            return

        token = path[len("/sub/"):]
        if not TOKEN_RE.fullmatch(token):
            self._send_not_found()
            return

        users = load_users()
        matched_user = None
        for user in users:
            if not isinstance(user, dict):
                continue
            cand_tok = user.get("sub_token")
            cand_name = user.get("name")
            if not isinstance(cand_tok, str) or not isinstance(cand_name, str):
                continue
            if hmac.compare_digest(token, cand_tok):
                matched_user = cand_name

        if not matched_user or not USERNAME_RE.fullmatch(matched_user):
            self._send_not_found()
            return

        query_params = urllib.parse.parse_qs(parsed.query)
        target = detect_target(query_params, self.headers.get("User-Agent", ""))

        meta = read_meta()
        node_prefix = meta.get("NODE_PREFIX") or "MyVPS"
        title = f"{node_prefix}-{matched_user}"
        safe_base = re.sub(r"[^A-Za-z0-9._-]", "_", title).strip("_") or matched_user

        if target == "clash":
            file_path = os.path.join(EXPORT_DIR, f"{matched_user}-clash.yaml")
            content_type = "text/yaml; charset=utf-8"
            filename = f"{safe_base}.yaml"
        elif target == "singbox":
            file_path = os.path.join(EXPORT_DIR, f"{matched_user}-singbox.json")
            content_type = "application/json; charset=utf-8"
            filename = f"{safe_base}.json"
        elif target == "links":
            file_path = os.path.join(EXPORT_DIR, f"{matched_user}-links.raw")
            content_type = "text/plain; charset=utf-8"
            filename = f"{safe_base}-links.txt"
        else:
            file_path = os.path.join(EXPORT_DIR, f"{matched_user}-sub.txt")
            content_type = "text/plain; charset=utf-8"
            filename = f"{safe_base}.txt"

        try:
            with open(file_path, "rb") as fh:
                data = fh.read()
        except OSError:
            self._send_not_found()
            return

        title_b64 = base64.b64encode(title.encode("utf-8")).decode("ascii")

        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Profile-Title", f"base64:{title_b64}")
        self.send_header("Profile-Update-Interval", "24")
        self.send_header("Content-Disposition", f'attachment; filename="{filename}"')
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()

        if send_body:
            try:
                self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError, OSError):
                pass

    def do_GET(self):
        self._handle(send_body=True)

    def do_HEAD(self):
        self._handle(send_body=False)


class DualStackHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    address_family = socket.AF_INET6
    daemon_threads = True
    allow_reuse_address = True

    def server_bind(self):
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()


class IPv6HTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    address_family = socket.AF_INET6
    daemon_threads = True
    allow_reuse_address = True


class IPv4HTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    address_family = socket.AF_INET
    daemon_threads = True
    allow_reuse_address = True


def create_server(port, bind_host):
    if bind_host:
        if ":" in bind_host:
            return IPv6HTTPServer((bind_host, port), SubHandler)
        return IPv4HTTPServer((bind_host, port), SubHandler)

    try:
        return DualStackHTTPServer(("::", port), SubHandler)
    except OSError:
        return IPv4HTTPServer(("0.0.0.0", port), SubHandler)


def main():
    meta = read_meta()
    port_raw = ENV_SUB_PORT or meta.get("SUB_PORT", "2096")
    try:
        port = int(port_raw)
    except ValueError:
        port = 2096

    if port < 1 or port > 65535:
        print(f"Invalid SUB_PORT: {port_raw}", file=sys.stderr)
        sys.exit(1)

    server = create_server(port, ENV_BIND_HOST)

    def request_shutdown(_signum, _frame):
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, request_shutdown)
    signal.signal(signal.SIGINT, request_shutdown)

    try:
        server.serve_forever()
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
PYEOF
  chmod 755 "$SUB_SERVER_SCRIPT"
}

write_singbox_service() {
  local init_sys
  init_sys="$(detect_init_system)"
  if [[ "$init_sys" == "systemd" ]]; then
    cat > "$SINGBOX_SYSTEMD_FILE" <<EOF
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
  else
    cat > "$SINGBOX_OPENRC_FILE" <<EOF
#!/sbin/openrc-run

name="sing-box"
description="sing-box proxy service (managed by vps-proxy)"
command="${SINGBOX_BIN}"
command_args="run -c ${CONFIG_FILE}"
command_background="yes"
pidfile="/run/\${RC_SVCNAME}.pid"
output_log="/var/log/sing-box.log"
error_log="/var/log/sing-box.log"

depend() {
  need net
  after firewall
}
EOF
    chmod 755 "$SINGBOX_OPENRC_FILE"
    rc-update add sing-box default >/dev/null 2>&1 || true
  fi
}

write_sub_service() {
  local python_bin init_sys
  python_bin="$(command -v python3 || command -v python || true)"
  if [[ -z "$python_bin" ]]; then
    log_error "未找到 python3 可执行文件，无法启动订阅服务"
    exit 1
  fi
  init_sys="$(detect_init_system)"
  if [[ "$init_sys" == "systemd" ]]; then
    cat > "$SUB_SYSTEMD_FILE" <<EOF
[Unit]
Description=vps-proxy subscription server
After=network.target

[Service]
Type=simple
ExecStart=${python_bin} ${SUB_SERVER_SCRIPT}
Restart=on-failure
RestartSec=3s
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable vps-proxy-sub >/dev/null 2>&1
  else
    cat > "$SUB_OPENRC_FILE" <<EOF
#!/sbin/openrc-run

name="vps-proxy-sub"
description="vps-proxy subscription server"
command="${python_bin}"
command_args="${SUB_SERVER_SCRIPT}"
command_background="yes"
pidfile="/run/\${RC_SVCNAME}.pid"
output_log="/var/log/vps-proxy-sub.log"
error_log="/var/log/vps-proxy-sub.log"

depend() {
  need net
  after firewall
}
EOF
    chmod 755 "$SUB_OPENRC_FILE"
    rc-update add vps-proxy-sub default >/dev/null 2>&1 || true
  fi
}

service_is_active() {
  local svc="$1" init_sys
  init_sys="$(detect_init_system)"
  if [[ "$init_sys" == "systemd" ]]; then
    systemctl is-active --quiet "$svc"
  else
    rc-service "$svc" status >/dev/null 2>&1
  fi
}

service_logs() {
  local svc="$1" init_sys
  init_sys="$(detect_init_system)"
  if [[ "$init_sys" == "systemd" ]]; then
    journalctl -u "$svc" -n 20 --no-pager || true
  else
    [[ -f "/var/log/${svc}.log" ]] && tail -n 20 "/var/log/${svc}.log" || true
  fi
}

service_restart() {
  local svc="$1" init_sys
  init_sys="$(detect_init_system)"
  if [[ "$init_sys" == "systemd" ]]; then
    systemctl restart "$svc"
  else
    rc-service "$svc" restart >/dev/null 2>&1 || rc-service "$svc" start
  fi
  sleep 1
  if ! service_is_active "$svc"; then
    log_error "${svc} 启动失败！最近日志如下："
    service_logs "$svc"
    exit 1
  fi
}

service_stop() {
  local svc="$1" init_sys
  init_sys="$(detect_init_system)"
  if [[ "$init_sys" == "systemd" ]]; then
    systemctl stop "$svc" >/dev/null 2>&1 || true
  else
    rc-service "$svc" stop >/dev/null 2>&1 || true
  fi
}

service_status() {
  local svc="$1" init_sys
  init_sys="$(detect_init_system)"
  if [[ "$init_sys" == "systemd" ]]; then
    systemctl status "$svc" --no-pager -l | head -n 15 || true
  else
    rc-service "$svc" status || true
  fi
}

service_remove() {
  local svc="$1"
  if command -v systemctl >/dev/null 2>&1; then
    systemctl stop "$svc" >/dev/null 2>&1 || true
    systemctl disable "$svc" >/dev/null 2>&1 || true
  fi
  if command -v rc-service >/dev/null 2>&1; then
    rc-service "$svc" stop >/dev/null 2>&1 || true
  fi
  if command -v rc-update >/dev/null 2>&1; then
    rc-update del "$svc" default >/dev/null 2>&1 || true
  fi
  rm -f "/etc/systemd/system/${svc}.service" "/etc/init.d/${svc}" "/var/log/${svc}.log"
  if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}

load_meta() {
  if [[ ! -f "$META_FILE" || ! -f "$USERS_FILE" ]]; then
    log_error "尚未初始化配置，请先执行安装：vps-proxy install"
    exit 1
  fi
  # shellcheck source=/dev/null
  source "$META_FILE"
  SUB_PORT="${SUB_PORT:-2096}"
  ENABLE_SUB="${ENABLE_SUB:-1}"
  if [[ "$SUB_PORT" == "0" ]]; then
    ENABLE_SUB="0"
  fi
}

save_meta_var() {
  local key="$1" val="$2" tmp_file
  tmp_file="$(mktemp)"
  if grep -q "^${key}=" "$META_FILE"; then
    awk -v k="$key" -v v="$val" '
      BEGIN { FS="="; OFS="=" }
      $1 == k { print k, "\x27" v "\x27"; next }
      { print }
    ' "$META_FILE" > "$tmp_file"
  else
    cat "$META_FILE" > "$tmp_file"
    printf "%s='%s'\n" "$key" "$val" >> "$tmp_file"
  fi
  mv "$tmp_file" "$META_FILE"
  chmod 600 "$META_FILE"
}

generate_sub_token() {
  openssl rand -hex 16
}

ensure_user_tokens() {
  if jq -e 'all(.[]; (.sub_token // "") != "")' "$USERS_FILE" >/dev/null 2>&1; then
    return 0
  fi

  local tmp_file next_tmp count i cur_tok new_tok
  tmp_file="$(mktemp)"
  cp "$USERS_FILE" "$tmp_file"
  count="$(jq 'length' "$tmp_file")"
  for (( i=0; i<count; i++ )); do
    cur_tok="$(jq -r ".[$i].sub_token // empty" "$tmp_file")"
    if [[ -z "$cur_tok" ]]; then
      new_tok="$(generate_sub_token)"
      next_tmp="$(mktemp)"
      jq --argjson idx "$i" --arg tok "$new_tok" '.[$idx].sub_token = $tok' "$tmp_file" > "$next_tmp"
      mv "$next_tmp" "$tmp_file"
    fi
  done
  mv "$tmp_file" "$USERS_FILE"
  chmod 600 "$USERS_FILE"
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

format_link_host() {
  local ip="$1"
  if [[ "$ip" == *:* ]]; then
    echo "[${ip}]"
  else
    echo "$ip"
  fi
}

url_encode() {
  jq -rn --arg s "$1" '$s | @uri'
}

print_qr() {
  local text="$1"
  if command -v qrencode >/dev/null 2>&1; then
    qrencode -t ANSIUTF8 "$text"
  else
    log_warn "未安装 qrencode，跳过二维码显示，请直接复制上方链接"
  fi
}

export_user_files() {
  local name="$1"
  load_meta
  ensure_user_tokens

  local user_json uuid hy2_password sub_token link_host vless_name hy2_name vless_frag hy2_frag vless_link hy2_link sub_b64 sub_url
  user_json="$(jq -e --arg n "$name" '.[] | select(.name == $n)' "$USERS_FILE" 2>/dev/null || true)"
  if [[ -z "$user_json" ]]; then
    log_error "未找到用户：${name}"
    exit 1
  fi

  uuid="$(echo "$user_json" | jq -r '.uuid')"
  hy2_password="$(echo "$user_json" | jq -r '.hy2_password')"
  sub_token="$(echo "$user_json" | jq -r '.sub_token')"
  link_host="$(format_link_host "$SERVER_IP")"

  vless_name="${NODE_PREFIX}-${name}-VLESS"
  hy2_name="${NODE_PREFIX}-${name}-HY2"
  vless_frag="$(url_encode "$vless_name")"
  hy2_frag="$(url_encode "$hy2_name")"

  vless_link="vless://${uuid}@${link_host}:${VLESS_PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${SNI}&fp=chrome&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&type=tcp#${vless_frag}"
  hy2_link="hysteria2://${hy2_password}@${link_host}:${HY2_PORT}/?sni=${HY2_SNI}&insecure=1&alpn=h3#${hy2_frag}"
  sub_b64="$(printf '%s\n%s\n' "$vless_link" "$hy2_link" | base64 | tr -d '\r\n')"
  sub_url="http://${link_host}:${SUB_PORT}/sub/${sub_token}"

  mkdir -p "$EXPORT_DIR"
  chmod 700 "$EXPORT_DIR"

  # 1. Pure Base64 subscription & raw URI list
  printf '%s\n' "$sub_b64" > "${EXPORT_DIR}/${name}-sub.txt"
  chmod 600 "${EXPORT_DIR}/${name}-sub.txt"

  printf '%s\n%s\n' "$vless_link" "$hy2_link" > "${EXPORT_DIR}/${name}-links.raw"
  chmod 600 "${EXPORT_DIR}/${name}-links.raw"

  # 2. Human-readable links & subscription summary
  {
    echo "==================== 用户: ${name} ===================="
    if [[ "$ENABLE_SUB" == "1" ]]; then
      echo "[0] 多客户端自适应订阅链接（所有平台通用，推荐直接导入）"
      echo "${sub_url}"
      echo "    手动指定格式（可选）:"
      echo "      • Clash / Mihomo: ${sub_url}?target=clash"
      echo "      • sing-box JSON:  ${sub_url}?target=singbox"
      echo "      • Base64 通用:    ${sub_url}?target=base64"
      echo "      • 原始节点链接:   ${sub_url}?target=links"
      echo ""
    fi
    echo "[1] VLESS-Reality（TCP 稳，适合全场景）"
    echo "${vless_link}"
    echo ""
    echo "[2] Hysteria2（UDP 抗丢包，晚高峰/弱网更快）"
    echo "${hy2_link}"
    echo ""
    echo "[3] 合并 Base64（部分客户端可一次性导入双节点）"
    echo "${sub_b64}"
    echo "======================================================="
  } > "${EXPORT_DIR}/${name}-links.txt"
  chmod 600 "${EXPORT_DIR}/${name}-links.txt"

  # 3. Full Clash Verge / Mihomo YAML profile (quoted scalars prevent numeric coercion)
  cat > "${EXPORT_DIR}/${name}-clash.yaml" <<EOF
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: true

dns:
  enable: true
  enhanced-mode: fake-ip
  default-nameserver:
    - 223.5.5.5
    - 119.29.29.29
  fake-ip-filter:
    - "*.lan"
    - "*.local"
    - "localhost.ptlogin2.qq.com"
  nameserver:
    - 223.5.5.5
    - 119.29.29.29
  fallback:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query

proxies:
  - name: "${vless_name}"
    type: vless
    server: "${SERVER_IP}"
    port: ${VLESS_PORT}
    uuid: "${uuid}"
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: "${SNI}"
    client-fingerprint: chrome
    reality-opts:
      public-key: "${PUBLIC_KEY}"
      short-id: "${SHORT_ID}"

  - name: "${hy2_name}"
    type: hysteria2
    server: "${SERVER_IP}"
    port: ${HY2_PORT}
    password: "${hy2_password}"
    sni: "${HY2_SNI}"
    skip-cert-verify: true
    alpn:
      - h3

proxy-groups:
  - name: 节点选择
    type: select
    proxies:
      - 自动测速
      - "${vless_name}"
      - "${hy2_name}"
      - DIRECT
  - name: 自动测速
    type: url-test
    proxies:
      - "${vless_name}"
      - "${hy2_name}"
    url: https://www.gstatic.com/generate_204
    interval: 300
    tolerance: 50

rules:
  - GEOIP,PRIVATE,DIRECT,no-resolve
  - GEOIP,CN,DIRECT
  - MATCH,节点选择
EOF
  chmod 600 "${EXPORT_DIR}/${name}-clash.yaml"

  # 4. sing-box client JSON (SFI / SFA / SFM / desktop sing-box, v1.12+)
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
      log: { level: "warn", timestamp: true },
      dns: {
        servers: [
          {
            type: "https",
            tag: "dns-remote",
            server: "1.1.1.1",
            detour: "proxy"
          },
          {
            type: "udp",
            tag: "dns-direct",
            server: "223.5.5.5"
          }
        ],
        rules: [
          {
            rule_set: "geosite-cn",
            server: "dns-direct"
          }
        ],
        final: "dns-remote",
        strategy: "prefer_ipv4"
      },
      inbounds: [
        {
          type: "tun",
          tag: "tun-in",
          address: ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
          auto_route: true,
          strict_route: true,
          stack: "mixed"
        },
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
        auto_detect_interface: true,
        default_domain_resolver: "dns-direct",
        rule_set: [
          {
            type: "remote",
            tag: "geosite-cn",
            format: "binary",
            url: "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs",
            download_detour: "proxy"
          },
          {
            type: "remote",
            tag: "geoip-cn",
            format: "binary",
            url: "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs",
            download_detour: "proxy"
          }
        ],
        rules: [
          { action: "sniff" },
          { protocol: "dns", action: "hijack-dns" },
          { ip_is_private: true, outbound: "direct" },
          { rule_set: ["geosite-cn", "geoip-cn"], outbound: "direct" }
        ],
        final: "proxy"
      },
      experimental: {
        cache_file: {
          enabled: true
        }
      }
    }' > "${EXPORT_DIR}/${name}-singbox.json"
  chmod 600 "${EXPORT_DIR}/${name}-singbox.json"
}

export_all_users() {
  load_meta
  ensure_user_tokens
  local u
  while IFS= read -r u; do
    [[ -n "$u" ]] && export_user_files "$u"
  done < <(jq -r '.[].name' "$USERS_FILE")
}

print_user_info() {
  local name="$1"
  export_user_files "$name"

  local vless_link hy2_link sub_token link_host sub_url
  vless_link="$(sed -n '1p' "${EXPORT_DIR}/${name}-links.raw")"
  hy2_link="$(sed -n '2p' "${EXPORT_DIR}/${name}-links.raw")"
  sub_token="$(jq -r --arg n "$name" '.[] | select(.name == $n) | .sub_token' "$USERS_FILE")"
  link_host="$(format_link_host "$SERVER_IP")"
  sub_url="http://${link_host}:${SUB_PORT}/sub/${sub_token}"

  echo ""
  if [[ "$ENABLE_SUB" == "1" ]]; then
    echo -e "${GREEN}【多客户端自适应订阅链接（所有平台推荐直接导入这一个 URL）】${NC}"
    echo -e "  ${CYAN}${sub_url}${NC}"
    echo ""
    echo "  • 支持自动识别：iOS (Shadowrocket / Stash / SFI / V2Box / Karing)"
    echo "                  Android (v2rayNG / Clash Meta / FlClash / SFA / Hiddify)"
    echo "                  Windows / macOS / Linux (Clash Verge / Mihomo / v2rayN / Hiddify / sing-box)"
    echo "  • 手动指定格式：?target=clash | ?target=singbox | ?target=base64 | ?target=links"
    echo ""
    echo -e "${GREEN}【扫码导入订阅链接】${NC}"
    print_qr "$sub_url"
    echo ""
  fi

  cat "${EXPORT_DIR}/${name}-links.txt"
  echo ""
  echo -e "${GREEN}【备用扫码 - VLESS-Reality 单节点】${NC}"
  print_qr "$vless_link"
  echo ""
  echo -e "${GREEN}【备用扫码 - Hysteria2 单节点】${NC}"
  print_qr "$hy2_link"
  echo ""
  echo -e "${CYAN}已生成的客户端配置文件：${NC}"
  echo "  • 链接汇总:       ${EXPORT_DIR}/${name}-links.txt"
  echo "  • Base64 订阅:    ${EXPORT_DIR}/${name}-sub.txt"
  echo "  • Clash Verge:    ${EXPORT_DIR}/${name}-clash.yaml"
  echo "  • sing-box JSON:  ${EXPORT_DIR}/${name}-singbox.json"
  echo ""
  echo -e "${YELLOW}提示：${NC}如果使用云厂商 VPS（AWS / GCP / Oracle / 阿里云等），请在云控制台安全组放行："
  echo "  • TCP ${VLESS_PORT} (VLESS-Reality)"
  echo "  • UDP ${HY2_PORT} (Hysteria2)"
  if [[ "$ENABLE_SUB" == "1" ]]; then
    echo "  • TCP ${SUB_PORT} (多客户端订阅端口；导入完成后也可运行 vps-proxy sub off 关闭)"
  fi
  echo ""
  echo "常用管理命令：vps-proxy show | add <名> | del <名> | reset-sub [名] | sub on/off | list | status | update | uninstall"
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

  detect_init_system >/dev/null
  validate_port "$DEFAULT_VLESS_PORT"
  validate_port "$DEFAULT_HY2_PORT"
  validate_username "$DEFAULT_USER"

  if [[ "$DEFAULT_ENABLE_SUB" == "1" ]]; then
    validate_port "$DEFAULT_SUB_PORT"
    if [[ "$DEFAULT_SUB_PORT" == "$DEFAULT_VLESS_PORT" ]]; then
      log_error "SUB_PORT (${DEFAULT_SUB_PORT}) 不能与 VLESS_PORT (${DEFAULT_VLESS_PORT}) 相同"
      exit 1
    fi
  fi

  install_dependencies
  install_singbox
  install_cli_shortcut

  mkdir -p "$INSTALL_DIR" "$EXPORT_DIR"
  chmod 700 "$INSTALL_DIR" "$EXPORT_DIR"

  check_port_available tcp "$DEFAULT_VLESS_PORT"
  check_port_available udp "$DEFAULT_HY2_PORT"
  if [[ "$DEFAULT_ENABLE_SUB" == "1" ]]; then
    check_port_available tcp "$DEFAULT_SUB_PORT"
  fi

  log_info "生成 Reality 密钥对与 Hysteria2 自签证书..."
  local keypair private_key public_key short_id server_ip uuid hy2_password sub_token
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
SUB_PORT='${DEFAULT_SUB_PORT}'
ENABLE_SUB='${DEFAULT_ENABLE_SUB}'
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
  sub_token="$(generate_sub_token)"

  jq -n \
    --arg name "$DEFAULT_USER" \
    --arg uuid "$uuid" \
    --arg hy2_password "$hy2_password" \
    --arg sub_token "$sub_token" \
    '[{name: $name, uuid: $uuid, hy2_password: $hy2_password, sub_token: $sub_token}]' > "$USERS_FILE"
  chmod 600 "$USERS_FILE"

  render_server_config
  enable_bbr

  if [[ "$DEFAULT_ENABLE_SUB" == "1" ]]; then
    open_firewall_ports "$DEFAULT_VLESS_PORT" "$DEFAULT_HY2_PORT" "$DEFAULT_SUB_PORT"
  else
    open_firewall_ports "$DEFAULT_VLESS_PORT" "$DEFAULT_HY2_PORT"
  fi

  write_singbox_service
  service_restart sing-box

  if [[ "$DEFAULT_ENABLE_SUB" == "1" ]]; then
    write_sub_server_script
    export_all_users
    write_sub_service
    service_restart vps-proxy-sub
  fi

  log_ok "部署完成！已安装快捷管理命令：vps-proxy"
  print_user_info "$DEFAULT_USER"
}

cmd_add() {
  require_root "$@"
  load_meta
  ensure_user_tokens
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

  local uuid hy2_password sub_token tmp_file
  uuid="$("$SINGBOX_BIN" generate uuid)"
  hy2_password="$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 24)"
  sub_token="$(generate_sub_token)"

  tmp_file="$(mktemp)"
  jq --arg name "$name" --arg uuid "$uuid" --arg pw "$hy2_password" --arg tok "$sub_token" \
    '. + [{name: $name, uuid: $uuid, hy2_password: $pw, sub_token: $tok}]' "$USERS_FILE" > "$tmp_file"
  mv "$tmp_file" "$USERS_FILE"
  chmod 600 "$USERS_FILE"

  render_server_config
  service_restart sing-box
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

  rm -f \
    "${EXPORT_DIR}/${name}-sub.txt" \
    "${EXPORT_DIR}/${name}-links.raw" \
    "${EXPORT_DIR}/${name}-links.txt" \
    "${EXPORT_DIR}/${name}-clash.yaml" \
    "${EXPORT_DIR}/${name}-singbox.json"

  render_server_config
  service_restart sing-box
  log_ok "已删除用户 '${name}' 并立即生效"
}

cmd_reset_sub() {
  require_root "$@"
  load_meta
  ensure_user_tokens
  local name="${1:-}"
  if [[ -z "$name" ]]; then
    name="$(jq -r '.[0].name // empty' "$USERS_FILE")"
  fi
  if [[ -z "$name" ]]; then
    log_error "当前没有任何用户"
    exit 1
  fi
  validate_username "$name"

  if ! jq -e --arg n "$name" '.[] | select(.name == $n)' "$USERS_FILE" >/dev/null 2>&1; then
    log_error "用户 '${name}' 不存在"
    exit 1
  fi

  local new_tok tmp_file
  new_tok="$(generate_sub_token)"
  tmp_file="$(mktemp)"
  jq --arg n "$name" --arg tok "$new_tok" \
    'map(if .name == $n then .sub_token = $tok else . end)' "$USERS_FILE" > "$tmp_file"
  mv "$tmp_file" "$USERS_FILE"
  chmod 600 "$USERS_FILE"

  log_ok "已为用户 '${name}' 重置订阅链接，旧链接已立即失效"
  print_user_info "$name"
}

cmd_sub() {
  require_root "$@"
  load_meta
  local action="${1:-status}"
  case "$action" in
    on)
      if [[ "$SUB_PORT" == "0" || -z "$SUB_PORT" ]]; then
        SUB_PORT="2096"
      fi
      validate_port "$SUB_PORT"
      if [[ "$SUB_PORT" == "$VLESS_PORT" ]]; then
        log_error "SUB_PORT (${SUB_PORT}) 不能与 VLESS_PORT (${VLESS_PORT}) 相同"
        exit 1
      fi
      save_meta_var "SUB_PORT" "$SUB_PORT"
      save_meta_var "ENABLE_SUB" "1"
      write_sub_server_script
      export_all_users
      open_firewall_ports "$VLESS_PORT" "$HY2_PORT" "$SUB_PORT"
      write_sub_service
      service_restart vps-proxy-sub
      log_ok "已开启多客户端订阅服务（TCP ${SUB_PORT}）"
      ;;
    off)
      save_meta_var "ENABLE_SUB" "0"
      service_remove vps-proxy-sub
      log_ok "已关闭并移除订阅 HTTP 服务（不影响已有节点连接）"
      ;;
    status)
      if [[ "$ENABLE_SUB" == "1" ]]; then
        echo "订阅服务：已开启 (TCP ${SUB_PORT})"
        service_status vps-proxy-sub
      else
        echo "订阅服务：已关闭"
      fi
      ;;
    *)
      log_error "未知参数：$action（用法：vps-proxy sub <on|off|status>）"
      exit 1
      ;;
  esac
}

cmd_list() {
  require_root "$@"
  load_meta
  ensure_user_tokens
  local link_host
  link_host="$(format_link_host "$SERVER_IP")"
  echo "当前用户列表："
  if [[ "$ENABLE_SUB" == "1" ]]; then
    jq -r --arg host "$link_host" --arg port "$SUB_PORT" \
      '.[] | "  - \(.name)\n    UUID: \(.uuid)\n    订阅: http://\($host):\($port)/sub/\(.sub_token)"' \
      "$USERS_FILE"
  else
    jq -r '.[] | "  - \(.name) (UUID: \(.uuid))"' "$USERS_FILE"
  fi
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
  echo "系统环境："
  echo "  • 操作系统:       $(detect_os_name)"
  echo "  • 初始化系统:     $(detect_init_system)"
  echo ""
  echo "代理服务状态 (sing-box)："
  service_status sing-box
  echo ""
  if [[ "$ENABLE_SUB" == "1" ]]; then
    echo "订阅服务状态 (vps-proxy-sub)："
    service_status vps-proxy-sub
    echo ""
  else
    echo "订阅服务状态：已关闭"
    echo ""
  fi
  echo "监听信息："
  echo "  • 服务器 IP:      ${SERVER_IP}"
  echo "  • VLESS-Reality:  TCP ${VLESS_PORT} (SNI: ${SNI})"
  echo "  • Hysteria2:      UDP ${HY2_PORT} (SNI: ${HY2_SNI})"
  if [[ "$ENABLE_SUB" == "1" ]]; then
    echo "  • 自适应订阅:     TCP ${SUB_PORT}"
  fi
  echo "  • sing-box 版本:  $("$SINGBOX_BIN" version | head -n 1)"
}

cmd_update() {
  require_root "$@"
  install_singbox
  if [[ -f "$META_FILE" && -f "$USERS_FILE" ]]; then
    load_meta
    if [[ "$ENABLE_SUB" == "1" ]]; then
      write_sub_server_script
    fi
    export_all_users
    if [[ -f "$CONFIG_FILE" ]]; then
      service_restart sing-box
    fi
    if [[ "$ENABLE_SUB" == "1" ]]; then
      write_sub_service
      service_restart vps-proxy-sub
    fi
  fi
  log_ok "sing-box 与订阅服务已更新并重启完成"
}

cmd_uninstall() {
  require_root "$@"
  log_warn "正在卸载 vps-proxy、订阅服务及 sing-box..."
  service_remove sing-box
  service_remove vps-proxy-sub
  rm -f "$SINGBOX_BIN" "$CLI_BIN" "$SYSCTL_FILE"
  rm -rf "$INSTALL_DIR" "$LIB_DIR"
  log_ok "卸载完成"
}

print_usage() {
  cat <<EOF
vps-proxy — 一键部署与管理 VLESS-Reality + Hysteria2 双协议代理（支持多系统与多客户端订阅）

用法:
  vps-proxy install [--force]   安装并初始化双协议节点及订阅服务（默认命令）
  vps-proxy show [用户名]       查看自适应订阅链接、二维码及导出文件路径
  vps-proxy add <用户名>        新增独立用户（独立 UUID / HY2 密码 / 订阅链接）
  vps-proxy del <用户名>        删除指定用户并立即生效
  vps-proxy reset-sub [用户名]  重置指定用户的订阅 Token（旧订阅链接立即失效）
  vps-proxy sub <on|off|status> 开启、关闭或查看 HTTP 订阅服务状态
  vps-proxy list                列出所有用户及订阅链接
  vps-proxy status              查看系统环境、服务状态与端口信息
  vps-proxy update              更新 sing-box 核心并刷新导出配置
  vps-proxy uninstall           彻底卸载并清理所有文件

自定义环境变量（安装时可选）:
  VLESS_PORT=443 HY2_PORT=8443 SUB_PORT=2096 ENABLE_SUB=1 SNI=www.microsoft.com NODE_PREFIX=MyVPS
EOF
}

main() {
  local cmd="${1:-install}"
  shift || true
  case "$cmd" in
    install)    cmd_install "$@" ;;
    add)        cmd_add "$@" ;;
    del|rm)     cmd_del "$@" ;;
    reset-sub)  cmd_reset_sub "$@" ;;
    sub)        cmd_sub "$@" ;;
    list|ls)    cmd_list "$@" ;;
    show)       cmd_show "$@" ;;
    status)     cmd_status "$@" ;;
    update)     cmd_update "$@" ;;
    uninstall)  cmd_uninstall "$@" ;;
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
