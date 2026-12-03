#!/bin/bash
# 在 ut24 内运行：build-k21.sh 编完内核后打 boot-k21.img。
#
# 关键：ramdisk 必须用【干净版】halium-boot-ramdisk.img，不能用 nxlog9。
# nxlog9 会往 cache 写日志；几十次实验证明 cache 通道拿不到输出，
# 继续带着它只会把「DDR 日志」和「写 cache」两个变量重新混在一起。
set -eu
PORT=/mnt/ut-port
RAMDISK="${RAMDISK:-$PORT/build-tools/workdir/downloads/halium-boot-ramdisk.img}"

case "$RAMDISK" in
  *nxlog*) echo "!! 拒绝使用带 nxlog 的 ramdisk：$RAMDISK"; exit 1 ;;
esac
[ -f "$RAMDISK" ] || { echo "!! ramdisk 不存在: $RAMDISK"; exit 1; }

CMDLINE_FILE="$PORT/firmware/k19-cmdline.txt" \
RAMDISK="$RAMDISK" \
  bash "$PORT/tools/build-nocam-boot.sh" "$PORT/firmware/out/boot-k21.img"

python3 - "$PORT/firmware/out/boot-k21.img" <<'PY'
import hashlib, struct, sys
p = sys.argv[1]
d = open(p, "rb").read()
assert d[:8] == b"ANDROID!", "bad magic"
ks, rs = struct.unpack("<I", d[8:12])[0], struct.unpack("<I", d[16:20])[0]
hv = struct.unpack("<I", d[40:44])[0]
k = d[4096:4096 + ks]
print("boot-k21.img: kernel=%d ramdisk=%d header_version=%d" % (ks, rs, hv))
print("  sha256(kernel)=%s" % hashlib.sha256(k).hexdigest())
for pat in (b"NXK A after do_basic_setup", b"NXK P5 prepare_namespace exit",
            b"NXK T ---- workqueue state", b"ignoring skip_initramfs"):
    print("  %-34s %d" % (pat.decode(), k.count(pat)))
PY
