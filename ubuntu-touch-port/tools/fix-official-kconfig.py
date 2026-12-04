#!/usr/bin/env python3
"""修复努比亚官方内核树 drivers/nubia/touch/Kconfig 的 Kconfig 递归依赖 bug。

官方树里外层 touch/Kconfig 对每个触摸屏符号做了两次定义：
    config TOUCHSCREEN_X          <- 定义 #1
    ...
    if TOUCHSCREEN_X
    source ".../X/Kconfig"        <- 子文件里又 menuconfig TOUCHSCREEN_X（定义 #2）
    endif
Kconfig 把 #1/#2 合并成同一 symbol，且它出现在 `if TOUCHSCREEN_X` 内部，
形成 `symbol TOUCHSCREEN_X depends on TOUCHSCREEN_X` 自依赖，make defconfig 直接失败：
    drivers/nubia/touch/<x>/Kconfig:4:error: recursive dependency detected!

修复：删掉外层重复的 config 块 + if/endif 包裹，只保留 source 行，
符号唯一由子 Kconfig 的 menuconfig 定义。幂等，可重复执行。

用法: python3 fix-official-kconfig.py <内核树根目录>
"""
import os
import sys

BLOCKS = {
    "TOUCHSCREEN_SYNAPTICS_DSX": "drivers/nubia/touch/synaptics_dsx/Kconfig",
    "TOUCHSCREEN_NUBIA_SYNAPTICS_DSX": "drivers/nubia/touch/nubia_synaptics_dsx/Kconfig",
    "TOUCHSCREEN_GOODIX_GTX8": "drivers/nubia/touch/goodix_touch/Kconfig",
}

if len(sys.argv) != 2:
    sys.exit("usage: fix-official-kconfig.py <kernel-tree>")
kroot = sys.argv[1]
f = os.path.join(kroot, "drivers/nubia/touch/Kconfig")
if not os.path.isfile(f):
    sys.exit("not found: " + f)

with open(f, encoding="utf-8", errors="surrogateescape") as fh:
    s = fh.read()

changed = 0
for sym, src in BLOCKS.items():
    needle = 'source "%s"' % src
    idx = s.find(needle)
    if idx < 0:
        print("SKIP source not found: " + sym)
        continue
    line_start = s.rfind("\n", 0, idx) + 1
    before = s[:line_start].rstrip("\n")
    prev_line = before.split("\n")[-1].strip() if before.strip() else ""
    if prev_line != "if " + sym:
        print("SKIP (already fixed or unexpected) %s prev=%r" % (sym, prev_line))
        continue
    cfg_idx = before.rfind("config " + sym)
    if cfg_idx < 0:
        sys.exit("FAIL config start not found: " + sym)
    end_idx = s.find("endif", idx)
    if end_idx < 0:
        sys.exit("FAIL endif not found: " + sym)
    end_line_end = s.find("\n", end_idx) + 1
    source_line = s[line_start:s.find("\n", idx) + 1]
    s = s[:cfg_idx] + source_line + s[end_line_end:]
    changed += 1
    print("FIXED " + sym)

with open(f, "w", encoding="utf-8", errors="surrogateescape") as fh:
    fh.write(s)
print("DONE changed=%d" % changed)
