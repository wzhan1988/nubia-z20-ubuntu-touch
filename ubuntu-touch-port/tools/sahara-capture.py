#!/usr/bin/env python3
"""Capture whatever the NX627J Sahara memory-debug device streams after HELLO_RESP."""
import sys, struct, time
import usb.core, usb.util

VID, PID = 0x05C6, 0x900E
out = sys.argv[1] if len(sys.argv) > 1 else "/tmp/sahara-stream.bin"
max_mb = int(sys.argv[2]) if len(sys.argv) > 2 else 256


def try_handshake():
    dev = usb.core.find(idVendor=VID, idProduct=PID)
    if dev is None:
        return None
    try:
        dev.set_configuration()
    except Exception:
        pass
    cfg = dev.get_active_configuration()
    intf = cfg[(0, 0)]
    ep_in = [e for e in intf if usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_IN][0]
    ep_out = [e for e in intf if usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_OUT][0]
    try:
        hello = bytes(ep_in.read(0x1000, timeout=3000))
    except Exception as e:
        print("  hello fail:", e)
        return None
    if len(hello) < 0x30:
        print("  hello short", len(hello))
        return None
    cmd, length, ver, minver, maxlen, mode = struct.unpack("<IIIIII", hello[:24])
    print(f"  HELLO cmd=0x{cmd:x} ver={ver} mode={mode} maxlen={maxlen} extra={len(hello)-0x30}B")
    if cmd != 0x01:
        return None
    ep_out.write(struct.pack("<IIIIIIIIIIII", 0x02, 0x30, ver, minver, maxlen, mode, 0, 0, 0, 0, 0, 0), timeout=5000)
    print("  HELLO_RESP sent")
    return ep_in, ep_out


for attempt in range(8):
    print(f"attempt {attempt}: reset")
    try:
        d = usb.core.find(idVendor=VID, idProduct=PID)
        if d:
            d.reset()
    except Exception as e:
        print("  reset err", e)
    time.sleep(6)
    r = try_handshake()
    if r:
        break
else:
    raise SystemExit("handshake failed")

ep_in, ep_out = r
total = 0
limit = max_mb * 1048576
t0 = time.time()
with open(out, "wb") as fh:
    while total < limit:
        try:
            chunk = bytes(ep_in.read(0x10000, timeout=4000))
        except usb.core.USBTimeoutError:
            print(f"\n  timeout after {total/1048576:.2f} MiB, {time.time()-t0:.1f}s")
            break
        except Exception as e:
            print("\n  err", e)
            break
        if not chunk:
            break
        fh.write(chunk)
        total += len(chunk)
        if total % (4 * 1048576) < 0x10000:
            print(f"\r  {total/1048576:.1f} MiB", end="", flush=True)
print(f"\ncaptured {total} bytes -> {out}")
