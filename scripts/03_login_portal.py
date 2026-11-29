#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
03_login_portal.py —— 通用 Campus Portal 自动登录守护

改 CFG 段就能适配锐捷 / Dr.COM / 通用表单 / 深澜（深澜请用 03_login_srun.py）

用法:
    python3 03_login_portal.py --dry-run     # 只打印将要发送的请求，不真跑
    python3 03_login_portal.py               # 起守护，掉线自动重连
    python3 03_login_portal.py --once        # 只登一次
"""
import argparse
import sys
import time
from urllib.parse import urlencode

try:
    import requests
except ImportError:
    print("缺 requests: pip install requests")
    sys.exit(1)

# ============ 改这里 ============
CFG = {
    # 认证接口（从 F12 的 Copy as cURL 里抄）
    "login_url": "http://10.10.10.10/eportal/InterFace.do?method=login",
    # 在线探针：返回 204 或 200 且无 Location 视为已认证
    "check_url": "http://connectivitycheck.gstatic.com/generate_204",
    "method": "POST",
    "form": {
        "userId": "你的账号",
        "password": "你的密码",
        "service": "",
        "queryString": "",
        "operatorPwd": "",
        "operatorUserId": "",
        "validcode": "",
        "passwordEncrypt": "false",
    },
    "headers": {
        "User-Agent": ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                       "AppleWebKit/537.36 (KHTML, like Gecko) "
                       "Chrome/131.0.0.0 Safari/537.36"),
        "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
        "Referer": "http://10.10.10.10/eportal/index.jsp",
    },
    # 成功判定关键字（小写包含匹配）
    "success_keys": ["success", "成功", "result\":\"success", "logon"],
    # 心跳间隔秒
    "interval": 45,
    "retry": 3,
}
# ================================

S = requests.Session()
S.headers.update(CFG["headers"])


def online(timeout=6):
    """探针判定是否已认证在线"""
    try:
        r = S.get(CFG["check_url"], timeout=timeout, allow_redirects=False)
        if r.status_code in (200, 204) and "location" not in {k.lower() for k in r.headers}:
            return True
        return False
    except requests.RequestException:
        return False


def do_login():
    data = dict(CFG["form"])
    url = CFG["login_url"]
    for attempt in range(1, CFG["retry"] + 1):
        try:
            if CFG["method"].upper() == "POST":
                r = S.post(url, data=data, timeout=12)
            else:
                joiner = "&" if "?" in url else "?"
                r = S.get(url + joiner + urlencode(data), timeout=12)
            body = r.text[:300].replace("\n", " ")
            print(f"[login] #{attempt} HTTP {r.status_code} -> {body}")
            low = r.text.lower()
            if any(k in low for k in CFG["success_keys"]):
                print("[login] 判定成功")
                return True
        except requests.RequestException as e:
            print(f"[login] #{attempt} 网络异常: {e}")
        time.sleep(2)
    print("[login] 本轮全部尝试结束，仍视为失败")
    return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--once", action="store_true")
    ap.add_argument("--interval", type=int, default=CFG["interval"])
    a = ap.parse_args()

    if a.dry_run:
        print("目标接口:", CFG["login_url"])
        print("请求方法:", CFG["method"])
        print("请求头:")
        for k, v in CFG["headers"].items():
            print(f"  {k}: {v}")
        print("请求体:")
        print("  " + urlencode(CFG["form"]))
        print("\n核对要点: 账号/密码字段名与 F12 里完全一致；queryString 原样带；")
        print("          若 passwordEncrypt=true，密码要先加密再填。")
        return

    print(f"[*] 启动守护，心跳 {a.interval}s")
    while True:
        if online():
            print("[ok] 在线")
        else:
            print("[!] 掉线，触发重登")
            do_login()
        if a.once:
            return
        time.sleep(a.interval)


if __name__ == "__main__":
    main()
