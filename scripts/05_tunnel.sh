#!/usr/bin/env bash
# 05_tunnel.sh —— 内网穿透编排
#
# 四种模式，按你手上条件选一条:
#   1) frp        有公网 VPS，要稳定长连
#   2) chisel     只有 443 能出网，单文件，流量像 HTTPS
#   3) tailscale  零配置打洞，自动中继兜底
#   4) cloudflared 要绑域名，纯 Web 服务
#
# 用法:
#   bash 05_tunnel.sh frp-server        # VPS 上跑
#   bash 05_tunnel.sh frp-client        # 校园内跑
#   bash 05_tunnel.sh chisel-server     # VPS 上跑
#   bash 05_tunnel.sh chisel-client     # 校园内跑
#   bash 05_tunnel.sh tailscale
#   bash 05_tunnel.sh cloudflared
set -u

# ===== 改这里 =====
VPS=${VPS:-vps.example.com}
TOKEN=${TOKEN:-换成随机长串}
REMOTE_PORT=${REMOTE_PORT:-2222}
LOCAL_PORT=${LOCAL_PORT:-22}
# =================

have() { command -v "$1" >/dev/null 2>&1; }

frp_server() {
  have frps || { echo "先装 frp: 下载 frp_*_linux_amd64.tar.gz 解出 frps"; return 1; }
  cat > /tmp/frps.toml <<EOF
bindPort = 7000
auth.method = "token"
auth.token = "$TOKEN"
EOF
  echo "启动: frps -c /tmp/frps.toml"
  frps -c /tmp/frps.toml
}

frp_client() {
  have frpc || { echo "先装 frp 并解出 frpc"; return 1; }
  cat > /tmp/frpc.toml <<EOF
serverAddr = "$VPS"
serverPort = 7000
auth.method = "token"
auth.token = "$TOKEN"

[[proxies]]
name = "ssh"
type = "tcp"
localIP = "127.0.0.1"
localPort = $LOCAL_PORT
remotePort = $REMOTE_PORT
EOF
  echo "启动: frpc -c /tmp/frpc.toml"
  echo "连通后: ssh -p $REMOTE_PORT 用户@$VPS"
  frpc -c /tmp/frpc.toml
}

chisel_server() {
  have chisel || { echo "先装 chisel: curl -L https://github.com/jpillora/chisel/releases/latest 取 linux_amd64 版"; return 1; }
  mkdir -p /tmp/chisel-tls
  if [ ! -f /tmp/chisel-tls/cert.pem ]; then
    openssl req -x509 -newkey rsa:2048 -nodes \
      -keyout /tmp/chisel-tls/key.pem -out /tmp/chisel-tls/cert.pem \
      -days 3650 -subj "/CN=$VPS" 2>/dev/null
  fi
  chisel server -p 443 --reverse \
    --tls-cert /tmp/chisel-tls/cert.pem --tls-key /tmp/chisel-tls/key.pem
}

chisel_client() {
  have chisel || { echo "先装 chisel"; return 1; }
  echo "本地 socks5 将监听 127.0.0.1:1080"
  chisel client "https://$VPS:443" R:socks
}

tailscale_mode() {
  have tailscale || { echo "安装: curl -fsSL https://tailscale.com/install.sh | sh"; return 1; }
  sudo tailscale up --accept-routes --accept-dns=false
  tailscale status
}

cf_mode() {
  have cloudflared || { echo "安装: 下载 cloudflared-linux-amd64 放到 /usr/local/bin"; return 1; }
  echo "先 cloudflared tunnel login 完成授权"
  cloudflared tunnel create campus 2>/dev/null
  cloudflared tunnel run --url "http://localhost:${LOCAL_PORT}88" campus
}

case "${1:-}" in
  frp-server) frp_server ;;
  frp-client) frp_client ;;
  chisel-server) chisel_server ;;
  chisel-client) chisel_client ;;
  tailscale) tailscale_mode ;;
  cloudflared) cf_mode ;;
  *) sed -n '2,15p' "$0"; exit 1 ;;
esac
