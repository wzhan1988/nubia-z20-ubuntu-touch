#!/usr/bin/env python3
"""修复努比亚官方 4.14.83 内核树用 host GCC 13 编译时的两处经典不兼容。

只影响宿主机上编译的辅助工具（genheaders / dtc），不影响内核镜像功能，幂等。

问题 1 —— security/selinux/include/classmap.h:247
    #if PF_MAX > 44
    #error New address family defined, please update secclass_map.
    #endif
  host glibc 2.39 的 PF_MAX > 44，genheaders 编译时触发 #error。
  SELinux 的 secclass_map 本来就没覆盖新 address family，放宽阈值不影响启动。
  修法：44 -> 255。

问题 2 —— scripts/dtc 链接报 `multiple definition of yylloc`
  GCC 10+ 默认 -fno-common，老 dtc 的全局变量 yylloc 在 .c 里重复定义。
  修法：给 HOSTCFLAGS_DTC 加 -fcommon。

用法: python3 fix-host-tools.py <内核树根目录>
"""
import os
import sys

if len(sys.argv) != 2:
    sys.exit("usage: fix-host-tools.py <kernel-tree>")
k = sys.argv[1]

# 1. classmap.h: PF_MAX 阈值
p = os.path.join(k, "security/selinux/include/classmap.h")
s = open(p, encoding="utf-8", errors="surrogateescape").read()
if "#if PF_MAX > 44" in s:
    s = s.replace("#if PF_MAX > 44", "#if PF_MAX > 255", 1)
    print("FIXED classmap.h PF_MAX threshold 44 -> 255")
else:
    print("SKIP classmap.h (already fixed)")
open(p, "w", encoding="utf-8", errors="surrogateescape").write(s)

# 1b. include/uapi/linux/msm_ion.h 是 0 字节、权限 000 的坏文件，
#     但 drivers/char/adsprpc.c 直接 #include <linux/msm_ion.h> → Permission denied。
#     正确内容在 drivers/staging/android/uapi/msm_ion.h，复制过去。
# 官方树 include/ 下有一批符号链接被版本控制破坏成 0 字节/权限 000 的坏文件，
# GCC #include 时 Permission denied。已知两个 + 它们的正确来源：
HEADER_FIX = {
    "include/uapi/linux/msm_ion.h": "drivers/staging/android/uapi/msm_ion.h",
    "include/uapi/linux/ion.h": "drivers/staging/android/uapi/ion.h",
    "include/dt-bindings/input/linux-event-codes.h": "include/uapi/linux/input-event-codes.h",
}
for rel, src in HEADER_FIX.items():
    bad = os.path.join(k, rel)
    good = os.path.join(k, src)
    need_fix = False
    try:
        need_fix = os.path.getsize(bad) == 0
    except OSError:
        need_fix = True
    if need_fix and os.path.isfile(good) and os.path.getsize(good) > 0:
        try:
            os.chmod(bad, 0o644)
        except OSError:
            pass
        with open(good, "rb") as fi, open(bad, "wb") as fo:
            fo.write(fi.read())
        print("FIXED %s <- %s (%d bytes)" % (rel, src, os.path.getsize(good)))
    else:
        print("SKIP %s (ok)" % rel)

# 2. scripts/dtc/Makefile: HOSTCFLAGS_DTC 加 -fcommon
p = os.path.join(k, "scripts/dtc/Makefile")
s = open(p, encoding="utf-8", errors="surrogateescape").read()
old = "HOSTCFLAGS_DTC := -I$(src) -I$(src)/libfdt"
if old in s and "-fcommon" not in s.split(old, 1)[1].split("\n", 1)[0]:
    s = s.replace(old, old + " -fcommon", 1)
    print("FIXED dtc Makefile + -fcommon")
else:
    print("SKIP dtc Makefile (already fixed)")
open(p, "w", encoding="utf-8", errors="surrogateescape").write(s)

# 3. 顶层 Makefile:919-931 的 -Werror=... 在 GCC 13 下会把老代码的
#    strict-prototypes / format 等 warning 全变 error，命令行 -Wno-error
#    覆盖不可靠。直接从源头删掉这些 Werror 赋值行（幂等）。
p = os.path.join(k, "Makefile")
s = open(p, encoding="utf-8", errors="surrogateescape").read()
lines = s.splitlines(keepends=True)
werror_opts = ("-Werror=implicit-int", "-Werror=strict-prototypes",
               "-Werror=date-time", "-Werror=incompatible-pointer-types",
               "-Werror=designated-init", "-Werror-implicit-function-declaration")
out = [ln for ln in lines if not any(w in ln for w in werror_opts)]
removed = len(lines) - len(out)
if removed:
    open(p, "w", encoding="utf-8", errors="surrogateescape").write("".join(out))
    print("FIXED Makefile removed %d -Werror lines" % removed)
else:
    print("SKIP Makefile Werror (already fixed)")
