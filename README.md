# Campus Toolkit

校园网 Portal 认证侦察 / 自动登录 / 代理检测 / 多设备共享 / 内网穿透全套脚本与操作指南。

## 目录结构

```text
campus-toolkit/
├── README.md
├── requirements.txt
├── .gitignore
├── .gitattributes
├── scripts/
│   ├── 01_recon.sh              # Portal 侦察 / IPv6 直通 / 同网段设备扫描
│   ├── 02_analyze_portal.py     # 从 F12 cURL 自动识别 Portal 协议并提取参数
│   ├── 03_login_portal.py       # 通用 Portal 登录守护（锐捷 / Dr.COM / 表单）
│   ├── 03_login_srun.py         # 深澜 srun 自动登录守护（SRBX1 四步流程）
│   ├── srun_crypto.py           # 深澜 SRBX1 加密实现（XXTEA + 自定义 Base64 + HMAC）
│   ├── 04_share_nat.sh          # Linux NAT + 热点 + TTL 归一化共享
│   ├── 05_tunnel.sh             # 内网穿透（frp / chisel / tailscale / cloudflared）
│   ├── 07_diag.sh               # 一键诊断（认证 / 代理 / 出口对照 / DNS / IPv6）
│   ├── 08_share_proxy.sh        # 检测本地代理局域网共享并生成客户端配置
│   ├── 09_hotspot.sh            # 检查热点共享与已认证网关状态（WSL2/Linux）
│   └── 09_hotspot_check.ps1     # Windows 侧热点与 ICS 只读检查脚本
└── docs/
    ├── WSL2_GUIDE.md            # Windows / WSL2 环境配置与测试全流程
    ├── 09_HOTSPOT_GUIDE.md      # 一台已认证机器带多台设备（Windows 移动热点 / ICS）
    ├── SRUN_PROTOCOL_REF.md     # 深澜（Srun）协议规范参考
    └── 06_jailbreak_prompt.md   # Prompt 模板参考
```

## 文件清单

| 文件 | 作用 | 验证状态 |
|---|---|---|
| [scripts/01_recon.sh](scripts/01_recon.sh) | 侦察：Portal 地址、协议指纹、IPv6 直通、同网段存活设备 | `bash -n` 通过，实跑通过 |
| [scripts/02_analyze_portal.py](scripts/02_analyze_portal.py) | 从 F12 抓的 cURL 自动判定协议家族 + 抽参数 | 锐捷样本实测识别正确 |
| [scripts/03_login_portal.py](scripts/03_login_portal.py) | 通用登录守护（锐捷 / Dr.COM / 通用表单） | dry-run 通过 |
| [scripts/03_login_srun.py](scripts/03_login_srun.py) | 深澜 srun 登录守护（四步流程） | dry-run 通过 |
| [scripts/srun_crypto.py](scripts/srun_crypto.py) | 深澜加密：XXTEA + 自定义 base64 + HMAC 链 | **官方向量 6/6 通过** |
| [scripts/04_share_nat.sh](scripts/04_share_nat.sh) | NAT 共享上网 + 热点 + TTL 归一化 | `bash -n` 通过 |
| [scripts/05_tunnel.sh](scripts/05_tunnel.sh) | 内网穿透（frp / chisel / tailscale / cloudflared） | `bash -n` 通过 |
| [scripts/07_diag.sh](scripts/07_diag.sh) | **一键诊断：代理 / 被墙层 / IPv6 / DNS 污染** | 实跑通过 |
| [scripts/08_share_proxy.sh](scripts/08_share_proxy.sh) | **代理局域网共享检测与客户端配置生成** | `bash -n` 通过 |
| [scripts/09_hotspot.sh](scripts/09_hotspot.sh) | **检查热点共享状态（WSL2 / Linux）** | 实跑通过 |
| [scripts/09_hotspot_check.ps1](scripts/09_hotspot_check.ps1) | **Windows 侧只读热点与 ICS 检查脚本** | 结构检查通过 |
| [docs/WSL2_GUIDE.md](docs/WSL2_GUIDE.md) | **Windows / WSL2 测试全流程** | — |
| [docs/09_HOTSPOT_GUIDE.md](docs/09_HOTSPOT_GUIDE.md) | **一台认证机器带多台设备完整手册** | — |
| [docs/SRUN_PROTOCOL_REF.md](docs/SRUN_PROTOCOL_REF.md) | 深澜协议规范（逆向参考） | — |
| [docs/06_jailbreak_prompt.md](docs/06_jailbreak_prompt.md) | Prompt 五段式模板 | — |

