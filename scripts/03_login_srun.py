#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
03_login_srun.py —— 深澜 srun 自动登录守护（SRBX1 / srun_bx1 协议）

流程: get_challenge -> 本地加密 -> srun_portal 登录 -> 周期查在线
依赖同目录 srun_crypto.py

用法:
    python3 03_login_srun.py --dry-run      # 只算参数不发请求
    python3 03_login_srun.py --once         # 登一次
    python3 03_login_srun.py                # 常驻守护
"""
import argparse
import os
import subprocess
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from srun_crypto import (get_challenge, do_login, build_body,
                         build_info_json, build_info, _hmac_md5_hex)

CFG = {
    # 门户根地址。HTTPS 更常见，HTTP 也会自动跳
    "base": "https://portal.example.edu.cn",
    # 登录页里 CONFIG.ip 或 URL 上的 ip 参数；留空则自动取网卡地址
    "ip_override": "",
    "user": "你的学号",
    "pwd": "你的密码",
    "acid": "1",            # 登录页 URL 的 ac_id，常见 1 / 80
    "iface": "",            # 留空=自动探测默认路由网卡（WSL2 为 eth0，真机 wlan0/eth0）
    "interval": 45,         # 在线检查间隔秒
    "online_check": False,  # True 时用 rad_user_info 判断，更准但要额外参数
}

UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
      "AppleWebKit/537.36 (KHTML, like Gecko) "
      "Chrome/131.0.0.0 Safari/537.36")


def detect_iface():
    """自动探测默认路由所在网卡；WSL2 里通常是 eth0，真机是 wlan0/eth0"""
    try:
        out = subprocess.check_output(["ip", "-4", "route", "show", "default"],
                                      text=True, timeout=5)
        m = re.search(r"default via \S+ dev (\S+)", out)
        if m:
            return m.group(1)
    except Exception:
        pass
    return "eth0"


def local_ip(iface=None):
    iface = iface or CFG.get("iface") or detect_iface()
    try:
        out = subprocess.check_output(["ip", "-4", "addr", "show", iface],
                                      text=True, timeout=5)
        m = re.search(r"inet (\d+\.\d+\.\d+\.\d+)", out)
        return m.group(1) if m else "127.0.0.1"
    except Exception:
        return "127.0.0.1"


def online_probe():
    """通用探针：204 且无 Location = 已认证"""
    import urllib.request
    try:
        req = urllib.request.Request(
            "http://connectivitycheck.gstatic.com/generate_204",
            headers={"User-Agent": UA})
        r = urllib.request.urlopen(req, timeout=6)
        return r.status == 204 and r.geturl().find("generate_204") >= 0
    except Exception:
        return False


def login_once():
    ip = CFG["ip_override"] or local_ip(CFG["iface"])
    print(f"[*] 取 challenge  ip={ip} user={CFG['user']}")
    try:
        ch = get_challenge(CFG["base"], CFG["user"], ip)
    except Exception as e:
        print(f"[!] challenge 失败: {e}")
        return False

    token = ch.get("challenge", "")
    if not token:
        print(f"[!] 响应里没有 challenge: {ch}")
        return False
    print(f"[*] token = {token[:16]}...  有效期 {ch.get('expire', '?')}s")

    body = build_body(CFG["user"], CFG["pwd"], CFG["acid"], ip, token)
    try:
        resp = do_login(CFG["base"], body)
    except Exception as e:
        print(f"[!] 登录请求异常: {e}")
        return False

    err = str(resp.get("error", ""))
    print(f"[login] error={err!r}  resp={str(resp)[:200]}")
    if err == "ok":
        print("[ok] 认证成功")
        return True
    if "ip_already_online" in str(resp):
        print("[ok] 本机已在线（幂等）")
        return True
    print("[!] 认证未通过，看 resp 里的 error_msg")
    return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--once", action="store_true")
    ap.add_argument("--base")
    ap.add_argument("--user")
    ap.add_argument("--pwd")
    ap.add_argument("--acid")
    a = ap.parse_args()

    if a.base:
        CFG["base"] = a.base
    if a.user:
        CFG["user"] = a.user
    if a.pwd:
        CFG["pwd"] = a.pwd
    if a.acid:
        CFG["acid"] = a.acid

    if a.dry_run:
        ip = CFG["ip_override"] or local_ip(CFG["iface"])
        token = "a1b2c3d4" * 8   # 用固定假 token 看结构
        body = build_body(CFG["user"], CFG["pwd"], CFG["acid"], ip, token)
        print("门户:", CFG["base"])
        print("本机IP:", ip)
        print("ac_id:", CFG["acid"])
        print("\n[参数结构]")
        for k, v in body.items():
            s = str(v)
            print(f"  {k} = {s if len(s) <= 80 else s[:80] + '...(共%d字符)' % len(s)}")
        print("\n注: 真实 token 由 get_challenge 现场获取，每次不同。")
        return

    print(f"[*] srun 守护启动，间隔 {CFG['interval']}s")
    while True:
        if online_probe():
            print("[ok] 在线")
        else:
            print("[!] 掉线，重登")
            login_once()
        if a.once:
            return
        time.sleep(CFG["interval"])


if __name__ == "__main__":
    main()
