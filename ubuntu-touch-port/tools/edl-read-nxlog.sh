#!/bin/bash
# 读回 cache 分区里 ramdisk 探针写的持久日志（NX627J v8 打点）。
# 用法: bash tools/edl-read-nxlog.sh [等待EDL秒数]
#
# 注意：优先按**分区名**读，不要依赖扇区号。历史踩坑：
#   cache 起始 0x2308000，按 512B 扇区应为 71616，曾被写成 8968（那是 4K 扇区），
#   结果读到偏移 4.6MB 的无关区域，误判成"日志全零"。
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PORT="$(cd "$HERE/.." && pwd)"
OUT="$PORT/firmware/out/cache-nxlog.bin"
WAIT="${1:-900}"

echo "== 等待 EDL(9008)，最多 ${WAIT}s"
python3 - "$WAIT" <<'PY'
import sys, time
try:
    import usb.core
except Exception as e:
    print("  usb 模块不可用:", e); sys.exit(2)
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
rm -f "$OUT"
echo "== 按分区名读取 cache"
python3 edl.py r cache "$OUT" 2>&1 | grep -viE "progress|^\s*$" | tail -5
if [ ! -s "$OUT" ]; then
  echo "!! 按名读取失败，回退扇区读（71616 起 16384 扇区 = 8MiB, 512B/扇区）"
  python3 edl.py rs 71616 16384 "$OUT" --sectorsize=512 2>&1 | grep -viE "progress|^\s*$" | tail -5
fi
[ -s "$OUT" ] || { echo "!! 读取失败"; exit 1; }
ls -l "$OUT"

python3 - "$OUT" <<'PY'
import sys
p=sys.argv[1]
d=open(p,'rb').read()
print("读回 %d 字节 (%.1f MiB)" % (len(d), len(d)/1048576))

# 日志从分区偏移 0 开始写，纯文本。截到第一段连续 NUL 之前。
head=d[:16*1024*1024]
z=head.find(b'\x00'*32)
if z>0: head=head[:z]
txt=head.decode('utf-8','replace')
lines=txt.split('\n')

marks=[l for l in lines if 'NXL ' in l]
print("---- NXL 阶段标记（%d 条）----" % len(marks))
for l in marks: print("  ", l.strip()[:230])
if not marks:
    print("   !! 没有任何 NXL 标记")
    print("   => ramdisk 的 /init 从未执行到日志块：initramfs 仍未运行，或更早崩")
    print("   日志区非空行数:", sum(1 for l in lines if l.strip()))
    print("   前 12 行原始内容:")
    for l in lines[:12]: print("     ", repr(l[:160]))
    sys.exit(0)

echo
echo "== 内核侧 NXK 快照解析"
python3 "$HERE/nxlog-analyze.py" "$OUT" --last 80

idx=txt.rfind('=== dmesg @')
if idx>=0:
    tail=[l for l in txt[idx:].split('\n') if l.strip()]
    print("---- 最后一次 dmesg 快照，尾 40 行 ----")
    for l in tail[-40:]: print("  ", l.strip()[:230])
PY
