#!/usr/bin/env python3
"""Z20 串口控制台（直接 root shell，无需登录）。

用法：
    <venv-python> z20-serial.py 'cmd1; cmd2' [--wait 5]

- 端口自动选择 /dev/cu.usbmodem*（编号会随 USB 枚举变化，不要写死）。
- 115200 8N1；输出会混有内核日志与命令回显，属正常现象。
- --wait 控制读完最后一条输出后继续等待的秒数（默认 4）。
"""

import glob
import sys
import time

import serial

args = sys.argv[1:]
wait = 4.0
if '--wait' in args:
    i = args.index('--wait')
    wait = float(args[i + 1])
    del args[i:i + 2]

cmd = ' '.join(args)

ports = sorted(glob.glob('/dev/cu.usbmodem*'))
if not ports:
    sys.exit('no /dev/cu.usbmodem* serial device found')
port = ports[-1]

ser = serial.Serial(port, 115200, timeout=0.3)
time.sleep(0.3)
ser.reset_input_buffer()

if cmd:
    ser.write(('\n' + cmd + '\n').encode())

t0 = time.time()
buf = b''
while time.time() - t0 < wait:
    data = ser.read(4096)
    if data:
        buf += data
        t0 = time.time()

ser.close()
sys.stdout.write(buf.decode('utf-8', 'replace'))
