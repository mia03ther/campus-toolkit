#!/usr/bin/env bash
# 07_diag.sh —— 网络诊断：代理 / 被墙层 / IPv6 一次分清
#
# 用法:
#   bash 07_diag.sh              # 跑全部
#   bash 07_diag.sh --quick      # 只跑关键项
#
# 输出最后会给出「结论摘要」，按摘要走对应方案。

set -u

QUICK=0
[ "${1:-}" = "--quick" ] && QUICK=1

PROBE_URL="http://connectivitycheck.gstatic.com/generate_204"
TIMEOUT=8
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

hr() { printf '%.0s─' $(seq 1 62); echo; }
sec() { echo; hr; echo " $*"; hr; }
kv() { printf '  %s：%s\n' "$1" "$2"; }

# ---------- 0. 基础信息 ----------
sec "0. 基础信息"
IFACE=$(ip -4 route show default 2>/dev/null | awk '/default via/ {for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
IFACE=${IFACE:-eth0}
IP4=$(ip -4 addr show "$IFACE" 2>/dev/null | awk '/inet /{print $2; exit}')
GW=$(ip -4 route show default 2>/dev/null | awk '/default via/{print $3; exit}')
kv "网卡" "$IFACE"
kv "IPv4" "${IP4:-无}"
kv "网关" "${GW:-无}"
kv "主机名" "$(hostname)"
kv "内核" "$(uname -r)"

# ---------- 1. 认证状态 ----------
sec "1. Portal 认证状态"
CODE=$(curl -s -o /dev/null -m "$TIMEOUT" -w '%{http_code}' "$PROBE_URL" 2>/dev/null)
kv "探针返回" "${CODE:-000}"
case "$CODE" in
  204) AUTH="已认证在线" ;;
  200) AUTH="已认证(返回200)" ;;
  30*) AUTH="未认证(被重定向)" ;;
  000) AUTH="完全不通" ;;
  *)   AUTH="异常($CODE)" ;;
esac
kv "判定" "$AUTH"

LOC=$(curl -s -D - -o /dev/null -m "$TIMEOUT" http://captive.apple.com/hotspot-detect.html 2>/dev/null \
      | grep -i '^location:' | head -1 | tr -d '\r')
kv "重定向目标" "${LOC:-无(说明没被劫持)}"

# ---------- 2. 代理检测 ----------
sec "2. 代理检测"
PROXY_ENV=$(env | grep -iE '^(http_proxy|https_proxy|all_proxy|HTTP_PROXY|HTTPS_PROXY|ALL_PROXY)=' | tr '\n' ' ')
kv "环境变量" "${PROXY_ENV:-无}"

echo "  本地监听端口:"
FOUND_PORT=""
for p in 7890 7891 7897 1080 10808 10809 2080 7895 8080; do
  if (exec 3<>/dev/tcp/127.0.0.1/$p) 2>/dev/null; then
    echo "    127.0.0.1:$p  在听"
    [ -z "$FOUND_PORT" ] && FOUND_PORT=$p
    exec 3<&- 2>/dev/null
  fi
done
[ -z "$FOUND_PORT" ] && echo "    (无常见代理端口在听)"
kv "选用代理端口" "${FOUND_PORT:-无}"

TUNS=$(ip -br a 2>/dev/null | awk '$2=="UP"||$2=="UNKNOWN"{print $1}' | grep -Ei '^(tun|utun|tap|wg|Meta|Mihomo|Clash)' | tr '\n' ' ')
kv "TUN/VPN 网卡" "${TUNS:-无}"
kv "resolv.conf" "$(grep -E '^nameserver' /etc/resolv.conf 2>/dev/null | head -2 | tr '\n' ' ')"

