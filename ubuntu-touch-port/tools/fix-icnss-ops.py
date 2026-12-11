#!/usr/bin/env python3
"""给 4.14.83 内核的 struct icnss_driver_ops 补上 idle_shutdown/idle_restart。

qcacld-3.0（移植自 4.14.117 树）会给这两个成员赋值，而 4.14.83 的 icnss 头文件没有。
在结构尾部追加两个指针即可；内核 icnss 实现不引用它们。
"""
import sys

tree = sys.argv[1] if len(sys.argv) > 1 else "."
p = tree + "/include/soc/qcom/icnss.h"
s = open(p).read()

i = s.index("struct icnss_driver_ops {")
j = s.index("\n};", i)
blk = s[i:j]

if "idle_restart" in blk:
    print("already patched")
    sys.exit(0)

anchor = "\tint (*uevent)(struct device *dev, struct icnss_uevent_data *uevent);"
if anchor not in blk:
    raise SystemExit("anchor not found in icnss_driver_ops block")

blk2 = blk.replace(
    anchor,
    anchor
    + "\n\tint (*idle_shutdown)(struct device *dev);"
    + "\n\tint (*idle_restart)(struct device *dev);",
    1,
)
open(p, "w").write(s[:i] + blk2 + s[j:])
print("patched:", p)
