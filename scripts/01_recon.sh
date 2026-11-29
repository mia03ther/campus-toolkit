#!/usr/bin/env bash
# 01_recon.sh —— 校园网 Portal 认证侦察
# 目的: 在未登录状态下摸清 认证服务器地址 / 重定向逻辑 / 协议家族 / 是否 IPv6 直通
# 用法: bash 01_recon.sh
set -u

echo "=============================================="
echo "[1] 当前网络身份"
echo "=============================================="
ip -br a
echo "--- 默认路由 / 网关 ---"
ip route show default
GW=$(ip route show default | awk '{print $3; exit}')
echo "网关 = ${GW:-未知}"

echo
echo "=============================================="
echo "[2] 触发 Portal 重定向 (抓认证服务器)"
echo "=============================================="
for probe in \
  "http://captive.apple.com/hotspot-detect.html" \
  "http://connectivitycheck.gstatic.com/generate_204" \
  "http://www.msftconnecttest.com/connecttest.txt" \
  "http://1.1.1.1/" ; do
  echo "--- $probe"
  curl -s -m 6 -o /dev/null -D - "$probe" 2>/dev/null \
    | grep -Ei '^(HTTP/|location:|refresh:)' | head -5
  echo
done

echo "=============================================="
echo "[3] DNS 行为检测 (判断是否被劫持/污染)"
echo "=============================================="
for d in www.baidu.com www.google.com github.com; do
  echo "--- $d"
  getent hosts "$d" | head -3
done
echo "--- 直连公共DNS 对比 ---"
if command -v dig >/dev/null 2>&1; then
  dig +short +time=3 @223.5.5.5 www.baidu.com | head -3
else
  echo "无 dig，用 nslookup 或直接跳过后面的 getent 对比"
fi

echo
echo "=============================================="
echo "[4] IPv6 直通测试 —— 校园网最经典的漏点"
echo "=============================================="
echo "本机全局 IPv6 地址:"
ip -6 addr show scope global | grep -E 'inet6' || echo "  无全局 IPv6"
echo "--- 不认证直接走 IPv6 出网? ---"
curl -6 -s -m 8 -o /dev/null -w "  IPv6 到 ipv6.google.com: HTTP %{http_code} 耗时 %{time_total}s\n" \
  "https://ipv6.google.com/" 2>/dev/null || echo "  IPv6 出网失败"
curl -6 -s -m 8 "https://api64.ipify.org?format=json" 2>/dev/null && echo "  ↑ 若返回公网IPv6且无需认证 = IPv6 绕过成立"

echo
echo "=============================================="
echo "[5] 认证服务器端口扫描"
echo "=============================================="
PORTAL=${PORTAL:-""}
if [ -z "$PORTAL" ]; then
  echo "未设置 PORTAL 变量。请把第[2]步看到的 Location 域名/IP 填进来:"
  echo "   export PORTAL=10.x.x.x && bash $0"
else
  echo "目标: $PORTAL"
  nmap -Pn -T4 --top-ports 200 -sV "$PORTAL" 2>/dev/null | tail -30
  echo "--- Portal 协议常用端口 ---"
  nmap -Pn -T4 -p 80,443,8080,8443,2000,1812,1813,3799 "$PORTAL" 2>/dev/null | tail -20
  echo "--- UDP Portal 协议 (H3C/Basip) ---"
  nmap -Pn -sU -T4 -p 2000,3799 "$PORTAL" 2>/dev/null | tail -15
fi

echo
echo "=============================================="
echo "[6] 同网段存活设备 (找已认证的机器/教师机)"
echo "=============================================="
if [ -n "${GW:-}" ]; then
  SUBNET=$(echo "$GW" | awk -F. '{print $1"."$2"."$3".0/24"}')
  echo "扫描 $SUBNET"
  nmap -sn -T4 "$SUBNET" 2>/dev/null | grep -E 'Nmap scan report|MAC Address' | head -60
fi

echo
echo "=============================================="
echo "[7] 下一步"
echo "=============================================="
cat <<'TIP'
打开浏览器 F12 -> Network，手动点一次登录，
把 login 请求右键 "Copy as cURL" 存成 req.txt，然后：
    python3 scripts/02_analyze_portal.py req.txt
TIP
