#!/bin/bash
# 基于【努比亚官方内核树】构建干净的 Halium 内核 —— 取代此前的 lineage 魔改树。
#
# 为什么要换树（决定性事实）：
#   - 此前用的 gesangtome/android_kernel_nubia_sm8150 (4.14.117) 里
#     没有任何 NX627J 板级 DTS/defconfig，只有高通公版 sm8150 板子。
#   - 官方树 kernel-ztemt/NX627J_P_kernel-master/msm-4.14 (4.14.83) 有
#     arch/arm64/boot/dts/nubia/NX627J/ 全套 18 个板级 DTS +
#     sm8150-NX627J-perf_defconfig。这是 Android 9 厂商源码，不是本机
#     Android 11 出货源码；是否兼容原厂 DTB/vendor 仍需实测。
#
# 除旧工具链兼容补丁外，此路线的两个主要 Halium 改动：
#   1. 官方 check-kernel-config（erfanoabdi/halium-boot）补齐必需 config
#   2. 官方 initramfs 补丁（sailfish-on-fxtecpro1@4995be2 等价）：
#      skip_initramfs_param() 里 do_skip_initramfs=0，保证 boot ramdisk 被执行
#      不改 bootloader、不写 cache、不加任何自造探针。
#
# 用法（ut24 虚拟机内）：bash /mnt/ut-port/tools/build-official-halium-kernel.sh
set -euo pipefail
PORT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${KERNEL_SOURCE:-$PORT/kernel-ztemt/NX627J_P_kernel-master/msm-4.14}
O=${KERNEL_OUT:-$HOME/utwork/KERNEL_OBJ_OFFICIAL}
WORK=$HOME/utwork
# defconfig 实际位于 configs/vendor/ 下，make 需带 vendor/ 前缀
CFG=vendor/sm8150-NX627J-perf_defconfig
CHECK=$PORT/tools/halium-check-kernel-config
KFIX=$PORT/tools/fix-official-kconfig.py
SFIX=$PORT/tools/fix-default-security.py
HFIX=$PORT/tools/fix-host-tools.py

[ -f "$K/Makefile" ] || { echo "!! 官方内核树不存在: $K"; exit 1; }
[ -f "$CHECK" ] || { echo "!! halium check-kernel-config 不存在: $CHECK"; exit 1; }
[ -f "$KFIX" ] || { echo "!! Kconfig 修复脚本不存在: $KFIX"; exit 1; }
[ -f "$SFIX" ] || { echo "!! DEFAULT_SECURITY 修复脚本不存在: $SFIX"; exit 1; }
[ -f "$HFIX" ] || { echo "!! host-tools 修复脚本不存在: $HFIX"; exit 1; }

# 使用单独的源码工作副本；不尝试从外层移植仓库 checkout 内核文件。
[ "$(uname -s)" = Linux ] || { echo '请在 Linux 构建 VM 内运行' >&2; exit 1; }
TC=${CROSS_COMPILE:-aarch64-linux-gnu-}
command -v "${TC}gcc" >/dev/null || { echo "找不到 ${TC}gcc" >&2; exit 1; }
mkdir -p "$O" "$WORK"
# 锁覆盖源码补丁、配置、日志和编译；配置单测同样会写文件。
exec 9>"$WORK/official-halium-build.lock"
flock -n 9 || { echo '已有 NX627J 构建占用工作区' >&2; exit 1; }
O=$(cd "$O" && pwd)
cd "$K"
kmake() { make O="$O" ARCH=arm64 CROSS_COMPILE="$TC" CC="${TC}gcc" "$@"; }

# 1b. 修复官方树自带的 Kconfig 递归依赖 bug（否则 defconfig 阶段直接失败）
python3 "$KFIX" "$K"

# 1c. 修复老内核 4.14 + host GCC 13 的两处 host 工具不兼容
#     （classmap.h PF_MAX 断言、dtc yylloc 重复定义）
python3 "$HFIX" "$K"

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

# 编译器：官方 4.14.83 树是 GCC 工具链（Makefile: REAL_CC=$(CROSS_COMPILE)gcc，
# defconfig 无 clang 配置）。VM 内 aarch64-linux-gnu-gcc 13.3 现成可用。
# 之前 lineage 魔改树用 clang 是错的基线，不要沿用。

