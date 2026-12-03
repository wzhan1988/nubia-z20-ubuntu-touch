#!/bin/bash
# 等待手机进入 EDL(9008)，然后裸读 cache 开头，找 ramdisk /init 探针留下的日志。
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PORT="$(cd "$HERE/.." && pwd)"
OUT="$PORT/firmware/out/cache-probe.bin"
WAIT="${1:-240}"

echo "== 等待 EDL(9008)，最多 ${WAIT}s"
python3 - "$WAIT" <<'PY'
import sys, time, usb.core
limit=int(sys.argv[1]); t0=time.time()
while time.time()-t0 < limit:
    if usb.core.find(idVendor=0x05c6, idProduct=0x9008):
        print("  EDL 就绪 (%.0fs)" % (time.time()-t0)); sys.exit(0)
    time.sleep(2)
print("  超时：未检测到 9008"); sys.exit(1)
PY
[ $? -ne 0 ] && exit 1

sleep 2
cd "$HERE/edl-code" || exit 1

for SECT in 8960 8968; do
	F="/tmp/cache-$SECT.bin"
	rm -f "$F"
	echo "== 读扇区 $SECT 起 4MiB"
	python3 edl.py rs "$SECT" 1024 "$F" 2>&1 | grep -vE "Progress|^\s*$" | tail -2
	[ -s "$F" ] || { echo "   读取失败"; continue; }
	python3 - "$F" "$SECT" <<'PY'
import sys
d=open(sys.argv[1],'rb').read()
sec=sys.argv[2]
i=d.find(b'NX627JR1')
print(f"   [{sec}] 大小={len(d)}  magic33ef@{d.find(b'\\x53\\xef')}  NX627JR1@{i}")
if i>=0:
    seg=d[i:i+6000].split(b'\x00\x00')[-1][:1500]
    txt=d[i:i+6000].decode('utf-8','replace')
    cut=txt.find('\n--- 即将执行原 init')
    print("   ---------------- 探针日志 ----------------")
    print(txt[:cut if cut>0 else 2500])
    print("   ------------------------------------------")
    open('/tmp/cache-hit-'+sec+'.bin','wb').write(d)
PY
done
