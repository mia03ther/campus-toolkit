#!/usr/bin/env bash
# 04_share_nat.sh —— 把已认证的机器做成网关，共享给同学
#
# 架构:  同学设备 --(WiFi/网线)--> 你的机器(已认证) --NAT--> 校园网
#
# 用法:
#   sudo bash 04_share_nat.sh up      # 启用共享
#   sudo bash 04_share_nat.sh down    # 撤销
#   sudo bash 04_share_nat.sh status  # 查看
#
# 变量: WAN 自动探测默认路由网卡；也可手动指定
#   WAN=wlan0 LAN=wlan1 sudo bash 04_share_nat.sh up
set -u

_auto_wan() {
  ip -4 route show default 2>/dev/null | awk '/default via/ {for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}'
}
WAN=${WAN:-$(_auto_wan)}
WAN=${WAN:-eth0}
LAN=${LAN:-wlan1}
SSID=${SSID:-FreeCampus}
PSK=${PSK:-12345678}
LAN_IP=${LAN_IP:-192.168.50.1}
LAN_CIDR=${LAN_CIDR:-192.168.50.0/24}

need_root() { [ "$(id -u)" -eq 0 ] || { echo "需要 root: sudo bash $0 $*"; exit 1; }; }

check_deps() {
  local missing=()
  for c in ip iptables sysctl; do
    command -v "$c" >/dev/null 2>&1 || missing+=("$c")
  done
  if [ ${#missing[@]} -gt 0 ]; then
    echo "[!] 缺命令: ${missing[*]}"
    echo "    安装: sudo apt install -y iptables iproute2 procps"
    echo "    注: 容器/WSL2 NAT 模式下缺 iptables 属正常，共享请改用 Windows ICS"
    return 1
  fi
  return 0
}

up() {
  need_root
  check_deps || exit 1
  echo "[1] 开启 IPv4 转发"
  sysctl -w net.ipv4.ip_forward=1
  echo 'net.ipv4.ip_forward=1' > /etc/sysctl.d/99-share.conf

  echo "[2] 配下行网卡地址"
  ip addr flush dev "$LAN" 2>/dev/null
  ip addr add "$LAN_IP/24" dev "$LAN"
  ip link set "$LAN" up

  echo "[3] NAT 规则"
  iptables -t nat -C POSTROUTING -o "$WAN" -j MASQUERADE 2>/dev/null || \
    iptables -t nat -A POSTROUTING -o "$WAN" -j MASQUERADE
  iptables -C FORWARD -i "$LAN" -o "$WAN" -j ACCEPT 2>/dev/null || \
    iptables -A FORWARD -i "$LAN" -o "$WAN" -j ACCEPT
  iptables -C FORWARD -i "$WAN" -o "$LAN" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || \
    iptables -A FORWARD -i "$WAN" -o "$LAN" -m state --state RELATED,ESTABLISHED -j ACCEPT

  echo "[4] TTL 归一化 —— 让外部看起来只有一台设备"
  iptables -t mangle -C POSTROUTING -o "$WAN" -j TTL --ttl-set 64 2>/dev/null || \
    iptables -t mangle -A POSTROUTING -o "$WAN" -j TTL --ttl-set 64

  echo "[5] dnsmasq 下发 DHCP"
  if command -v dnsmasq >/dev/null 2>&1; then
    cat > /etc/dnsmasq.d/share.conf <<EOF
interface=$LAN
dhcp-range=192.168.50.50,192.168.50.200,12h
dhcp-option=3,$LAN_IP
dhcp-option=6,$LAN_IP
server=223.5.5.5
server=119.29.29.29
EOF
    systemctl restart dnsmasq 2>/dev/null || dnsmasq -C /etc/dnsmasq.d/share.conf
    echo "  dnsmasq 已起"
  else
    echo "  未装 dnsmasq: apt install -y dnsmasq"
  fi

  echo "[6] hostapd 开热点（有第二张无线网卡时）"
  if command -v hostapd >/dev/null 2>&1 && [ -d "/sys/class/net/$LAN/wireless" ]; then
    cat > /tmp/hostapd-share.conf <<EOF
interface=$LAN
driver=nl80211
ssid=$SSID
hw_mode=g
channel=6
wpa=2
wpa_passphrase=$PSK
wpa_key_mgmt=WPA-PSK
wpa_pairwise=CCMP
EOF
    pkill hostapd 2>/dev/null
    hostapd -B /tmp/hostapd-share.conf
    echo "  SSID=$SSID  密码=$PSK"
  else
    echo "  热点跳过：缺 hostapd 或 $LAN 不是无线网卡"
    echo "  替代: 用手机热点当中转，同学连热点，你把默认路由指过来"
  fi

  echo
  echo "完成。同学设备 DHCP 拿到 192.168.50.x，网关 $LAN_IP"
}

down() {
  need_root
  echo "[1] 清 iptables"
  iptables -t nat -D POSTROUTING -o "$WAN" -j MASQUERADE 2>/dev/null
  iptables -D FORWARD -i "$LAN" -o "$WAN" -j ACCEPT 2>/dev/null
  iptables -D FORWARD -i "$WAN" -o "$LAN" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null
  iptables -t mangle -D POSTROUTING -o "$WAN" -j TTL --ttl-set 64 2>/dev/null
  echo "[2] 停 hostapd / dnsmasq"
  pkill hostapd 2>/dev/null
  rm -f /etc/dnsmasq.d/share.conf
  systemctl restart dnsmasq 2>/dev/null
  echo "已撤销"
}

status() {
  echo "--- 环境检查 ---"
  check_deps && echo "  依赖齐全"
  echo "--- 转发开关 ---"
  sysctl net.ipv4.ip_forward 2>/dev/null || echo "  读取失败"
  if command -v iptables >/dev/null 2>&1; then
    echo "--- NAT 规则 ---"
    iptables -t nat -S POSTROUTING 2>/dev/null | grep -i masquerade || echo "  无"
    echo "--- FORWARD ---"
    iptables -S FORWARD 2>/dev/null | head -10
    echo "--- TTL mangle ---"
    iptables -t mangle -S POSTROUTING 2>/dev/null | grep -i ttl || echo "  无"
  else
    echo "--- 规则 ---"
    echo "  跳过：无 iptables"
  fi
  echo "--- 网卡 (WAN=$WAN LAN=$LAN) ---"
  ip -br a show "$WAN" 2>/dev/null || echo "  $WAN 不存在"
  ip -br a show "$LAN" 2>/dev/null || echo "  $LAN 不存在"
  echo "--- 客户机 ---"
  if command -v arp >/dev/null 2>&1; then
    arp -an 2>/dev/null | grep -F "${LAN_IP%.*}" | head -20
  else
    ip neigh 2>/dev/null | grep -F "${LAN_IP%.*}" | head -20
  fi
}

case "${1:-}" in
  up) up ;;
  down) down ;;
  status) status ;;
  *) echo "用法: sudo bash $0 {up|down|status}"; exit 1 ;;
esac
