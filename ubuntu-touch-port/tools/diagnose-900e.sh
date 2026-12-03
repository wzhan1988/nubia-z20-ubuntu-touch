#!/bin/bash
# 900e 崩溃诊断：dump 内存 → 提取内核 log_buf → 定位 panic 直接原因。
# 用法：设备进 900e 后运行：bash tools/diagnose-900e.sh
# 这是本项目唯一可靠的日志通道（内核无 console、cache hook 判据不成立）。
set -e
cd "$(dirname "$0")/edl-code"
echo "== 检查 900e =="
python3 -c "import usb.core; assert usb.core.find(idVendor=0x05c6,idProduct=0x900e),'设备不在900e'; print('900e 在线')"

echo "== dump 内存到 memory/（8GB，约 3-4 分钟）=="
python3 edl.py memorydump 2>&1 | grep -vE "Progress|^\s*$" | tail -5

echo "== 提取内核 panic 与关键日志 =="
python3 - <<'PY'
import re,glob
patterns = {
  'panic原因': rb'Kernel panic - not syncing: [^%][^\n\x00]{0,150}',
  'kill init': rb'Attempted to kill init[^\n\x00]{0,80}',
  'watchdog':  rb'set panic reboot reason=[^\n\x00]{0,80}',
  '挂载根':    rb'(EXT4-fs \(sda\d+\): mounted|VFS: Mounted root[^\n\x00]{0,60})',
  'halium报错':rb"(Couldn't find data partition|Could not bind-mount fstab|halium_panic[^\n\x00]{0,80})",
}
for fn in glob.glob('memory/DDRCS*.BIN'):
    d=open(fn,'rb').read()
    for label,pat in patterns.items():
        for m in re.finditer(pat,d):
            s=m.group().decode('utf8','replace')
            if '%' in s: continue
            print(f'[{label}] {fn} @{m.start()}: {s[:160]}')
PY
echo "== 完成。原始 dump 在 tools/edl-code/memory/ =="
