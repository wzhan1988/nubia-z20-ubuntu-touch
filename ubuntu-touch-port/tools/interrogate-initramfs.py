#!/usr/bin/env python3
"""Attach to the NX627J gadget serial and run a fixed quiz on the shell there.

The nomount image keeps PID 1 in the initramfs and spawns `sh -i` on /dev/ttyGS0,
so this is the only outside view of a boot that dies right after switch_root.

usage: interrogate-initramfs.py SECONDS OUT.log COMMAND_FILE
"""
import glob
import select
import sys
import time

import serial


def find_port():
    cands = sorted(glob.glob("/dev/cu.usbmodem*"))
    return cands[0] if cands else None


def main():
    total = float(sys.argv[1])
    out = open(sys.argv[2], "wb", buffering=0)
    cmds = [l for l in open(sys.argv[3]).read().splitlines() if l.strip()]

    t0 = time.time()
    ser = None
    seen = None
    pending = list(cmds)
    next_send = t0 + 6.0   # give the device time to print its banner
    last_rx = t0

    def emit(tag, data=b""):
        stamp = f"[+{time.time() - t0:6.1f}s] ".encode()
        for line in (data or b"").splitlines() or [b""]:
            out.write(stamp + line + b"\n")

    while time.time() - t0 < total:
        if ser is None:
            port = find_port()
            if not port:
                time.sleep(0.2)
                continue
            try:
                ser = serial.Serial(port, 115200, timeout=0, exclusive=True)
            except Exception as e:
                sys.stderr.write(f"open {port} failed: {e}\n")
                time.sleep(0.4)
                continue
            seen = port
            emit("attached", f"=== attached {port} ===".encode())
            last_rx = time.time()
            # Commands are timed from attach, not from launch: the port only exists
            # ~20 s after power-on and nothing would hear an earlier write.
            next_send = time.time() + 8.0

        try:
            r, _, _ = select.select([ser.fileno()], [], [], 0.3)
            if r:
                data = ser.read(8192)
                if data:
                    emit("rx", data)
                    last_rx = time.time()
            elif pending and time.time() >= next_send:
                cmd = pending.pop(0)
                emit("tx", f">>> {cmd}".encode())
                ser.write(cmd.encode() + b"\n")
                next_send = time.time() + 2.0
        except Exception as e:
            emit("lost", f"=== lost {seen}: {e} ===".encode())
            try:
                ser.close()
            except Exception:
                pass
            ser = None
            seen = None
            time.sleep(0.3)

    if ser is not None:
        try:
            ser.close()
        except Exception:
            pass
    out.close()
    sys.stderr.write("interrogate done\n")


def next_rx_guard():
    return time.time()


if __name__ == "__main__":
    main()