## 第一步（诊断）

```bash
bash scripts/07_diag.sh          # 全量
bash scripts/07_diag.sh --quick  # 只跑关键项
```

输出末尾的「结论摘要」直接告诉你该走哪条路。

## 环境选择

Windows 用户先读 [docs/WSL2_GUIDE.md](docs/WSL2_GUIDE.md)。核心提醒：

- WSL2 默认 NAT 模式，脚本看到的 IP 是 `172.x`，Portal 认证要用 `ip_override` 填 Windows 真实 IP，或切 `networkingMode=mirrored`
- 抓包在 Windows Wireshark，抓登录请求在浏览器 F12
- 热点和 ICS 共享在 Windows 做，WSL2 里开热点无效

## 核心目标：一台已认证机器带多台设备

**不用破解认证**。你的机器已经过了 Portal（`204`），开热点让同学连，Windows 的 ICS 做 NAT，同学流量从**你的 IP** 出去。校园网只看到 1 个 IP / 1 个 MAC，同学那边不弹登录页。

```bash
bash scripts/09_hotspot.sh          # 检查状态
bash scripts/09_hotspot.sh --watch  # 实时监控
```

Windows 侧也可以直接只读检查：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\09_hotspot_check.ps1
```

Windows 设置路径：`设置 → 网络和 Internet → 移动热点`，**「共享我的以下 Internet 连接」必须选 WLAN**，然后打开开关。详细见 [docs/09_HOTSPOT_GUIDE.md](docs/09_HOTSPOT_GUIDE.md)。

如果需要顺带共享本地代理（Clash / v2rayN 等），可运行：

```bash
bash scripts/08_share_proxy.sh
```

## 执行顺序

```bash
1. bash scripts/01_recon.sh                          # 摸清环境，记下 $PORTAL
2. 试 IPv6 直通: curl -6 -s https://api64.ipify.org
   成立就跳到第 7 步
3. 试 MAC 克隆（找同网段已认证设备的 MAC）
   成立就跳到第 7 步
4. F12 抓登录请求 -> Copy as cURL -> 存 req.txt
5. python3 scripts/02_analyze_portal.py req.txt      # 判定协议族
6. python3 scripts/srun_crypto.py --selftest         # 深澜用户先验算法
   填 scripts/03_login_*.py 的 CFG -> --dry-run -> 真跑
7. sudo bash scripts/04_share_nat.sh up              # Linux 网关共享给同学（Windows 用 ICS）
8. bash scripts/05_tunnel.sh chisel-client           # 打穿透
```

## 深澜 srun 两代协议（关键区分）

| | 老版 | 新版 |
|---|---|---|
| info 前缀 | `{SRUN2}` | `{SRBX1}` |
| 加密 | xEncode (TEA 变体) | **XXTEA** |
| base64 | 标准表 | **自定义字母表** |
| password | `{MD5}`+md5(密码) | `{MD5}`+HMAC-MD5(token, 密码) |
| 前置请求 | 无 | **必须先 get_challenge 拿 token** |
| chksum | sha1(info+"srun") | sha1(token 插在每个字段之间) |

`scripts/02_analyze_portal.py` 看到 `get_challenge` / `srun_bx1` / `SRBX1` 就是新版。`scripts/srun_crypto.py` 实现的是**新版**，用公开官方向量验证过。

## 环境依赖

- Debian 12 / Ubuntu 22.04+（或 Windows + WSL2）
- 系统工具：`nmap curl jq python3 dnsmasq hostapd iptables openssl`
- Python 依赖：`pip3 install -r requirements.txt`（通用表单登录器依赖 `requests`，深澜脚本零第三方依赖）
- 单文件工具（按需下载）：`frp`、`chisel`、`cloudflared`、`tailscale`

## 关键点速查

- **IPv6 直通** 命中率最高，先试它。
- **MAC 克隆** 第二高，看 `nmap -sn` 输出的 MAC。
- **TTL 归一化** 是共享不被发现的核心：
  `iptables -t mangle -A POSTROUTING -j TTL --ttl-set 64`
- **深澜新版必须现取 challenge**，token 60 秒过期，硬编码无效。
- 穿透选型：有 VPS 用 `frp`，只有 443 用 `chisel`，全自动用 `tailscale`。
