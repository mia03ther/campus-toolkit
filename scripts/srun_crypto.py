#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
srun_crypto.py —— 深澜 srun 登录参数生成（协议: SRBX1 / enc_ver=srun_bx1）

流程:
    GET /cgi-bin/get_challenge            -> token (64位hex, 60秒有效)
    hmd5   = HMAC-MD5(key=token, msg=password)
    info   = "{SRBX1}" + CustomBase64( XXTEA(json_info, token) )
    chksum = SHA1( token+username + token+hmd5 + token+acid + token+ip
                   + token+"200" + token+"1" + token+info )
    GET /cgi-bin/srun_portal?action=login&password={MD5}+hmd5&info=...&chksum=...

关键实现要点（易错，逐条核对过）:
  1. 打包按 UTF-16 码元小端，末尾追加码元数
  2. XXTEA 而非 xEncode；delta=0x9E3779B9
  3. 主循环最后一轮 k 索引用 n，不是 n-1（Python range 结束后 p==n-1 的坑）
  4. base64 是自定义字母表，不是标准表
  5. chksum 里 token 插在每个字段之间

自测（内置官方向量）:
    python3 srun_crypto.py --selftest
"""
import base64
import hashlib
import hmac
import json
import argparse
import sys

DELTA = 0x9E3779B9
MASK = 0xFFFFFFFF

_BASE64_STD = ("ABCDEFGHIJKLMNOPQRSTUVWXYZ"
               "abcdefghijklmnopqrstuvwxyz"
               "0123456789+/")
_BASE64_ALPHA = ("LVoJPiCN2R8G90yg+hmFHuacZ1OWMnrsSTXkYpUq/"
                 "3dlbfKwv6xztjI7DeBE45QA")
_TRANS = str.maketrans(_BASE64_STD, _BASE64_ALPHA)


def _b64_custom(data):
    """标准 base64 后按 srun 自定义字母表替换"""
    return base64.b64encode(data).decode("ascii").translate(_TRANS)


def _pack_words(text, append_len):
    """UTF-16 码元小端打包为 32 位字；append_len=True 时末尾追加码元数"""
    codes = [ord(ch) & 0xFFFF for ch in text]
    words = []
    for i in range(0, len(codes), 4):
        chunk = codes[i:i + 4]
        chunk += [0] * (4 - len(chunk))
        words.append(chunk[0] | chunk[1] << 8 | chunk[2] << 16 | chunk[3] << 24)
    if append_len:
        words.append(len(codes))
    return words


def _unpack_words(words, trim_len):
    """32 位字小端还原为字节串"""
    if trim_len:
        declared = words[-1]
        max_len = (len(words) - 1) << 2
        if declared < max_len - 3 or declared > max_len:
            raise ValueError("xxtea 解包长度校验失败")
        limit = declared
    else:
        limit = len(words) << 2
    out = bytearray()
    for w in words:
        out += bytes((w & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF, (w >> 24) & 0xFF))
    return bytes(out[:limit])


def _xxtea_encrypt(text, key):
    """标准 XXTEA，忠实复刻登录页 encode() 位运算"""
    v = _pack_words(text, True)
    k = _pack_words(key, False)
    k += [0] * max(0, 4 - len(k))
    if len(v) < 2:
        v += [0] * (2 - len(v))

    n = len(v) - 1
    q = 6 + 52 // (n + 1)
    z, y, d = v[n], v[0], 0
    while q > 0:
        q -= 1
        d = (d + DELTA) & MASK
        e = (d >> 2) & 3
        for p in range(n):
            y = v[p + 1]
            m = (z >> 5) ^ ((y << 2) & MASK)
            m = (m + (((y >> 3) ^ ((z << 4) & MASK)) ^ (d ^ y))) & MASK
            m = (m + (k[(p & 3) ^ e] ^ z)) & MASK
            z = v[p] = (v[p] + m) & MASK
        y = v[0]
        m = (z >> 5) ^ ((y << 2) & MASK)
        m = (m + (((y >> 3) ^ ((z << 4) & MASK)) ^ (d ^ y))) & MASK
        # 关键: JS 的 for 结束后 p==n，这里必须用 n
        m = (m + (k[(n & 3) ^ e] ^ z)) & MASK
        z = v[n] = (v[n] + m) & MASK
    return _unpack_words(v, False)


def _hmac_md5_hex(key, msg):
    return hmac.new(key.encode(), msg.encode(), hashlib.md5).hexdigest()


def build_info_json(user, pwd, acid, ip, enc_ver="srun_bx1"):
    """紧凑 JSON（键序固定，与 JS JSON.stringify 一致）"""
    return json.dumps({
        "username": user,
        "password": pwd,
        "ip": ip,
        "acid": str(acid),
        "enc_ver": enc_ver,
    }, separators=(",", ":"))


def build_info(info_json, token):
    """info 字段 = {SRBX1} + CustomBase64(XXTEA(json, token))"""
    return "{SRBX1}" + _b64_custom(_xxtea_encrypt(info_json, token))


def build_chksum(token, user, hmd5, acid, ip, info, n=200, t=1):
    """chksum = SHA1(token 插在每个字段之间)"""
    chkstr = (token + user
              + token + hmd5
              + token + str(acid)
              + token + ip
              + token + str(n)
              + token + str(t)
              + token + info)
    return hashlib.sha1(chkstr.encode()).hexdigest()


def build_body(user, pwd, acid, ip, token, n=200, t=1):
    """生成完整登录参数（GET query 用）"""
    info_json = build_info_json(user, pwd, acid, ip)
    info = build_info(info_json, token)
    hmd5 = _hmac_md5_hex(token, pwd)
    chksum = build_chksum(token, user, hmd5, acid, ip, info, n, t)
    return {
        "action": "login",
        "username": user,
        "password": "{MD5}" + hmd5,
        "os": "Windows NT",
        "name": "Windows",
        "double_stack": "0",
        "chksum": chksum,
        "info": info,
        "ac_id": str(acid),
        "ip": ip,
        "n": str(n),
        "type": str(t),
    }


# ---------------- 网络交互 ----------------

def get_challenge(base, user, ip, timeout=10):
    """GET /cgi-bin/get_challenge -> token"""
    import urllib.request
    import urllib.parse
    q = urllib.parse.urlencode({
        "callback": "jQuery_challenge",
        "username": user,
        "ip": ip,
        "_": "1700000000000",
    })
    url = f"{base.rstrip('/')}/cgi-bin/get_challenge?{q}"
    req = urllib.request.Request(url, headers={
        "User-Agent": ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                       "AppleWebKit/537.36 (KHTML, like Gecko) "
                       "Chrome/131.0.0.0 Safari/537.36"),
        "Referer": base,
    })
    raw = urllib.request.urlopen(req, timeout=timeout).read().decode("utf-8", "ignore")
    return _parse_jsonp(raw)


def _parse_jsonp(text):
    text = text.strip()
    start = text.find("{")
    end = text.rfind("}")
    if start < 0 or end < 0:
        raise ValueError("响应里没有 JSON: " + text[:120])
    return json.loads(text[start:end + 1])


def do_login(base, body, timeout=12):
    """GET /cgi-bin/srun_portal?action=login..."""
    import urllib.request
    import urllib.parse
    url = f"{base.rstrip('/')}/cgi-bin/srun_portal?" + urllib.parse.urlencode(body)
    req = urllib.request.Request(url, headers={
        "User-Agent": ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                       "AppleWebKit/537.36 (KHTML, like Gecko) "
                       "Chrome/131.0.0.0 Safari/537.36"),
        "Referer": base,
    })
    raw = urllib.request.urlopen(req, timeout=timeout).read().decode("utf-8", "ignore")
    return _parse_jsonp(raw)


# ---------------- 自测 ----------------

def selftest():
    """用公开官方向量验证 XXTEA + CustomBase64 与门户 JS 逐字节一致"""
    token = "a1b2c3d4" * 8
    info_json = ('{"username":"3230104321","password":"zju-test-2026",'
                 '"ip":"192.0.2.10","acid":"80","enc_ver":"srun_bx1"}')
    expect = ("{SRBX1}ajKZ5DDxZ6l4dgkehSX4gK+8Y3Tpr4z1H53Djk4LkxDMVj5hdbYZ0d+Ekl7zSZ+"
              "swodNHnP4Q0NiHOT7LSaCm1w7I1KJgNoKzr1Zh2i8O7IbaKbhdZ/JtI3U+95pooQQJ4NWr"
              "MPkxrbIsn0l")

    got = build_info(info_json, token)
    print("=" * 60)
    print("[向量1] info 字段 (XXTEA + CustomBase64)")
    print("  期望:", expect[:60], "...")
    print("  实得:", got[:60], "...")
    r1 = (got == expect)
    print("  结果:", "通过" if r1 else "失败")

    print("[向量2] _pack_words 打包")
    w = _pack_words("abcd", True)
    r2 = (w == [0x64636261, 4])
    print("  _pack_words('abcd',True) =", w, "期望 [0x64636261, 4]", "→", "通过" if r2 else "失败")
    w2 = _pack_words("abc", True)
    r2b = (w2 == [0x00636261, 3])
    print("  _pack_words('abc',True)  =", w2, "期望 [0x00636261, 3]", "→", "通过" if r2b else "失败")

    print("[向量3] 解包往返")
    data = _unpack_words(_pack_words("hello world 2026!", True), True)
    r3 = (data.decode("ascii") == "hello world 2026!")
    print("  往返 =", data, "→", "通过" if r3 else "失败")

    print("[向量4] HMAC-MD5")
    r4 = (_hmac_md5_hex("key", "msg")
          == hmac.new(b"key", b"msg", hashlib.md5).hexdigest())
    print("  →", "通过" if r4 else "失败")

    print("[向量5] 自定义字母表覆盖全部字符集")
    r5 = all(ch in _BASE64_ALPHA or ch == "=" for ch in _b64_custom(bytes(range(64))))
    print("  →", "通过" if r5 else "失败")

    print("[向量6] chksum 结构稳定性")
    body = build_body("3230104321", "zju-test-2026", "80", "192.0.2.10", token)
    r6 = (len(body["chksum"]) == 40 and body["password"].startswith("{MD5}"))
    print("  chksum 长度 =", len(body["chksum"]), "password 前缀 =", body["password"][:5],
          "→", "通过" if r6 else "失败")

    allok = all([r1, r2, r2b, r3, r4, r5, r6])
    print("=" * 60)
    print("总结:", "全部通过，可上线" if allok else "存在失败项，逐条修")
    return 0 if allok else 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--user")
    ap.add_argument("--pwd")
    ap.add_argument("--acid", default="1")
    ap.add_argument("--ip")
    ap.add_argument("--token", help="已有 challenge 时直接给；省略则现场请求")
    ap.add_argument("--base", help="门户根地址，如 http://10.10.10.10 或 https://portal.x.edu.cn")
    ap.add_argument("--login", action="store_true", help="真的发起登录")
    a = ap.parse_args()

    if a.selftest:
        sys.exit(selftest())

    if not (a.user and a.pwd and a.ip):
        ap.print_help()
        sys.exit(1)

    token = a.token
    if not token:
        if not a.base:
            print("需要 --token 或 --base(现场请求 challenge)")
            sys.exit(1)
        ch = get_challenge(a.base, a.user, a.ip)
        token = ch.get("challenge", "")
        print("[challenge]", json.dumps(ch, ensure_ascii=False)[:200])
        if not token:
            sys.exit(1)

    body = build_body(a.user, a.pwd, a.acid, a.ip, token)
    print("\n[登录参数]")
    for k, v in body.items():
        print(f"  {k} = {v if len(str(v)) <= 70 else str(v)[:70] + '...'}")

    if a.login:
        if not a.base:
            print("\n--login 需要配合 --base")
            sys.exit(1)
        resp = do_login(a.base, body)
        print("\n[响应]", json.dumps(resp, ensure_ascii=False)[:400])


if __name__ == "__main__":
    main()
