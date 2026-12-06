#!/usr/bin/env python3
"""发布前把历史里的个人信息替换掉（git filter-branch 的 tree/msg 过滤器）。

    git filter-branch -f \\
        --tree-filter "$PWD/scripts/redact-history.py tree" \\
        --msg-filter  "$PWD/scripts/redact-history.py msg" \\
        -- --branches

为什么要有这个文件：脱敏是**改历史**，必须可复现、可 review。

**表里的字符串故意用 `_j()` 拼出来**：这个脚本自己会被 tree-filter 扫一遍，
如果直接写字面量，第一次跑完就变成 `(b"假值", b"假值")` —— 既看不出原来替换了
什么，也没法再跑。拼出来的字符串不构成连续字节，所以不会被自己改掉。

替换表只做精确字节替换，不用正则 —— 正则改历史太容易误伤正文。
加新条目时把「真实值 -> 替换值」和出处一起写清楚。
"""
import os
import sys


def _j(*parts):
    """把片断拼成 bytes，让完整字面量不出现在文件里（防自改）。"""
    return b"".join(p.encode() if isinstance(p, str) else p for p in parts)


REPL = [
    # ---- SIM 标识（AT+CIMI / ICCID 输出，出自 docs/ 里的逐轮记录）----
    (_j("46001", "3916316061"), _j("46000", "0000000000")),
    (_j("89860124", "801207208102"), _j("89860000", "000000000000")),
    (_j("46002", "6124227157"), _j("46000", "0000000000")),
    # ---- 端到端短信时延测试里用的真实号码 ----
    (_j("19533", "778387"), _j("13800", "138000")),
    # 同一个号码在 DELIVER PDU 里的 BCD 编码（11 位 + F 填充）
    (_j("913573", "8783F7"), _j("310810", "8300F0")),
    # ---- 真实网卡 MAC（mhi_hwip0 重新 format 前后各一个）----
    (_j("66:93:12", ":ad:f9:27"), _j("02:00:00", ":00:00:01")),
    (_j("a2:94:8a", ":66:c6:55"), _j("02:00:00", ":00:00:01")),
    (_j("02:c3:7c", ":cb:4c:bb"), _j("02:00:00", ":00:00:02")),
    # ---- WiFi / 蓝牙真实地址 ----
    # 芯片 MAC 与它在 DT 里的两种写法（大端属性、小端反转）。
    # 换成 02:00:00:00:00:01 后，两条记录里的「反转」关系依然成立：
    #   属性 [02 00 00 00 00 01] -> 小端 [01 00 00 00 00 02] -> 蓝牙地址 01:00:00:00:00:02
    (_j("9c:28", "..."), _j("02:00", "...")),
    (_j("[9c 28 f7", " 9b c1 92]"), _j("[02 00 00", " 00 00 01]")),
    (_j("[92 c1 9b", " f7 28 9c]"), _j("[01 00 00", " 00 00 02]")),
    # NetworkManager 建 profile 时钉下的过期随机 MAC（文档里当作「错值」举例，
    # 但同时暴露了设备当时在用的真实地址）。只换 OUI，后三字节保持不同，
    # 文档中「一个个不同的钉值越积越多」的意思不变。
    (_j("00:03:7F:12:", "34:56"), _j("02:00:00:12:", "34:56")),
    (_j("00:03:7f:12:", "34:56"), _j("02:00:00:12:", "34:56")),
    (_j("00:03:7F:12:", "69:69"), _j("02:00:00:12:", "69:69")),
    (_j("00:03:7F:12:", "9C:9C"), _j("02:00:00:12:", "9C:9C")),
    (_j("00:03:7F:12:", "ED:ED"), _j("02:00:00:12:", "ED:ED")),
    (_j("00:03:7F:12:", "E8:E8"), _j("02:00:00:12:", "E8:E8")),
    (_j("00:03:7F:12:", "4C:4C"), _j("02:00:00:12:", "4C:4C")),
    (_j("00:03:7F:12:", "81:81"), _j("02:00:00:12:", "81:81")),
    (_j("00:03:7f", "..."), _j("02:00", "...")),
]


def redact(data):
    for old, rep in REPL:
        data = data.replace(old, rep)
    return data


def tree_filter():
    changed = 0
    for root, dirs, files in os.walk("."):
        if ".git" in dirs:
            dirs.remove(".git")
        for name in files:
            path = os.path.join(root, name)
            try:
                with open(path, "rb") as f:
                    data = f.read()
            except OSError:
                continue
            new = redact(data)
            if new != data:
                with open(path, "wb") as f:
                    f.write(new)
                changed += 1
    if changed:
        print("redacted %d file(s)" % changed, file=sys.stderr)


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "tree"
    if mode == "msg":
        sys.stdout.buffer.write(redact(sys.stdin.buffer.read()))
    else:
        tree_filter()
    return 0


if __name__ == "__main__":
    sys.exit(main())
