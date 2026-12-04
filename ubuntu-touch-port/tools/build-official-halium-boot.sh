#!/bin/bash
# 离线产物：boot v2 测试候选。无 AVB 签名，不自动刷机。
set -euo pipefail
PORT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
MK=${MKBOOTIMG:-$HOME/utwork/downloads/android_system_tools_mkbootimg/mkbootimg.py}
KERNEL=${KERNEL_IMAGE:-${KERNEL_OUT:-$HOME/utwork/KERNEL_OBJ_OFFICIAL}/arch/arm64/boot/Image}
RAMDISK=${RAMDISK:-$PORT/build-tools/workdir/downloads/halium-boot-ramdisk.img}
CMDFILE=${CMDLINE_FILE:-$PORT/firmware/stock-cmdline-halium.txt}
STOCK=$PORT/backup/images/lun4/boot.bin
DTB=$PORT/firmware/nx627j-dtb-a11.bin
RECOVERY_DTBO=$PORT/firmware/nx627j-recovery-dtbo-a11.bin
OUT=${1:-$PORT/firmware/out/boot-official-halium.img}

case "$RAMDISK" in *nxlog*) echo '拒绝历史 nxlog ramdisk' >&2; exit 1 ;; esac
for f in "$MK" "$KERNEL" "$RAMDISK" "$CMDFILE" "$STOCK" "$DTB" "$RECOVERY_DTBO"; do
  [ -s "$f" ] || { echo "缺少打包输入: $f" >&2; exit 1; }
done
# Reject the audited upstream archive: its userdata path can mutate the
# stock encrypted F2FS partition before the Ubuntu root is selected.
# This is a denylist entry, not a safety attestation for other archives.
read -r ramdisk_sha _ < <(sha256sum -- "$RAMDISK")
if [[ $ramdisk_sha == da1073d025e3ffca88b70463841509260e364771ce0733ed76a0b6eaf7eedc8e ]]; then
    echo '拒绝打包：此 Halium ramdisk 会对原厂 userdata 执行写入性检查、调整容量或挂载；需先审核保数据的启动路径。' >&2
    exit 1
fi
python3 - "$OUT" "$MK" "$KERNEL" "$RAMDISK" "$CMDFILE" "$STOCK" "$DTB" "$RECOVERY_DTBO" <<'PY'
from pathlib import Path
import sys
out, *inputs = map(Path, sys.argv[1:])
for path in inputs:
    if out.resolve() == path.resolve() or (out.exists() and out.samefile(path)):
        raise SystemExit(f'拒绝覆盖打包输入: {path}')
if out.is_dir() or out.is_symlink():
    raise SystemExit(f'输出不能是目录或符号链接: {out}')
PY
CMD=$(<"$CMDFILE")
mkdir -p "$(dirname "$OUT")"
TMP=$(mktemp "${OUT}.tmp.XXXXXX")
trap 'rm -f -- "$TMP"' EXIT

python3 "$MK" \
  --kernel "$KERNEL" --ramdisk "$RAMDISK" --header_version 2 \
  --dtb "$DTB" --dtb_offset 0x01f00000 --recovery_dtbo "$RECOVERY_DTBO" \
  --cmdline "$CMD" --base 0 --kernel_offset 0x8000 --ramdisk_offset 0x01000000 \
  --second_offset 0 --tags_offset 0x100 --pagesize 4096 \
  --os_version 11.0.0 --os_patch_level 2022-02 -o "$TMP"

python3 - "$TMP" "$STOCK" "$KERNEL" "$RAMDISK" "$RECOVERY_DTBO" "$DTB" "$CMD" <<'PY'
import hashlib
import mmap
from pathlib import Path
import struct
import sys

out, stock, kernel, ramdisk, overlay, dtb, cmd = sys.argv[1:]

def require(ok, message):
    if not ok:
        raise SystemExit('boot 验收失败: ' + message)

def parse(image):
    require(len(image) >= 4096 and image[:8] == b'ANDROID!', '无 boot header')
    ks, ka, rs, ra, ss, sa, tags, page, version, os_version = struct.unpack_from('<10I', image, 8)
    ovs, ovo, hs, ds, da = struct.unpack_from('<IQIIQ', image, 1632)
    layout = (ka, ra, sa, tags, page, version, os_version, hs, da)
    require(page == 4096 and version == 2 and hs == 1660, '不是本机 boot v2 格式')
    require(ss == 0 and min(ks, rs, ovs, ds) > 0, '存在意外 second 段或缺少必需段')
    p = page
    segments = {}
    for name, size in [('kernel', ks), ('ramdisk', rs), ('recovery_dtbo', ovs), ('dtb', ds)]:
        require(p + size <= len(image), '段越界: ' + name)
        if name == 'recovery_dtbo':
            require(ovo == p, 'recovery_dtbo offset 与页对齐不符')
        segments[name] = (p, size)
        p += (size + page - 1) // page * page
    # mkbootimg terminates the 512-byte field before continuing in extra_cmdline.
    text = image[64:576].split(b'\0', 1)[0] + image[608:1632].split(b'\0', 1)[0]
    return layout, segments, text, p

def digest(data):
    return hashlib.sha256(data).hexdigest()

with open(out, 'rb') as fo, open(stock, 'rb') as fs, \
        mmap.mmap(fo.fileno(), 0, access=mmap.ACCESS_READ) as image, \
        mmap.mmap(fs.fileno(), 0, access=mmap.ACCESS_READ) as baseline:
    require(len(baseline) == 96 * 1024**2 and len(image) <= len(baseline), '镜像超出 96 MiB 分区')
    layout, segments, text, end = parse(image)
    stock_layout, stock_segments, _, _ = parse(baseline)
    require(layout == stock_layout, '加载地址或系统版本与原厂布局不一致')
    require(text == cmd.encode('ascii') and len(image) == end, 'cmdline 或裸镜像长度不符')
    for key, expected in [('systempart', '/dev/disk/by-partlabel/system'), ('datapart', '/dev/disk/by-partlabel/userdata')]:
        require([v for v in cmd.split() if v.startswith(key + '=')] == [key + '=' + expected], key + ' 配置不符')
    require(image[4096 + 0x38:4096 + 0x3c] == b'ARMd', '内核不是原始 ARM64 Image')
    for (name, (p, size)), path in zip(segments.items(), [kernel, ramdisk, overlay, dtb]):
        actual = digest(image[p:p + size])
        require(actual == digest(Path(path).read_bytes()), name + ' 内容与输入不符')
        if name in ('recovery_dtbo', 'dtb'):
            bp, bs = stock_segments[name]
            require(actual == digest(baseline[bp:bp + bs]), name + ' 内容与本机原厂镜像不符')
        print(f'{name}: offset={p} size={size} sha256={actual}')
    print('boot SHA256:', digest(image))
    print('原厂 AVB footer:', baseline[-64:-60] == b'AVBf', '；测试候选无 AVB footer，不代表可启动')
PY
mv -f -- "$TMP" "$OUT"
echo "离线候选: $OUT"
