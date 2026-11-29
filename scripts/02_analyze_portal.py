#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
02_analyze_portal.py —— 从抓到的登录请求自动判定 Portal 协议家族

用法:
    # 方式A: 把浏览器 F12 里复制出来的 cURL (Copy as cURL) 存成 req.txt
    python3 02_analyze_portal.py req.txt

    # 方式B: 直接给 URL
    python3 02_analyze_portal.py --url "http://10.10.10.10/eportal/InterFace.do?method=login"

输出: 协议家族 + 该用哪份 payload 模板 + 关键参数清单
"""
import sys
import re
import json
import argparse

FAMILIES = {
    "srun": {
        "sig": ["srun_portal", "cgi-bin/srun_portal", "ac_id", "get_challenge",
                "srun", "srbx1", "srun_bx1"],
        "name": "深澜 srun",
        "note": ("新版 SRBX1: XXTEA+自定义base64+HMAC-MD5链；"
                 "老版 SRUN2: xEncode+md5。两者不可混用"),
        "template": "scripts/03_login_srun.py + scripts/srun_crypto.py",
    },
    "ruijie": {
        "sig": ["eportal/interFace.do", "method=login", "wlanuserip", "querystring", "t=wireless"],
        "name": "锐捷 ePortal",
        "note": "userId 常为 {账号}{@运营商后缀}；queryString 要原样带上",
        "template": "scripts/03_login_portal.py (锐捷 ePortal 参数)",
    },
    "h3c": {
        "sig": ["portal.cgi", "wlanacname", "ssid=", "nasip", "portal/"],
        "name": "H3C / 华为 Portal",
        "note": "HTTP 层是 Web Portal，AAA 可能走 UDP 2000 Portal 协议",
        "template": "scripts/03_login_portal.py (H3C / 华为 Portal 参数)",
    },
    "drcom": {
        "sig": ["drcom", "dr1003", "drcom/login", "0be9f223b7a2d5b6"],
        "name": "Dr.COM",
        "note": "dr1003 接口；upass 前缀 0=明文 / 1=md5",
        "template": "scripts/03_login_portal.py (Dr.COM 参数)",
    },
    "generic": {
        "sig": ["username", "password", "login", "submit"],
        "name": "通用表单型",
        "note": "无专用加密，直接 POST 即可",
        "template": "scripts/03_login_portal.py (通用骨架)",
    },
}


def load_text(path):
    with open(path, "rb") as f:
        return f.read().decode("utf-8", "ignore")


def classify(text):
    low = text.lower()
    best, score, detail = None, 0, []
    for key, fam in FAMILIES.items():
        hit = [s for s in fam["sig"] if s.lower() in low]
        if hit and len(hit) > score:
            best, score, detail = key, len(hit), hit
    return best, detail


def extract_params(text):
    params = {}
    for m in re.finditer(r"[\?&]([A-Za-z_][A-Za-z0-9_\-]*)=([^&'\s\\]*)", text):
        params.setdefault(m.group(1), m.group(2))
    for m in re.finditer(r"(?:--data(?:-raw|-binary)?|-d)\s+['\"]([^'\"]+)['\"]", text):
        for kv in m.group(1).split("&"):
            if "=" in kv:
                k, v = kv.split("=", 1)
                params.setdefault(k, v)
    # cURL 的 -H 'Name: value' 写法
    for m in re.finditer(r"-H\s+['\"]([A-Za-z0-9_\-]+):\s*([^'\"]*)['\"]", text):
        params.setdefault("__hdr_" + m.group(1), m.group(2).strip())
    # 裸 header 行写法
    for m in re.finditer(r"^\s*([A-Za-z0-9_\-]+):\s*(.+)$", text, re.M):
        if "cookie" in m.group(1).lower() or "referer" in m.group(1).lower():
            params.setdefault("__hdr_" + m.group(1), m.group(2).strip())
    return params


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("file", nargs="?")
    ap.add_argument("--url")
    a = ap.parse_args()
    text = a.url if a.url else (load_text(a.file) if a.file else "")
    if not text:
        print("请提供 req.txt 或 --url")
        sys.exit(1)

    fam, hits = classify(text)
    print("=" * 62)
    if fam:
        print("命中协议家族:", FAMILIES[fam]["name"])
        print("特征串:", ", ".join(hits))
        print("说明:", FAMILIES[fam]["note"])
        print("建议模板:", FAMILIES[fam]["template"])
    else:
        print("协议家族: 未识别，走通用表单模板 scripts/03_login_portal.py")
    print("=" * 62)

    params = extract_params(text)
    print("提取到的参数字典:")
    print(json.dumps(params, indent=2, ensure_ascii=False))

    user_keys = {"user", "username", "userid", "uid", "account", "name", "ddddd"}
    print("\n候选账号字段:", [k for k in params if k.lower() in user_keys])
    print("候选密码字段:", [k for k in params if "pass" in k.lower() or "pwd" in k.lower()])
    print("候选会话字段:", [k for k in params if "cookie" in k.lower() or "token" in k.lower()
                            or k.startswith("__hdr_")])
    print("\n下一步: 把参数字典填进 scripts/03_login_portal.py 的 CFG 段，")
    print("        先 --dry-run 核对请求体，再真跑。")


if __name__ == "__main__":
    main()
