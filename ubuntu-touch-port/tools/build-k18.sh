#!/bin/bash
# 在 ut24 虚拟机内运行：准备 K18 的 .config 并编译 Image。
# 用法: bash /mnt/ut-port/tools/build-k18.sh   (输出到 $HOME/utwork/k18-build.log)
set -eu
export PATH=$HOME/utwork/downloads/linux-arm64/clang-r383902/bin:/usr/local/bin:$PATH
K=$HOME/utwork/downloads/kernel-nx627j
O=$HOME/utwork/downloads/KERNEL_OBJ
SRC_CFG=$1   # 以 Image #17 内嵌配置为底（含 AppArmor 等修复）

cd "$K"
git checkout init/main.c
python3 /mnt/ut-port/tools/patch-kernel-k18.py "$K/init/main.c"

# 「改前」配置只备份一次：二次运行时 O/.config 已是新配置，不得覆盖首次备份
[ -e "$HOME/utwork/config.before-k18" ] || cp "$O/.config" "$HOME/utwork/config.before-k18"
cp "$SRC_CFG" "$O/.config"
cat >> "$O/.config" <<'EOF'
# ---- NX627J K18 additions ----
CONFIG_FRAMEBUFFER_CONSOLE=y
CONFIG_FRAMEBUFFER_CONSOLE_DETECT_PRIMARY=y
CONFIG_VT_HW_CONSOLE_BINDING=y
CONFIG_BLK_DEV_BSGLIB=y
EOF
# 4.14 的 Makefile 要求：Android target 的 clang 必须同时给出 CLANG_TRIPLE
export CLANG_TRIPLE=aarch64-linux-gnu-
MAKE="make O=$O ARCH=arm64 CROSS_COMPILE=aarch64-linux-android- CC=clang LD=ld.lld CLANG_TRIPLE=aarch64-linux-gnu-"
$MAKE olddefconfig 2>&1 | tail -3
cp "$O/.config" "$HOME/utwork/config.k18"
echo "== effective .config:"
grep -E "^CONFIG_(SECURITY_APPARMOR|DEFAULT_SECURITY_APPARMOR|AUDITSYSCALL|CGROUP_DEVICE|FANOTIFY|EXT4_FS_POSIX_ACL|SECURITYFS|AUTOFS4_FS|FRAMEBUFFER_CONSOLE|VT_HW_CONSOLE_BINDING|BLK_DEV_BSGLIB|DEVTMPFS|RD_GZIP|MODULE_SIG_FORCE)=" "$O/.config" || true
$MAKE -j$(nproc) Image > "$HOME/utwork/k18-build.log" 2>&1 || { echo "BUILD FAILED"; tail -40 "$HOME/utwork/k18-build.log"; exit 1; }
ls -la "$O/arch/arm64/boot/Image"
strings "$O/arch/arm64/boot/Image" | grep -m2 -E "Linux version|NXK:"
grep -c "NXK:" "$O/vmlinux" || true
echo BUILD_OK
