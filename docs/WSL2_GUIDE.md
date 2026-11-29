# WSL2 测试指南（Windows Terminal 环境）

> 目标：在 Windows 上把 campus-toolkit 跑起来，并避开 WSL2 特有的三个坑。

---

## 0. 先判断：你到底该在 WSL2 还是 Windows 里跑

| 要做的事 | 在哪跑 | 原因 |
|---|---|---|
| Portal 认证脚本 | **WSL2（镜像模式）** | 脚本是 Python/bash |
| 抓登录请求 | **Windows 浏览器 F12** | Portal 页面在浏览器里 |
| 抓包分析 | **Windows Wireshark** | WSL2 默认抓不到 WiFi 流量 |
| MAC 克隆 | **Windows 网卡属性** | WSL2 改 MAC 影响不到宿主 |
| NAT 共享给同学 | **Windows（ICS）** 或 WSL2 | 见第 6 节 |
| 内网穿透 | **WSL2** | frp/chisel 在 Linux 更顺 |

---

## 1. 检查 WSL2 状态

**Windows Terminal 里按 `Ctrl+Shift+2` 新开一个 PowerShell 标签**，执行：

```powershell
wsl -l -v
```

三种情况：

**A. 显示 `Ubuntu-22.04  Running  2`** → 已经好了，跳到第 2 节。

**B. 显示版本是 `1`** → 升级：
```powershell
wsl --set-version Ubuntu-22.04 2
wsl --set-default-version 2
```

**C. 提示"未安装"** → 装：
```powershell
wsl --install -d Ubuntu-22.04
```
装完**重启电脑**，首次启动会让你设 Linux 用户名和密码（这个密码后面 `sudo` 要用）。

---

## 2. 从 Windows Terminal 进入 WSL

**方式一（最常用）**：Terminal 顶部下拉箭头 `∨` → 选 `Ubuntu-22.04`。

**方式二**：在 PowerShell 标签里直接敲：
```powershell
wsl
```

**方式三**：在任意文件夹右键 → "在终端中打开" → 再敲 `wsl`，会**直接进入该目录**。

确认你在 Linux 里了：
```bash
uname -a          # 显示 Linux ... microsoft-standard-WSL2
cat /etc/os-release | head -2
```

---

## 3. 【关键】先检查网络模式，这决定脚本能不能用

```bash
ip -br a
ip -4 route show default
```

### 情况 A：看到 `eth0  172.x.x.x/20`，网关 `172.x.x.1`

**这是 NAT 模式（WSL2 默认）。有问题**：

- WSL2 的出口 IP 是 Windows 的校园网 IP，但 **WSL2 看到的自己是 172.x 虚拟地址**
- `srun` 认证要求 `ip` 参数是**门户看到的那个 IP**（Windows 的校园网 IP）
- 你直接跑，`ip` 参数填 172.x，认证会失败（`ip_mismatch`）

**解决**：从 Windows 拿到真实 IP，填进 `ip_override`。

PowerShell 里：
```powershell
ipconfig | findstr /C:"IPv4"
```
找到校园网网卡那块（通常是 `无线局域网适配器 WLAN` 下的 `IPv4 地址`），记成 `10.x.x.x`。

然后编辑 `scripts/03_login_srun.py`：
```python
"ip_override": "10.x.x.x",   # 填 Windows 的校园网 IP
```

### 情况 B：看到和 Windows 一样的接口（`wlan0` / `Wi-Fi`），IP 是真实校园网地址

**这是镜像模式（mirrored），最佳状态**。什么都不用改。

### 怎么切到镜像模式（Windows 11 22H2 及以上）

在 **Windows** 里新建/编辑 `C:\Users\<你的用户名>\.wslconfig`：

```ini
[wsl2]
networkingMode=mirrored
dnsTunneling=true
firewall=false
autoProxy=true
```

然后 PowerShell：
```powershell
wsl --shutdown
wsl
```

回去再 `ip -br a` 看，应该能看到和 Windows 一样的网卡了。

> **为什么推荐镜像模式**：省掉 `ip_override` 的麻烦，DNS 也跟着 Windows 走，`localhost` 双向互通，抓包也能从 Windows 侧看到 WSL 的流量。

---

## 4. 开启 systemd（要用 systemctl 就必须做）

WSL2 默认不带 systemd，`sudo systemctl start dnsmasq` 会报 `System has not been booted with systemd`。

```bash
sudo tee /etc/wsl.conf > /dev/null <<'EOF'
[boot]
systemd=true
EOF
```

然后 PowerShell 里 `wsl --shutdown`，重新进 WSL，验证：
```bash
systemctl --version | head -1
```

---

## 5. 装依赖

```bash
sudo apt update
sudo apt install -y python3 python3-pip nmap curl jq iproute2 iptables \
                    dnsmasq hostapd tcpdump openssl ca-certificates
```

