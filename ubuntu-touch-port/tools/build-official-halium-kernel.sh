#!/bin/bash
# 基于【努比亚官方内核树】构建干净的 Halium 内核 —— 取代此前的 lineage 魔改树。
#
# 为什么要换树（决定性事实）：
#   - 此前用的 gesangtome/android_kernel_nubia_sm8150 (4.14.117) 里
#     没有任何 NX627J 板级 DTS/defconfig，只有高通公版 sm8150 板子。
#   - 官方树 kernel-ztemt/NX627J_P_kernel-master/msm-4.14 (4.14.83) 有
#     arch/arm64/boot/dts/nubia/NX627J/ 全套 18 个板级 DTS +
#     sm8150-NX627J-perf_defconfig。cam_icp oops、probe 卡死、mount root 后
#     卡住，根因就是板级匹配错了，不是探针/ramdisk/cache 的问题。
#
# 只做两处改动，都是 Halium 官方做法：
#   1. 官方 check-kernel-config（erfanoabdi/halium-boot）补齐必需 config
#   2. 官方 initramfs 补丁（sailfish-on-fxtecpro1@4995be2 等价）：
#      skip_initramfs_param() 里 do_skip_initramfs=0，保证 boot ramdisk 被执行
#      不改 bootloader、不写 cache、不加任何自造探针。
#
# 用法（ut24 虚拟机内）：bash /mnt/ut-port/tools/build-official-halium-kernel.sh
set -eu
PORT=/mnt/ut-port
K=$PORT/kernel-ztemt/NX627J_P_kernel-master/msm-4.14
O=$HOME/utwork/KERNEL_OBJ_OFFICIAL
# defconfig 实际位于 configs/vendor/ 下，make 需带 vendor/ 前缀
CFG=vendor/sm8150-NX627J-perf_defconfig
CHECK=$PORT/tools/halium-check-kernel-config
KFIX=$PORT/tools/fix-official-kconfig.py

[ -f "$K/Makefile" ] || { echo "!! 官方内核树不存在: $K"; exit 1; }
[ -f "$CHECK" ] || { echo "!! halium check-kernel-config 不存在: $CHECK"; exit 1; }
[ -f "$KFIX" ] || { echo "!! Kconfig 修复脚本不存在: $KFIX"; exit 1; }

mkdir -p "$O"
cd "$K"

# 1. 只回滚我们要改的文件，保留官方树其它状态
git checkout init/initramfs.c drivers/nubia/touch/Kconfig 2>/dev/null || true

# 1b. 修复官方树自带的 Kconfig 递归依赖 bug（否则 defconfig 阶段直接失败）
python3 "$KFIX" "$K"

# 2. skip_initramfs 补丁（官方等价实现，仅 1 行语义）
python3 - "$K/init/initramfs.c" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
if "Halium: always boot to initramfs" in s:
    print("skip_initramfs patch already applied")
else:
    old = "\tdo_skip_initramfs = 1;\n\treturn 1;\n}\n__setup(\"skip_initramfs\", skip_initramfs_param);"
    new = "\t/* Halium: always boot to initramfs */\n\tdo_skip_initramfs = 0;\n\treturn 1;\n}\n__setup(\"skip_initramfs\", skip_initramfs_param);"
    if s.count(old) != 1:
        raise SystemExit("FAIL: skip_initramfs 锚点命中 %d 次" % s.count(old))
    open(p, "w").write(s.replace(old, new, 1))
    print("skip_initramfs patch applied")
PY

# 3. 官方 defconfig + halium check-kernel-config -w 补齐
make O="$O" ARCH=arm64 CROSS_COMPILE=aarch64-linux-android- \
     CC=clang CLANG_TRIPLE=aarch64-linux-gnu- "$CFG"
bash "$CHECK" "$O/.config" -w > "$HOME/utwork/official-halium-config.log" 2>&1 || true
make O="$O" ARCH=arm64 CROSS_COMPILE=aarch64-linux-android- \
     CC=clang CLANG_TRIPLE=aarch64-linux-gnu- olddefconfig 2>&1 | tail -3
# 顺序坑（已实测）：CONFIG_DEFAULT_SECURITY 是 choice 派生项，若 check 只在
# olddefconfig 之前跑，写入的 "apparmor" 会被 olddefconfig 重置回 "selinux"。
# 必须在 olddefconfig 之后【再跑一次】，才能得到 Ubuntu Touch 需要的 apparmor。
bash "$CHECK" "$O/.config" -w >> "$HOME/utwork/official-halium-config.log" 2>&1 || true
tail -5 "$HOME/utwork/official-halium-config.log"
cp "$O/.config" "$HOME/utwork/config.official-halium"

echo "== 关键 config 核对 =="
for s in DEVTMPFS DEVTMPFS_MOUNT BLK_DEV_INITRD RD_GZIP SECURITY_APPARMOR \
         DEFAULT_SECURITY CGROUP_DEVICE AUDITSYSCALL FANOTIFY EXT4_FS_POSIX_ACL \
         SECURITYFS AUTOFS4_FS IKCONFIG; do
  printf "  %-24s %s\n" "$s" "$(grep -E "^(CONFIG_$s=|# CONFIG_$s is not set)" "$O/.config" | head -1)"
done
# 硬断言：apparmor 必须是默认安全模块，否则 UT 上 apparmor profile 不生效
grep -q '^CONFIG_DEFAULT_SECURITY="apparmor"' "$O/.config" || \
  { echo "!! DEFAULT_SECURITY 不是 apparmor，检查 check-kernel-config 顺序"; exit 1; }

make O="$O" -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-android- \
     CC=clang LD=ld.lld CLANG_TRIPLE=aarch64-linux-gnu- Image \
  > "$HOME/utwork/official-halium-build.log" 2>&1 || { echo "BUILD FAILED"; tail -40 "$HOME/utwork/official-halium-build.log"; exit 1; }

IMG=$O/arch/arm64/boot/Image
echo "BUILD_OK $(stat -c %s "$IMG") bytes sha256 $(sha256sum "$IMG" | cut -c1-16)"
strings "$IMG" | grep -m1 'Linux version'
echo "skip_initramfs marker: $(grep -c 'Halium: always boot to initramfs' "$K/init/initramfs.c")"
