#!/usr/bin/env bash
# 08_share_proxy.sh —— 检测机场/代理的局域网共享状态，生成给同学的配置
#
# 用法:
#   bash 08_share_proxy.sh
#
# 前提: Windows 侧机场客户端已勾选「允许局域网连接 / Allow LAN」
# 作用: 找出可用端口 -> 验证真的能出网 -> 打印同学该填什么

set -u
TIMEOUT=8

hr() { printf '%.0s─' $(seq 1 60); echo; }
sec() { echo; hr; echo " $*"; hr; }

sec "1. 定位 Windows 宿主"
# 镜像模式: localhost 就是宿主；NAT 模式: 默认网关是宿主
GW=$(ip -4 route show default 2>/dev/null | awk '/default via/{print $3; exit}')
WIN_IP=""
for cand in "$GW" "127.0.0.1" "$(hostname).local"; do
  [ -z "$cand" ] && continue
  if timeout 3 bash -c "exec 3<>/dev/tcp/$cand/445" 2>/dev/null || \
     timeout 3 bash -c "exec 3<>/dev/tcp/$cand/135" 2>/dev/null; then
    WIN_IP="$cand"
    break
  fi
done
echo "  默认网关   : ${GW:-无}"
echo "  宿主候选   : ${WIN_IP:-未识别}"

sec "2. 扫描代理端口（在宿主上）"
PORTS="7890 7891 7897 7895 1080 10808 10809 2080 8080 1081"
OPEN=""
# 候选宿主去重: 已识别宿主 / 127.0.0.1(镜像模式) / 网关(NAT模式) / hostname.local
CANDS=$(printf '%s\n' "$WIN_IP" "127.0.0.1" "$GW" "$(hostname).local" | awk 'NF && !seen[$0]++')
for host in $CANDS; do
  for p in $PORTS; do
    if timeout 2 bash -c "exec 3<>/dev/tcp/$host/$p" 2>/dev/null; then
      echo "  $host:$p  可连"
      OPEN="$OPEN $host:$p"
    fi
  done
done
[ -z "$OPEN" ] && echo "  (没有可连的端口 —— 机场的 Allow LAN 大概没开)"

sec "3. 逐端口验证能否真的出网"
GOOD_HTTP=""
GOOD_SOCKS=""
for hp in $OPEN; do
  host=${hp%:*}; p=${hp#*:}
  # 先试 HTTP 代理
  code=$(curl -s -o /dev/null -m "$TIMEOUT" -x "http://$host:$p" \
         -w '%{http_code}' https://www.google.com 2>/dev/null)
  if [ "$code" = "200" ]; then
    echo "  $hp  HTTP 代理可用 (google 200)"
    [ -z "$GOOD_HTTP" ] && GOOD_HTTP="$hp"
    continue
  fi
  # 再试 SOCKS5
  code=$(curl -s -o /dev/null -m "$TIMEOUT" -x "socks5h://$host:$p" \
         -w '%{http_code}' https://www.google.com 2>/dev/null)
  if [ "$code" = "200" ]; then
    echo "  $hp  SOCKS5 代理可用 (google 200)"
    [ -z "$GOOD_SOCKS" ] && GOOD_SOCKS="$hp"
    continue
  fi
  echo "  $hp  连得上但出网失败(HTTP=$code)"
done

sec "4. 出口身份核对"
if [ -n "$GOOD_HTTP" ]; then
  echo "  经 $GOOD_HTTP 出网:"
  curl -s -m "$TIMEOUT" -x "http://$GOOD_HTTP" https://ipinfo.io/json 2>/dev/null \
    | tr -d '\n' | sed 's/,/,\n    /g' | sed 's/^/    /'
  echo
elif [ -n "$GOOD_SOCKS" ]; then
  echo "  经 $GOOD_SOCKS 出网:"
  curl -s -m "$TIMEOUT" -x "socks5h://$GOOD_SOCKS" https://ipinfo.io/json 2>/dev/null \
    | tr -d '\n' | sed 's/,/,\n    /g' | sed 's/^/    /'
  echo
else
  echo "  没有可用代理，跳过"
fi

sec "5. 给同学的配置（照抄）"
LAN_IP=$(ip -4 addr show "$(ip -4 route show default | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1);exit}}')" 2>/dev/null \
         | awk '/inet /{print $2}' | cut -d/ -f1)
echo "  校园网 IP   : ${LAN_IP:-未知}   ← 同学连校园网时填这个"
echo "  热点网卡 IP : 用 Windows ipconfig 看「无线局域网适配器 本地连接*」"
echo "                (通常是 192.168.137.1，同学连热点时填这个)"
echo
if [ -n "$GOOD_HTTP" ]; then
  hp=${GOOD_HTTP#*:}
  cat <<EOF
  ┌────────────────────────────────────────────┐
  │  类型   : HTTP 代理                        │
  │  地址   : ${LAN_IP:-<你的IP>}                       │
  │  端口   : $hp                                 │
  └────────────────────────────────────────────┘
  同学设备(安卓/iOS/Windows/macOS)设置方法:
    安卓  : 设置 → WLAN → 长按当前网络 → 修改网络
            → 高级 → 代理 = 手动 → 主机名填上面地址, 端口填 $hp
    iOS   : 设置 → 无线局域网 → 点右侧 ⓘ
            → 配置代理 → 手动 → 服务器/端口同上
    Windows: 设置 → 网络和 Internet → 代理
            → 手动设置代理 → 打开 → 填地址和端口
    macOS : 系统设置 → 网络 → 详细信息 → 代理
            → 网页代理(HTTP) → 填地址和端口
EOF
fi
if [ -n "$GOOD_SOCKS" ]; then
  hp=${GOOD_SOCKS#*:}
  echo
  echo "  另可用 SOCKS5: ${LAN_IP:-<你的IP>}:$hp （需客户端支持，如 v2rayN/SwitchyOmega）"
fi

sec "6. 还差的步骤（在 Windows 上做）"
cat <<'TIP'
  □ 1. 机场客户端勾选「允许局域网连接 / Allow LAN」
         Clash Verge : 设置 → 允许局域网
         Clash 内核   : allow-lan: true
         v2rayN      : 参数设置 → 允许来自局域网的连接
  □ 2. 防火墙放行端口（管理员 PowerShell）
         New-NetFirewallRule -DisplayName "ProxyLAN" -Direction Inbound `
           -Protocol TCP -LocalPort 7890,7891,7897 -Action Allow
  □ 3. 开热点
         设置 → 网络和 Internet → 移动热点 → 打开
         记下热点名称和密码，同学连这个
  □ 4. 热点网段要能访问到你
         移动热点默认 192.168.137.x，同学连上后
         代理地址填你「热点网卡」的 IP，不一定是校园网那个 IP
         用 ipconfig 看「无线局域网适配器 本地连接*」那块的 IPv4
TIP

sec "7. 现实提醒"
cat <<'TIP'
  · 机场账号有并发设备数限制，但同学走的是你这 1 台机器的连接，
    从机场视角只算 1 个设备，一般不会触发限制。
  · 校园网只看到你 1 个 IP/MAC，也不会判定多设备。
  · 热点覆盖 10~30 米，实际受益的是同寝室/隔壁。
  · 你的机器必须一直开着，关机即断。
  · 走代理的流量会计入你的机场套餐，注意流量。
TIP