Python 库（通用登录器需要 `requests`）：
```bash
pip3 install --user requests
```

验证：
```bash
nmap --version | head -1
python3 -c "import requests; print('requests', requests.__version__)"
```

---

## 6. 获取工具包进 WSL

推荐直接用 `git clone` 拉取仓库：

```bash
mkdir -p ~/work && cd ~/work
git clone https://github.com/mia03ther/campus-toolkit.git
cd campus-toolkit
ls
```

如果本地已经有压缩包，WSL 自动挂载了 Windows 磁盘，**不用 scp、不用共享文件夹**：

```bash
mkdir -p ~/work && cd ~/work
ls /mnt/c/Users/          # 找到你的 Windows 用户名
cp /mnt/c/Users/<你的用户名>/Downloads/campus-toolkit.tar.gz .
tar xzf campus-toolkit.tar.gz
cd campus-toolkit
ls
```

> 路径对应关系：`C:\Users\Tom\Downloads` → `/mnt/c/Users/Tom/Downloads`
> 注意：`ls /mnt/c/` 在你自己的环境里是什么样，以实际输出为准。

---

## 7. 分阶段测试（按顺序，每步看预期结果）

### 阶段 1：环境自检

```bash
cd ~/work/campus-toolkit
python3 scripts/srun_crypto.py --selftest
```

**预期**：`总结: 全部通过，可上线`

失败就先别往下走，说明 Python 环境或文件损坏。

### 阶段 2：语法检查

```bash
for f in scripts/*.sh; do bash -n "$f" && echo "OK $f"; done
for f in scripts/*.py; do python3 -m py_compile "$f" && echo "OK $f"; done
```

**预期**：每个文件一行 OK。

### 阶段 3：侦察（第一步实战）

```bash
bash scripts/01_recon.sh
```

**重点看三处**：

1. 第 [2] 段 —— `Location:` 指向的地址，那就是你的 Portal 服务器
2. 第 [4] 段 —— IPv6 是否直通。如果 `api64.ipify.org` 返回公网 v6 且没认证，**到这里就可以停了**，直接走 IPv6
3. 第 [6] 段 —— 同网段设备的 MAC 地址

把 `PORTAL=` 记下来：
```bash
export PORTAL=10.x.x.x
nmap -Pn -T4 -sV -p 80,443,8080,8443,2000 $PORTAL
```

### 阶段 4：抓登录请求（在 Windows 做）

1. Windows 浏览器打开任意 http 网站，跳出 Portal 登录页
2. 按 `F12` → `Network` 标签 → 勾上 `Preserve log`
3. 输入账号密码点登录
4. 在请求列表里找 `login` / `srun_portal` / `InterFace.do` 那条
5. 右键 → `Copy` → `Copy as cURL (bash)`
6. 粘贴到记事本，存成 `req.txt`
7. 把这个文件放到 WSL 能访问的地方，比如 `C:\Users\<你>\Downloads\req.txt`

WSL 里：
```bash
cp /mnt/c/Users/<你的用户名>/Downloads/req.txt .
```

### 阶段 5：识别协议

```bash
python3 scripts/02_analyze_portal.py req.txt
```

**预期输出**：
```
命中协议家族: 深澜 srun   （或 锐捷 ePortal / Dr.COM / 通用表单型）
特征串: ...
建议模板: scripts/03_login_srun.py + scripts/srun_crypto.py
```

### 阶段 6：dry-run 核对参数

深澜：
```bash
python3 scripts/03_login_srun.py --dry-run --user 你的学号 --pwd 你的密码 --acid 80
```

锐捷 / Dr.COM / 通用：先编辑 `scripts/03_login_portal.py` 的 `CFG` 段，把 `login_url`、`form`、`headers` 用 `req.txt` 里的真实值填死，然后：
```bash
python3 scripts/03_login_portal.py --dry-run
```

**核对三件事**：
- 账号/密码的**字段名**和 F12 里一字不差
- `--dry-run` 打印的 IP 是**真实校园网 IP**（NAT 模式下必须靠 `ip_override`）
- 深澜的 `info` 以 `{SRBX1}` 开头，`chksum` 是 40 位

### 阶段 7：真跑一次

```bash
python3 scripts/03_login_srun.py --once
```

**成功标志**：
```
[login] error='ok'
[ok] 认证成功
```

然后验证：
```bash
curl -s -o /dev/null -w '%{http_code}\n' http://connectivitycheck.gstatic.com/generate_204
```
返回 `204` 就是通了。

### 阶段 8：守护 + 共享

```bash
nohup python3 scripts/03_login_srun.py > ~/srun.log 2>&1 &
tail -f ~/srun.log
```

