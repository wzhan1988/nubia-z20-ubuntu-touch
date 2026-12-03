#!/usr/bin/env python3
"""
NX627J K20 = K19 + 一个更早的打点 M0。

K19 已经能在 exec /init 之前把「内核活着但写盘不通」变成 900e 自证，
07:32 刷入后 15 分钟既没有 NXK 日志也没有 900e，剩下两种互斥解释：

  A) 内核卡在 do_basic_setup() 的某个 initcall 里，根本没到 K19 的 M1/M3；
  B) 内核压根没执行到 kernel_init_freeable()。

本补丁在 kernel_init_freeable() 函数体最开始（do_basic_setup 之前）写一张
M0 快照，5 秒预算。于是下一轮结果是单解的：

  · cache 有 M0、无 M1  => 卡在 initcalls 里（M0 已证明 UFS/写盘通道可用）
  · cache 无 M0、掉 900e => 走了 K19 的 blind panic，写盘通道不通
  · cache 无 M0、无 900e => 内核没到 kernel_init_freeable()（ABL/解压阶段）

用法：先跑 patch-kernel-k19.py，再跑本脚本。
"""
import sys

PATH = sys.argv[1] if len(sys.argv) > 1 else \
    "/home/user.guest/utwork/downloads/kernel-nx627j/init/main.c"
s = open(PATH).read()

if "NXK M0" in s:
    print("already patched")
    sys.exit(0)
if "NXK_BASE" not in s:
    print("FAIL: 请先运行 patch-kernel-k19.py（main.c 里没有 NXK_BASE）")
    sys.exit(1)

anchor = "static noinline void __init kernel_init_freeable(void)\n{\n"
n = s.count(anchor)
if n != 1:
    print("FAIL: kernel_init_freeable 锚点命中 %d 次（需 1）" % n)
    sys.exit(1)

s = s.replace(
    anchor,
    anchor +
    "\t/* NXK M0: earliest marker, before any initcall can hang. */\n"
    "\tnxk_dump(\"M0 entry\", 5000);\n",
    1,
)
# 让 already-patched 判断可靠（注释里有 NXK M0，同时保留可读标签）
s = s.replace("/* NXK M0: earliest marker", "/* NXK M0 (K20): earliest marker", 1)

open(PATH, "w").write(s)
print("patched %s: M0 entry before do_basic_setup()" % PATH)
print("  M0 marks:", s.count('"M0 entry"'))
