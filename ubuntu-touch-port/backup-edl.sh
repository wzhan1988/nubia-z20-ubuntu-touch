#!/bin/bash
# EDL 全分区备份 —— 努比亚 Z20 (NX627J)
# 依赖: tools/edl-code (bkerler/edl) + tools/edl-code/Loaders (自动匹配)
# 除 userdata 外全部备份（userdata 111 GB，按需单独处理）
set -u

ROOT="$(cd "$(dirname "$0")" && pwd)"
EDL="$ROOT/tools/edl-code"
OUT="$ROOT/backup/images"
LOG="$ROOT/backup/dump.log"

mkdir -p "$OUT"
: > "$LOG"

run() {
    echo "=== $* ===" | tee -a "$LOG"
    ( cd "$EDL" && python3 -c "
import subprocess, sys
cmd = ['python3','edl.py'] + sys.argv[1:]
r = subprocess.run(cmd, capture_output=True, text=True, timeout=3600)
print(r.stdout[-1500:])
sys.stderr.write(r.stderr[-800:])
print('rc', r.returncode)
" "$@" ) 2>&1 | tee -a "$LOG"
}

# 记录设备信息
run getstorageinfo
run getactiveslot

# 关键小 LUN 优先（含 boot / dtbo / recovery / 全部分区备份槽）
for lun in 4 1 2 3 5; do
    mkdir -p "$OUT/lun$lun"
    run rl "$OUT/lun$lun" --lun="$lun"
done

# 主盘：排除 userdata（111 GB）
mkdir -p "$OUT/lun0"
run rl "$OUT/lun0" --lun=0 --skip=userdata

echo "=== 完成 ===" | tee -a "$LOG"
du -sh "$OUT"/* 2>/dev/null | tee -a "$LOG"
