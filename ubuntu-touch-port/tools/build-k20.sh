#!/bin/bash
# 在 ut24 虚拟机内运行：编 K20（最小配置 + M0 早打点）。
#
# 为什么要「减法」：#11（同一棵树、无下面这些新增 config）能走完 initcalls
# 并被看门狗咬成 900e；#13 起陆续加入 AUDITSYSCALL / CGROUP_DEVICE /
# FANOTIFY / EXT4 ACL / SECURITYFS / AUTOFS4 / DEVTMPFS_MOUNT，#18 又加
# BLK_DEV_BSGLIB。K18/K19 都无声，K19 的 blind panic 也没咬出 900e。
# K20 把 #13 之后新增的配置全部退还到 #11 的状态，只保留：
#   · K19 的写盘日志 + blind panic（取证能力）
#   · skip_initramfs 忽略补丁（移植目标需要）
#   · SPECTRA_CAMERA=n / INPUT_STMVL53L1=n（避开 cam_icp oops）
# 若 K20 出现 NXK 或 900e，就证明静默是这些新增 config 中某一个造成的；
# 若仍静默，配合 patch-kernel-k20.py 的 M0 打点可判定卡在 initcall 还是更早。
set -eu
export PATH=$HOME/utwork/downloads/linux-arm64/clang-r383902/bin:/usr/local/bin:$PATH
export CLANG_TRIPLE=aarch64-linux-gnu-
K=$HOME/utwork/downloads/kernel-nx627j
O=$HOME/utwork/downloads/KERNEL_OBJ
SRC_CFG=$HOME/utwork/config.k19
PORT=/mnt/ut-port

# config.k19 是 build-k19.sh 生成的；若虚拟机里丢了，就从 K19 镜像内嵌配置还原
if [ ! -f "$SRC_CFG" ]; then
  echo "config.k19 缺失，从 boot-k19.img 提取"
  python3 - "$PORT/firmware/out/boot-k19.img" /tmp/k19-image.bin <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read()
klen = struct.unpack("<I", d[8:12])[0]
open(sys.argv[2], "wb").write(d[4096:4096 + klen])
PY
  LC_ALL=C "$K/scripts/extract-ikconfig" /tmp/k19-image.bin > "$SRC_CFG"
fi

cd "$K"
git checkout init/main.c
python3 "$PORT/tools/patch-kernel-k19.py" "$K/init/main.c"
python3 "$PORT/tools/patch-kernel-k20.py" "$K/init/main.c"

cp "$SRC_CFG" "$O/.config"
python3 - "$O/.config" <<'PY'
import sys
p = sys.argv[1]
lines = open(p).read().split("\n")
# #11 之后加入、尚未证明需要的配置：全部退回 not set
OFF = [
    "CONFIG_AUDITSYSCALL",
    "CONFIG_CGROUP_DEVICE",
    "CONFIG_FANOTIFY",
    "CONFIG_EXT4_FS_POSIX_ACL",
    "CONFIG_SECURITYFS",
    "CONFIG_AUTOFS4_FS",
    "CONFIG_DEVTMPFS_MOUNT",
    "CONFIG_BLK_DEV_BSGLIB",
]
ON = {"CONFIG_PANIC_TIMEOUT": "-1",
      "CONFIG_QCOM_FORCE_WDOG_BITE_ON_PANIC": "y",
      "CONFIG_QCOM_WATCHDOG_V2": "y"}
out, seen = [], set()
for ln in lines:
    sym = ln.split("=")[0].replace("# ", "").replace(" is not set", "").strip()
    if sym in OFF:
        seen.add(sym)
        out.append("# %s is not set" % sym)
        continue
    if sym in ON:
        seen.add(sym)
        out.append("%s=%s" % (sym, ON[sym]))
        continue
    out.append(ln)
for sym, v in ON.items():
    if sym not in seen:
        out.append("%s=%s" % (sym, v))
for sym in OFF:
    if sym not in seen:
        out.append("# %s is not set" % sym)
open(p, "w").write("\n".join(out))
print("config edited: off=%d on=%d" % (len(OFF), len(ON)))
PY

MAKE="make O=$O ARCH=arm64 CROSS_COMPILE=aarch64-linux-android- CC=clang LD=ld.lld CLANG_TRIPLE=aarch64-linux-gnu-"
$MAKE olddefconfig 2>&1 | tail -3
cp "$O/.config" "$HOME/utwork/config.k20"
echo "== K20 effective .config:"
for s in SPECTRA_CAMERA INPUT_STMVL53L1 DEVTMPFS DEVTMPFS_MOUNT AUDITSYSCALL \
         CGROUP_DEVICE FANOTIFY EXT4_FS_POSIX_ACL SECURITYFS AUTOFS4_FS BLK_DEV_BSGLIB \
         QCOM_WATCHDOG_V2 QCOM_FORCE_WDOG_BITE_ON_PANIC PANIC_TIMEOUT MODULE_SIG_FORCE; do
  printf "  %-32s %s\n" "$s" "$(grep -E "^(CONFIG_$s=|# CONFIG_$s is not set)" "$O/.config" | head -1)"
done

$MAKE -j$(nproc) Image > "$HOME/utwork/k20-build.log" 2>&1 || { echo "BUILD FAILED"; tail -40 "$HOME/utwork/k20-build.log"; exit 1; }
ls -la "$O/arch/arm64/boot/Image"
strings "$O/arch/arm64/boot/Image" | grep -m1 "Linux version"
echo "NXK strings in vmlinux: $(grep -c 'NXK:' "$O/vmlinux" || true)"
echo BUILD_OK
