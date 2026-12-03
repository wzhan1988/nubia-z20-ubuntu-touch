#!/bin/bash
# 从 EDL(9008) 裸读 cache 分区开头，提取 NX627J 启动探针日志。
# v2 wrapper 把日志裸写到 cache 偏移 0，所以不需要解析文件系统。
# 用法: bash tools/read-cache-log.sh [读取MiB数，默认2]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PORT="$(cd "$HERE/.." && pwd)"
MB="${1:-2}"
SECTORS=$(( MB * 256 ))   # 4096B/扇区
OUT=/tmp/cache-raw.bin

echo "== 检查 9008 设备"
python3 - <<'PY'
import usb.core, sys
d = usb.core.find(idVendor=0x05c6, idProduct=0x9008)
print("9008 found" if d else "9008 NOT found")
sys.exit(0 if d else 1)
PY
[ $? -ne 0 ] && {
	echo "!! 手机不在 EDL(9008)。长按电源 20 秒关机 → 同时按住 音量上+音量下 → 插线。"
	exit 1
}

echo "== 裸读 cache 前 ${MB}MiB (扇区 8968, 4096B/扇区)"
rm -f "$OUT"
cd "$HERE/edl-code" || exit 1
python3 edl.py rs 8968 "$SECTORS" "$OUT" 2>&1 | grep -vE "Progress|^\s*$" | tail -4
[ -s "$OUT" ] || { echo "!! 读取失败"; exit 1; }
ls -lh "$OUT"

echo
echo "==================== 启动日志 ===================="
python3 - "$OUT" <<'PY'
import sys
d = open(sys.argv[1], 'rb').read()
# 兼容两代日志标记：v1 探针 'NX627J BOOT LOG'，v2 debug-hook 'NX627JLOG1'
magic = None
for m in (b'NX627JLOG1', b'NX627J BOOT LOG'):
    j = d.find(m)
    if j >= 0:
        magic = (m, j)
        break
if magic is None:
    print("!! 未找到日志 magic (NX627JLOG1 / 'NX627J BOOT LOG')")
    print("   -> 说明 init-top 钩子没执行，或 UFS 下没找到 cache 设备")
    print("   前 96 字节:", d[:96].hex())
    j = d.find(b'NX627J')
    if j >= 0:
        print("   偏移", j, "处出现 'NX627J':", d[j:j+200])
    sys.exit(0)
m, i = magic
print("magic:", m.decode(), "@", i)
seg = d[i:i+200000].split(b'\x00\x00')[0]
txt = seg.decode('utf-8', 'replace')
print("日志字节数:", len(txt))
print("-" * 60)
print(txt)
PY
