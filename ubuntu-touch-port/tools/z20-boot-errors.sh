#!/bin/bash
# 通过串口收集设备本次 boot 的异常打印，按出现次数分类统计。
# 用法: ./tools/z20-boot-errors.sh [等待秒数，默认 25]
# 输出:
#   MARK1 失败单元
#   MARK2 错误级日志（按次数排序，前 40 条）
#   MARK3 警告级日志（按次数排序，前 30 条）
# 原始输出同时保存到 /tmp/z20-boot-errors.log
set -u
cd "$(dirname "$0")/.." || exit 1
WAIT=${1:-25}
PY=./tools/edl-venv/bin/python

CMD='echo MARK1; systemctl --failed --no-pager 2>/dev/null | head -25;
echo MARK2; journalctl -b -p err -o cat --no-pager 2>/dev/null | sort | uniq -c | sort -rn | head -40;
echo MARK3; journalctl -b -p warning -o cat --no-pager 2>/dev/null | sort | uniq -c | sort -rn | head -30;
echo MARKEND'

$PY tools/z20-serial.py "$CMD" --wait "$WAIT" 2>&1 | tee /tmp/z20-boot-errors.log | sed -n '/MARK1/,$p'