# ---------- 3. 双通道出口对照 ----------
sec "3. 出口 IP 对照（直连 vs 代理）"
DIRECT_IP=$(curl --noproxy '*' -s -m 10 https://ipinfo.io/ip 2>/dev/null | tr -d '[:space:]')
kv "直连出口" "${DIRECT_IP:-取不到}"

if [ -n "$FOUND_PORT" ]; then
  PROXY_IP=$(curl -s -m 10 -x "http://127.0.0.1:$FOUND_PORT" https://ipinfo.io/ip 2>/dev/null | tr -d '[:space:]')
  kv "代理出口" "${PROXY_IP:-取不到}"
else
  kv "代理出口" "无本地代理端口"
fi

if [ -n "$DIRECT_IP" ] && [ -n "${PROXY_IP:-}" ] && [ "$DIRECT_IP" != "$PROXY_IP" ]; then
  kv "对照结论" "直连与代理出口不同 → 代理生效"
elif [ -n "$DIRECT_IP" ]; then
  kv "对照结论" "直连出口即当前出口($DIRECT_IP)"
fi

echo
echo "  出口归属:"
INFO=$(curl -s -m 10 https://ipinfo.io/json 2>/dev/null)
if [ -n "$INFO" ]; then
  for k in ip country city org; do
    v=$(printf '%s' "$INFO" | grep -o "\"$k\": *\"[^\"]*\"" | head -1 | sed 's/.*: *"//;s/"$//')
    [ -n "$v" ] && kv "  $k" "$v"
  done
else
  echo "    取不到"
fi

# ---------- 4. 被墙形态矩阵 ----------
if [ "$QUICK" -eq 0 ]; then
  sec "4. 目标可达性矩阵"
  printf '  %-26s %-14s %-14s\n' "目标" "直连" "代理"
  printf '  %-26s %-14s %-14s\n' "----" "----" "----"
  for u in https://www.baidu.com https://www.qq.com https://www.google.com \
           https://github.com https://www.youtube.com https://x.com; do
    d=$(curl --noproxy '*' -s -o /dev/null -m "$TIMEOUT" -w '%{http_code}/%{time_connect}' "$u" 2>/dev/null)
    d=${d:-FAIL}
    if [ -n "$FOUND_PORT" ]; then
      p=$(curl -s -o /dev/null -m "$TIMEOUT" -x "http://127.0.0.1:$FOUND_PORT" -w '%{http_code}/%{time_connect}' "$u" 2>/dev/null)
      p=${p:-FAIL}
    else
      p="-"
    fi
    printf '  %-26s %-14s %-14s\n' "$u" "$d" "$p"
  done
  echo "  (格式: HTTP码/连接耗时秒)"
fi

# ---------- 5. DNS 污染检测 ----------
sec "5. DNS 污染检测"
LOCAL4=$(getent ahostsv4 www.google.com 2>/dev/null | awk '{print $1}' | head -1)
kv "本地解析(IPv4)" "${LOCAL4:-无}"
if command -v dig >/dev/null 2>&1; then
  kv "阿里DNS" "$(dig +short +time=3 www.google.com @223.5.5.5 2>/dev/null | head -1)"
  kv "腾讯DNS" "$(dig +short +time=3 www.google.com @119.29.29.29 2>/dev/null | head -1)"
fi
DOH=$(curl -s -m "$TIMEOUT" -H 'accept: application/dns-json' \
  'https://1.1.1.1/dns-query?name=www.google.com&type=A' 2>/dev/null \
  | grep -o '"data":"[0-9.]*"' | head -1 | sed 's/"data":"//;s/"//')
kv "DoH(1.1.1.1)" "${DOH:-取不到}"

# ---------- 6. IPv6 ----------
sec "6. IPv6 状态"
V6G=$(ip -6 addr show scope global 2>/dev/null | grep -c 'inet6')
kv "全局 v6 地址数" "$V6G"
V6R=$(ip -6 route show default 2>/dev/null | head -1)
kv "v6 默认路由" "${V6R:-无}"
if [ "$V6G" -gt 0 ]; then
  V6IP=$(curl -6 -s -m "$TIMEOUT" https://api64.ipify.org 2>/dev/null | tr -d '[:space:]')
  kv "v6 出网 IP" "${V6IP:-不通}"
  if command -v ping6 >/dev/null 2>&1 || command -v ping >/dev/null 2>&1; then
    if ping -6 -c 2 -W 2 2400:3200::1 >/dev/null 2>&1; then
      kv "ping6 阿里" "通"
    else
      kv "ping6 阿里" "不通"
    fi
  fi
else
  kv "判定" "无全局 v6 地址，v6 出口不可用"
fi

# ---------- 7. 结论摘要 ----------
sec "7. 结论摘要"
echo "  认证状态 : $AUTH"
echo "  直连出口 : ${DIRECT_IP:-未知}"
if [ -n "${PROXY_IP:-}" ]; then
  echo "  代理出口 : $PROXY_IP"
fi
# 判定逻辑：多 A 记录轮询会导致 IP 不同，不能简单比对相等
# 真正要看的是「解析结果是否可疑」
dns_verdict() {
  local ip="$1"
  if [ -z "$ip" ]; then
    echo "解析失败 → 疑似被拦"
    return
  fi
  case "$ip" in
    0.0.0.0|127.*|10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*)
      echo "返回内网/黑洞地址($ip) → 确认污染"
      return ;;
  esac
  # 已知投毒的 Facebook/Twitter 段（经典 GFW 投毒特征）
  case "$ip" in
    31.13.*|59.24.*|243.185.187.*|46.82.174.*|8.7.198.*|78.16.49.*|93.46.8.*)
      echo "命中已知投毒段($ip) → 确认污染"
      return ;;
  esac
  echo "返回正常公网地址($ip) → 未见污染"
}

if [ -n "${LOCAL4:-}" ]; then
  echo "  DNS      : $(dns_verdict "$LOCAL4")"
else
  echo "  DNS      : 本地解析拿不到 IPv4 → 疑似被拦"
fi
if [ -n "$DOH" ]; then
  echo "  DoH 对照 : $DOH"
fi
echo "  IPv6     : $([ "$V6G" -gt 0 ] && echo '有全局地址，可测直通' || echo '不可用')"

echo
hr
echo " 下一步建议"
hr
cat <<'TIP'
  认证=未认证  → 先跑 scripts/01_recon.sh 找 Portal，再 02/03 登录
  直连与代理出口不同 → 代理已生效，问题是稳定性，不是"墙"
  直连出口是国内且境外站点 FAIL → 需要隧道或 DoH
  直连出口是境外 → 已全局代理，重点转到「共享给同学」
  DNS 污染 → dnscrypt-proxy / DoH
  IPv6 有全局地址 → 先测 v6 直通，可能白嫖一条出口
TIP