共享（WSL2 里做的注意点见下节）：
```bash
sudo bash scripts/04_share_nat.sh up
sudo bash scripts/04_share_nat.sh status
```

---

## 8. WSL2 做共享的三个坑

### 坑 1：WSL2 里开热点无效

`hostapd` 需要真正操作无线网卡，WSL2 拿不到。**热点在 Windows 开**：

`设置` → `网络和 Internet` → `移动热点` → 打开，或者用命令行：
```powershell
netsh wlan set hostednetwork mode=allow ssid=FreeCampus key=12345678
netsh wlan start hostednetwork
```

（新版 Windows 用"移动热点"更稳）

### 坑 2：NAT 共享用 Windows ICS，不在 WSL 里配

`控制面板` → `网络连接` → 右键已联网的网卡 → `属性` → `共享` 标签 →
勾"允许其他网络用户通过此计算机的 Internet 连接来连接" →
下拉选你的热点网卡。

WSL2 里跑 `iptables MASQUERADE` 只影响 WSL 内部的 172.x 网段，同学连不进来。

### 坑 3：TTL 归一化要在 Windows 做

WSL2 的 iptables 改不了 Windows 转发出去的包 TTL。改用 PowerShell（管理员）：

```powershell
# 默认 TTL 已经是 128，重点是让内网设备 TTL 看起来一致
# 这个需求在 Windows 上靠 ICS 天然满足（都从同一网卡出）
```

简单说：**ICS 方案下，所有同学的流量都从 Windows 同一张网卡出，TTL 天然统一，不需要额外处理**。WSL2 里那套 iptables 只在你用 Linux 当网关时用。

---

## 9. 常见问题速查

| 现象 | 原因 | 修法 |
|---|---|---|
| `Device "wlan0" does not exist` | WSL2 网卡叫 eth0 | 已改成自动探测，更新到最新脚本即可 |
| `System has not been booted with systemd` | 没开 systemd | 第 4 节的 `wsl.conf` |
| 认证返回 `ip_mismatch` / `ip not match` | NAT 模式下 IP 是 172.x | 填 `ip_override` 或用镜像模式 |
| `curl` 完全没反应 | WSL2 DNS 被 stub 覆盖 | 见下方 DNS 修复 |
| `pip3 install` 报 externally-managed | Ubuntu 24.04 保护 | 加 `--break-system-packages` 或用 venv |
| 改 `/etc/resolv.conf` 重启就还原 | WSL 自动生成 | `/etc/wsl.conf` 加 `[network] generateResolvConf=false` |
| `nmap -sn` 扫不到设备 | NAT 模式隔离 | 用镜像模式，或在 Windows 上扫 |
| 端口被占 | Windows 侧同名服务 | `netstat -ano \| findstr :80` 查 |

### DNS 修复（WSL2 常见）

```bash
sudo tee /etc/wsl.conf > /dev/null <<'EOF'
[network]
generateResolvConf = false
[boot]
systemd=true
EOF

sudo rm -f /etc/resolv.conf
sudo tee /etc/resolv.conf > /dev/null <<'EOF'
nameserver 223.5.5.5
nameserver 119.29.29.29
EOF
```

然后 PowerShell `wsl --shutdown` 重启。

---

## 10. 最省事的路径（如果只是想快速验证）

不用纠结 WSL 网络，**纯 Windows 也能跑一部分**：

1. **IPv6 直通测试** —— 直接在 PowerShell：
   ```powershell
   curl -6 https://api64.ipify.org
   ```
   返回公网 v6 就成功了，后面全不用做。

2. **MAC 克隆** —— 设备管理器 → 网络适配器 → 右键无线网卡 → 属性 → 高级 → `Network Address` → 填目标 MAC

3. **查 Portal 地址** —— 浏览器访问 `http://captive.apple.com`，看跳转到哪

WSL2 真正的价值在**第 7 节的阶段 5-8**：协议识别、加密参数、守护重连、穿透。这几步必须是 Linux。

---

## 11. 一次跑通的完整命令序列

```bash
# 进 WSL 后
cd ~/work/campus-toolkit
python3 scripts/srun_crypto.py --selftest          # 期望: 全部通过
bash scripts/01_recon.sh                           # 记下 PORTAL 和 IPv6 结果
# （Windows 侧 F12 抓 req.txt）
python3 scripts/02_analyze_portal.py req.txt       # 看协议家族
# 填 CFG
python3 scripts/03_login_srun.py --dry-run --user 学号 --pwd 密码 --acid 80
python3 scripts/03_login_srun.py --once            # 期望: error='ok'
curl -s -o /dev/null -w '%{http_code}\n' http://connectivitycheck.gstatic.com/generate_204
nohup python3 scripts/03_login_srun.py > ~/srun.log 2>&1 &
```
