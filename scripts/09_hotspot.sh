#!/usr/bin/env bash
# 09_hotspot.sh —— 检查「已认证机器做网关」的共享状态
#
# 原理: 你的机器已通过 Portal 认证(10.x.x.x)。同学连你的热点，
#       流量经你做 NAT 从你的 IP 出去。校园网只看到一台已认证设备，
#       同学那边完全不用认证。
#
# 用法: bash 09_hotspot.sh
#       bash 09_hotspot.sh --watch    # 持续监控连接数

set -u
hr() { printf '%.0s─' $(seq 1 60); echo; }
sec() { echo; hr; echo " $*"; hr; }

sec "1. 本机认证状态"
CODE=$(curl -s -o /dev/null -m 8 -w '%{http_code}' \
  http://connectivitycheck.gstatic.com/generate_204 2>/dev/null)
echo "  探针返回: ${CODE:-000}"
if [ "$CODE" = "204" ] || [ "$CODE" = "200" ]; then
  echo "  → 已认证。这台机器可以作为网关。"
else
  echo "  → 未认证。先完成认证，再做共享。"
fi

sec "2. 所有网卡（找热点网卡）"
ip -br -4 a 2>/dev/null | sed 's/^/  /'

sec "3. 识别热点网段"
HOTSPOT_IF=""
HOTSPOT_IP=""
while read -r iface state addr rest; do
  [ -z "${addr:-}" ] && continue
  case "$addr" in
    192.168.137.*)
      HOTSPOT_IF="$iface"; HOTSPOT_IP="${addr%%/*}"
      echo "  命中 Windows 移动热点默认网段: $iface = $HOTSPOT_IP"
      ;;
    192.168.0.*|192.168.1.*|192.168.50.*|172.20.10.*)
      echo "  疑似热点/共享网段: $iface = $addr （需人工确认）"
      ;;
  esac
done < <(ip -br -4 a 2>/dev/null)

if [ -z "$HOTSPOT_IF" ]; then
  echo
  echo "  没找到 192.168.137.x 网段。可能原因："
  echo "    · Windows 移动热点还没开"
  echo "    · 热点开了但网段不是默认的 192.168.137.x"
  echo "    · WSL 没看到 Windows 的网卡（NAT 模式限制）"
else
  echo "  热点网卡: $HOTSPOT_IF ($HOTSPOT_IP)"
fi

sec "4. 热点下挂了哪些设备"
if [ -n "$HOTSPOT_IF" ]; then
  echo "  扫描热点网段（这一步需要几秒）..."
  SUBNET=$(echo "$HOTSPOT_IP" | awk -F. '{print $1"."$2"."$3".0/24"}')
  if command -v nmap >/dev/null 2>&1; then
    nmap -sn -T4 "$SUBNET" 2>/dev/null \
      | grep -E 'Nmap scan report|MAC Address' | sed 's/^/    /'
  else
    echo "    缺 nmap，用 arp 表代替:"
    ip neigh show dev "$HOTSPOT_IF" 2>/dev/null | sed 's/^/    /'
  fi
else
  echo "  跳过：热点网卡未识别"
fi

sec "5. NAT / 转发是否就绪"
FWD=$(sysctl -n net.ipv4.ip_forward 2>/dev/null)
echo "  WSL 内 ip_forward = ${FWD:-未知}  （这是 WSL 自己的，和 Windows ICS 无关）"
echo
echo "  注意: 同学走的是 **Windows 的 ICS**，不是 WSL 的 iptables。"
echo "  WSL 里的 ip_forward / MASQUERADE 对同学不起作用。"
if command -v iptables >/dev/null 2>&1; then
  echo
  echo "  WSL 当前 NAT 规则（仅供确认，不是共享依据）:"
  iptables -t nat -S POSTROUTING 2>/dev/null | grep -i masquerade | sed 's/^/    /' || echo "    无"
fi

sec "6. 判定与下一步"
if [ "$CODE" = "204" ] && [ -n "$HOTSPOT_IF" ]; then
  echo "  ✅ 两个条件都满足：已认证 + 热点已开"
  echo
  echo "  现在让同学连热点，然后在他设备上验证："
  echo "    · 安卓/iOS: 连上后浏览器打开 http://neverssl.com"
  echo "    · 不出现 Portal 登录页、直接能打开 = 绕过认证成功"
  echo
  echo "  如果同学还是被弹 Portal 页 → ICS 没生效，回 Windows 重设（见 docs/09_HOTSPOT_GUIDE.md）"
elif [ "$CODE" = "204" ]; then
  echo "  ⏳ 已认证，但热点还没开"
  echo
  echo "  Windows 上做（推荐用系统设置，自动配 ICS）:"
  echo "    设置 → 网络和 Internet → 移动热点"
  echo "    「共享我的以下 Internet 连接」选 WLAN（校园网那个）"
  echo "    编辑 → 改 SSID 和密码 → 打开"
  echo
  echo "  开完重跑本脚本确认。"
else
  echo "  ❌ 本机未认证，先解决认证（scripts/01_recon.sh → 02 → 03）"
fi

# ---------- watch 模式 ----------
if [ "${1:-}" = "--watch" ]; then
  sec "7. 实时监控（Ctrl+C 退出）"
  echo "  每 5 秒刷新：在线状态 + 热点客户端数"
  while true; do
    c=$(curl -s -o /dev/null -m 5 -w '%{http_code}' \
        http://connectivitycheck.gstatic.com/generate_204 2>/dev/null)
    n=0
    if [ -n "$HOTSPOT_IF" ]; then
      n=$(ip neigh show dev "$HOTSPOT_IF" 2>/dev/null | grep -c REACHABLE)
    fi
    printf '  [%s] 认证=%s  热点客户端=%s\n' "$(date +%H:%M:%S)" "${c:-000}" "$n"
    sleep 5
  done
fi
