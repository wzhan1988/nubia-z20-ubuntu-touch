#!/usr/bin/env python3
"""给 sm8150-perf_defconfig 追加调试用显示/控制台配置（幂等）"""
import sys

BLOCK = """
# --- Halium port debug: 打开 fbcon + panic 自动重启，让故障可见 ---
CONFIG_VT_HW_CONSOLE_BINDING=y
CONFIG_FRAMEBUFFER_CONSOLE=y
CONFIG_FRAMEBUFFER_CONSOLE_DETECT_PRIMARY=y
CONFIG_DRM_FBDEV_EMULATION=y
CONFIG_PANIC_TIMEOUT=10
CONFIG_PSTORE_CONSOLE=y
CONFIG_PSTORE_RAM=y
"""

MARK = "# --- Halium port debug"

for p in sys.argv[1:]:
    s = open(p).read()
    if MARK in s:
        print("already patched:", p)
        continue
    if not s.endswith("\n"):
        s += "\n"
    open(p, "w").write(s + BLOCK)
    print("patched:", p)