# 3. 历史 Halium 9 清单只作为补齐初始配置的参考，不作为 Halium 11 认证。
kmake "$CFG"
bash "$CHECK" "$O/.config" -w > "$WORK/official-halium-config.log" 2>&1
kmake olddefconfig 2>&1 | tail -n 3
# 顺序坑 + check 脚本 bug（只有真编译才暴露，已实测）：
# check-kernel-config 的 CONFIGS_EQ 用前缀匹配，会把所有 DEFAULT_SECURITY_*
# choice 成员行 sed 成裸的 CONFIG_DEFAULT_SECURITY="apparmor"，成员全丢 →
# make 的 silentoldconfig 重新解析 choice 时弹交互菜单 abort 或回退 selinux。
# 修法：不用第二次 check，改用 fix-default-security.py 显式重建 choice 成员，
# 再跑一次 olddefconfig 让配置自洽（必须以 olddefconfig 结尾，make 才不弹窗）。
python3 "$SFIX" "$O/.config"
kmake olddefconfig 2>&1 | tail -n 3
tail -5 "$HOME/utwork/official-halium-config.log"
cp "$O/.config" "$HOME/utwork/config.official-halium"

echo "== 关键 config 核对 =="
for s in DEVTMPFS DEVTMPFS_MOUNT BLK_DEV_INITRD RD_GZIP SECURITY_APPARMOR \
         DEFAULT_SECURITY CGROUP_DEVICE AUDITSYSCALL FANOTIFY EXT4_FS_POSIX_ACL \
         SECURITYFS AUTOFS4_FS IKCONFIG; do
  printf "  %-24s %s\n" "$s" "$(grep -E "^(CONFIG_$s=|# CONFIG_$s is not set)" "$O/.config" | head -1)"
done
# 硬断言：apparmor 必须是默认安全模块，且 choice 成员存在（否则 make 会弹交互）
grep -q '^CONFIG_DEFAULT_SECURITY="apparmor"' "$O/.config" || \
  { echo "!! DEFAULT_SECURITY 不是 apparmor"; exit 1; }
grep -q '^CONFIG_DEFAULT_SECURITY_APPARMOR=y' "$O/.config" || \
  { echo "!! DEFAULT_SECURITY_APPARMOR choice 成员缺失"; exit 1; }

for s in DEVTMPFS BLK_DEV_INITRD RD_GZIP EXT4_FS BLK_DEV_LOOP SECURITY_APPARMOR FHANDLE SYSVIPC IPC_NS NET_NS PID_NS USER_NS UTS_NS VT; do
  grep -Fxq "CONFIG_$s=y" "$O/.config" || { echo "缺少内建配置 CONFIG_$s=y" >&2; exit 1; }
done
if [ "${CONFIG_ONLY:-0}" = 1 ]; then exit 0; fi

# 官方树 Makefile:398 把 CC 设成 `python scripts/gcc-wrapper.py gcc`，
# 该 wrapper 是 Python2 语法（print 语句）且 warning 白名单为空，Python3 下直接
# SyntaxError、且会把 GCC 13 的 warning 全当 error 使 cc-option 失败。
# 命令行覆盖 CC 绕过 wrapper（它只做 warning→error 严格化，不影响内核功能）。
# Makefile:919-931 还加了一堆 -Werror=strict-prototypes 等，GCC 13 下老源码必然触发，
# KCFLAGS 在 Makefile:944 追加（在所有 Werror 之后），用 -Wno-error 统一降级为 warning。
# GNU ld 2.42 rejects GSI ABS64 relocations in this vendor tree. Use the
# tested Android LLVM linker without dropping RELOCATABLE or RANDOMIZE_BASE.
LLD=${KERNEL_LLD:-$WORK/downloads/linux-arm64/clang-r383902/bin/ld.lld}
[ -x "$LLD" ] || { echo "找不到已验证的 LLVM 链接器: $LLD（可用 KERNEL_LLD 指定）" >&2; exit 1; }
kmake -j"$(nproc)" KCFLAGS="-std=gnu99 -Wno-error" LD="$LLD" \
  LDFLAGS_vmlinux='--no-undefined -pie -Bsymbolic -z notext' Image \
  > "$HOME/utwork/official-halium-build.log" 2>&1 || { echo "BUILD FAILED"; tail -40 "$HOME/utwork/official-halium-build.log"; exit 1; }

IMG=$O/arch/arm64/boot/Image
echo "BUILD_OK $(stat -c %s "$IMG") bytes sha256 $(sha256sum "$IMG" | cut -c1-16)"
strings "$IMG" | awk '/Linux version/ && !found { print; found=1 } END { exit !found }'
echo "skip_initramfs marker: $(grep -c 'Halium: always boot to initramfs' "$K/init/initramfs.c")"
