#!/bin/bash
# 在 ut24 内运行：build-k20.sh 编完内核后，打 boot-k20.img。
# 与 K19 完全相同的 ramdisk / cmdline / dtb，只有内核换成 K20。
set -eu
PORT=/mnt/ut-port

CMDLINE_FILE="$PORT/firmware/k19-cmdline.txt" \
RAMDISK="$PORT/firmware/out/halium-rd-nxlog9.img" \
  bash "$PORT/tools/build-nocam-boot.sh" "$PORT/firmware/out/boot-k20.img"

python3 - "$PORT/firmware/out/boot-k20.img" <<'PY'
import hashlib, struct, sys
p = sys.argv[1]
d = open(p, "rb").read()
assert d[:8] == b"ANDROID!", "bad magic"
ks, rs = struct.unpack("<I", d[8:12])[0], struct.unpack("<I", d[16:20])[0]
hv = struct.unpack("<I", d[40:44])[0]
k = d[4096:4096 + ks]
print("boot-k20.img: kernel=%d ramdisk=%d header_version=%d" % (ks, rs, hv))
print("  sha256(kernel)=%s" % hashlib.sha256(k).hexdigest())
for pat in (b"NXK M0 (K20)", b"NXK blind", b"ignoring skip_initramfs"):
    print("  %-26s %d" % (pat.decode(), k.count(pat)))
PY
