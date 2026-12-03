#!/bin/bash
# 在 ut24 虚拟机内运行：编 K19（"自证式"日志内核）。
# 用法: bash /mnt/ut-port/tools/build-k19.sh
#
# 与 K18 的差别只有两类，都是**减法**，目的把「#18 一行日志都没写出来」的
# 两种可能（显示控制台族 / AppArmor 族 在 initcall 里挂住，或写盘通道不通）
# 分开：
#   · 关掉 FRAMEBUFFER_CONSOLE / VT_CONSOLE / VT_HW_CONSOLE_BINDING /
#     DRM_FBDEV_EMULATION / PSTORE_CONSOLE   —— 显示路径的 initcall
#   · 关掉 SECURITY_APPARMOR（回到 SELinux 默认）—— LSM 初始化路径
#   其余（DEVTMPFS/AUDITSYSCALL/CGROUP_DEVICE/FANOTIFY/EXT4 ACL/SECURITYFS/
#   AUTOFS4/SPECTRA=n/STMVL53L1=n）与 #18 完全一致。
# 另把 PANIC_TIMEOUT 改回 -1：panic 之后只走看门狗 BITE → 稳定停在 900e，
# 不会因为自动重启变成无限重启循环。
set -eu
export PATH=$HOME/utwork/downloads/linux-arm64/clang-r383902/bin:/usr/local/bin:$PATH
export CLANG_TRIPLE=aarch64-linux-gnu-
K=$HOME/utwork/downloads/kernel-nx627j
O=$HOME/utwork/downloads/KERNEL_OBJ
SRC_CFG=$HOME/utwork/config.k18

cd "$K"
git checkout init/main.c
python3 /mnt/ut-port/tools/patch-kernel-k19.py "$K/init/main.c"

cp "$SRC_CFG" "$O/.config"
python3 - "$O/.config" <<'PY'
import sys
p = sys.argv[1]
lines = open(p).read().split("\n")
OFF = ["CONFIG_FRAMEBUFFER_CONSOLE", "CONFIG_FRAMEBUFFER_CONSOLE_DETECT_PRIMARY",
       "CONFIG_VT_CONSOLE", "CONFIG_VT_HW_CONSOLE_BINDING",
       "CONFIG_DRM_FBDEV_EMULATION", "CONFIG_PSTORE_CONSOLE",
       "CONFIG_SECURITY_APPARMOR", "CONFIG_DEFAULT_SECURITY_APPARMOR"]
ON = {"CONFIG_DEFAULT_SECURITY_SELINUX": "y", "CONFIG_PANIC_TIMEOUT": "-1"}
out, seen = [], set()
for ln in lines:
    sym = ln.split("=")[0].replace("# ", "").replace(" is not set", "").strip()
    if sym in OFF:
        seen.add(sym); out.append("# %s is not set" % sym); continue
    if sym in ON:
        seen.add(sym); out.append("%s=%s" % (sym, ON[sym])); continue
    out.append(ln)
for sym, v in ON.items():
    if sym not in seen:
        out.append("%s=%s" % (sym, v))
for sym in OFF:
    if sym not in seen:
        out.append("# %s is not set" % sym)
open(p, "w").write("\n".join(out))
print("config edited: off=%s on=%s" % (len(OFF), len(ON)))
PY

MAKE="make O=$O ARCH=arm64 CROSS_COMPILE=aarch64-linux-android- CC=clang LD=ld.lld CLANG_TRIPLE=aarch64-linux-gnu-"
$MAKE olddefconfig 2>&1 | tail -3
cp "$O/.config" "$HOME/utwork/config.k19"
echo "== K19 effective .config:"
for s in SPECTRA_CAMERA INPUT_STMVL53L1 SECURITY_APPARMOR DEFAULT_SECURITY SECURITY_SELINUX \
         FRAMEBUFFER_CONSOLE VT_CONSOLE VT VIRTUALIZATION DRM_FBDEV_EMULATION PSTORE_CONSOLE \
         PANIC_TIMEOUT FORCE_WDOG_BITE_ON_PANIC CGROUP_DEVICE AUDITSYSCALL FANOTIFY SECURITYFS \
         EXT4_FS_POSIX_ACL AUTOFS4_FS DEVTMPFS DEVTMPFS_MOUNT MODULE_SIG_FORCE; do
  printf "  %-32s %s\n" "$s" "$(grep -E "^(CONFIG_$s=|# CONFIG_$s is not set)" "$O/.config" | head -1)"
done
$MAKE -j$(nproc) Image > "$HOME/utwork/k19-build.log" 2>&1 || { echo "BUILD FAILED"; tail -40 "$HOME/utwork/k19-build.log"; exit 1; }
ls -la "$O/arch/arm64/boot/Image"
strings "$O/arch/arm64/boot/Image" | grep -m1 "Linux version"
echo "NXK strings in vmlinux: $(grep -c 'NXK:' "$O/vmlinux" || true)"
echo BUILD_OK
