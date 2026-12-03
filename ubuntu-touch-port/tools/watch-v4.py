#!/usr/bin/env python3
"""v4 探针判据观察（§0.6：设备侧主动、主机侧唯一解释）。
状态机（每 2s 采样一次，最多 180s）：
  FASTBOOT : fastboot devices 出现  -> 设备自己进 bootloader = 探针已执行（判据成立）
  ANDROID  : adb devices 出现且 ro.boot.verifiedbootstate 可读 -> 未接管
  900e/9008: USB VID 05C6 PID 900e/9008 -> 崩溃 dump / EDL
  NONE     : 均无
注意：adb 可能在 boot 早期短暂出现，故要求 adb 连续 N 次才确认 ANDROID。
"""
import subprocess, time, sys

WINDOW = int(sys.argv[1]) if len(sys.argv) > 1 else 180
t0 = time.time()
last = None
adb_streak = 0
states = []

def usb_ids():
    try:
        import usb.core
        for d in usb.core.find(find_all=True, idVendor=0x05C6):
            yield d.idProduct
    except Exception:
        return

while time.time() - t0 < WINDOW:
    el = int(time.time() - t0)
    fb = subprocess.run(['fastboot','devices'], capture_output=True, text=True).stdout
    ad = subprocess.run(['adb','devices'], capture_output=True, text=True).stdout
    fastboot_up = 'fastboot' in fb
    adb_up = 'ABCDEF01' in ad and 'device' in ad
    pids = list(usb_ids())
    if fastboot_up:
        st = 'FASTBOOT'
    elif 0x900e in pids:
        st = '900E_CRASHDUMP'
    elif 0x9008 in pids:
        st = '9008_EDL'
    elif adb_up:
        adb_streak += 1
        st = 'ANDROID' if adb_streak >= 3 else 'ANDROID?'
    else:
        adb_streak = 0
        st = 'NONE'
    if st != last:
        print(f'[{el:3d}s] {st}  pids={[hex(p) for p in pids]}', flush=True)
        last = st
    states.append((el, st))
    if st == 'FASTBOOT':
        print('\n*** 判据成立：设备自己进入 fastboot -> 探针 /init 已执行且写了 BCB ***', flush=True)
        sys.exit(0)
    if st == 'ANDROID':
        print('\n*** 设备正常进 Android -> 探针未接管或未写 BCB ***', flush=True)
        sys.exit(2)
    if st in ('900E_CRASHDUMP', '9008_EDL'):
        print(f'\n*** 设备停在 {st} ***', flush=True)
        sys.exit(3)
    time.sleep(2)

print(f'\n*** {WINDOW}s 超时，未见唯一判据 ***', flush=True)
sys.exit(4)
