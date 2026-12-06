#!/usr/bin/env python3
"""Capture the NX627J gadget serial during its ~20 s lifetime.

The port appears ~20 s after power-on and disappears again shortly after
switch_root, so the reader must attach the moment the node exists and keep
re-attaching if the device re-enumerates.

usage: capture-gadget-serial.py SECONDS OUT.log [prompt_interval]
"""
import glob
import os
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
    prompt = float(sys.argv[3]) if len(sys.argv) > 3 else 4.0

    t0 = time.time()
    seen = None
    ser = None
    last_prompt = 0.0
    attached_at = None

    while time.time() - t0 < total:
        if ser is None:
            port = find_port()
            if port and port != seen:
                try:
                    ser = serial.Serial(port, 115200, timeout=0, exclusive=True)
                except Exception as e:
                    sys.stderr.write(f"open {port} failed: {e}\n")
                    ser = None
                    time.sleep(0.5)
                    continue
                seen = port
                attached_at = time.time() - t0
                banner = f"\n=== attached {port} at +{attached_at:.1f}s ===\n"
                sys.stderr.write(banner)
                out.write(banner.encode())
                last_prompt = time.time()
            else:
                time.sleep(0.2)
                continue

        try:
            r, _, _ = select.select([ser.fileno()], [], [], 0.5)
            if r:
                data = ser.read(4096)
                if data:
                    stamp = f"[+{time.time() - t0:.1f}s] ".encode()
                    out.write(stamp + data.replace(b"\n", b"\n" + stamp))
            elif time.time() - last_prompt > prompt:
                # A bare newline is enough to make the shell print its prompt and
                # to prove the line is still alive.
                ser.write(b"\n")
                last_prompt = time.time()
        except Exception as e:
            sys.stderr.write(f"lost {seen}: {e}\n")
            out.write(f"\n=== lost {seen} at +{time.time() - t0:.1f}s ===\n".encode())
            try:
                ser.close()
            except Exception:
                pass
            ser = None
            seen = None

    if ser is not None:
        try:
            ser.close()
        except Exception:
            pass
    out.close()
    sys.stderr.write("capture done\n")


if __name__ == "__main__":
    main()
