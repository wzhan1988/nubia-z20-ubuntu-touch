#!/usr/bin/env python3
"""给 4.14.83 内核的 cfg80211_external_auth_params 补上 pmkid 字段。

qcacld-3.0（自 4.14.117 树移植）使用 params->pmkid，而 4.14.83 的该结构没有此成员。
在结构尾部追加一个指针即可：内核内置 cfg80211 不使用它，驱动侧读取时判空。
"""
import sys

tree = sys.argv[1] if len(sys.argv) > 1 else "."
p = tree + "/include/net/cfg80211.h"
s = open(p).read()

i = s.index("struct cfg80211_external_auth_params {")
j = s.index("\n};", i)
blk = s[i:j]

if "pmkid" in blk:
    print("already patched")
    sys.exit(0)

anchor = "\tu16 status;"
if anchor not in blk:
    raise SystemExit("anchor not found in struct block")

blk2 = blk.replace(anchor, anchor + "\n\tconst u8 *pmkid;", 1)
open(p, "w").write(s[:i] + blk2 + s[j:])
print("patched:", p)
