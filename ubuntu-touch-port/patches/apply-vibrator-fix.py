#!/usr/bin/env python3
"""aw8695 振动修复（NX627J，原厂 4.14.83 树）：

1. LED/timed_output 设备名 vibrator_aw8695 -> vibrator：
   hfd-service 的 sysfs 后端硬编码 /sys/class/leds/vibrator/{duration,state,activate}，
   节点名不匹配时会退化成 dummy vibrator（D-Bus 调用成功但马达不动作）。
2. vibrator_work 的 RAM 分支在 play_repeat_seq 前设置默认波形 1：
   原厂 play_repeat_seq 只设 RAM_LOOP 模式，不调用 set_repeat_wav_seq，
   导致播放空波形（手动 echo 1 > index 后可振动，已真机验证）。
"""
import sys

path = sys.argv[1]
with open(path) as f:
    src = f.read()
orig = src

src = src.replace('aw8695->to_dev.name = "vibrator_aw8695";',
                  'aw8695->to_dev.name = "vibrator";')
src = src.replace('aw8695->cdev.name = "vibrator_aw8695";',
                  'aw8695->cdev.name = "vibrator";')

anchor = 'aw8695_haptic_ram_vbat_comp(aw8695, true);\n'
inject = 'aw8695_haptic_set_repeat_wav_seq(aw8695, 1); /* ut: default waveform */\n'
if inject not in src:
    idx = src.find(anchor)
    if idx < 0:
        print('ANCHOR_NOT_FOUND', file=sys.stderr)
        sys.exit(1)
    line_start = src.rfind('\n', 0, idx) + 1
    indent = src[line_start:idx]
    src = src[:idx + len(anchor)] + indent + inject + src[idx + len(anchor):]

if src == orig:
    print('NO_CHANGE (already patched)')
else:
    with open(path, 'w') as f:
        f.write(src)
    print('PATCHED', path)
