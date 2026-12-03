#!/usr/bin/env python3
"""Minimal Sahara memory-debug client for NX627J crash dump (buffered USB reads).

Reading fewer bytes than an arriving 512B packet makes libusb throw "Overflow",
so all reads go through a >=4KB buffered reader.
"""
import sys, struct, time
import usb.core
import usb.util

VID, PID = 0x05C6, 0x900E
CMD_HELLO, CMD_HELLO_RESP, CMD_READ_DATA = 0x01, 0x02, 0x03
CMD_END_OF_IMAGE, CMD_DONE, CMD_DONE_RESP = 0x04, 0x05, 0x06
CMD_RESET = 0x07
CMD_MEMORY_DEBUG = 0x09
CMD_EXEC, CMD_EXEC_RESP, CMD_EXEC_STATUS = 0x10, 0x11, 0x13
CMD_CMD_READY = 0x0E


class Ep:
    def __init__(self, ep_in, ep_out):
        self.inp = ep_in
        self.out = ep_out
        self.buf = bytearray()

    def fill(self, want=0x10000):
        chunk = self.inp.read(want, timeout=20000)
        self.buf += bytes(chunk)
        return len(chunk)

    def take(self, n):
        while len(self.buf) < n:
            if self.fill(max(0x10000, n - len(self.buf))) == 0:
                break
        out = bytes(self.buf[:n])
        del self.buf[:n]
        return out

    def write(self, data):
        self.out.write(data, timeout=10000)


def open_dev():
    dev = usb.core.find(idVendor=VID, idProduct=PID)
    if dev is None:
        raise SystemExit("device 05c6:900e not found")
    dev.set_configuration()
    cfg = dev.get_active_configuration()
    intf = cfg[(0, 0)]
    ep_in = [e for e in intf if usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_IN][0]
    ep_out = [e for e in intf if usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_OUT][0]
    return dev, Ep(ep_in, ep_out)


def main():
    limit_mb = int(sys.argv[1]) if len(sys.argv) > 1 else 512
    out = sys.argv[2] if len(sys.argv) > 2 else "/tmp/sahara-ram.bin"
    dev, ep = open_dev()
    hello = ep.take(0x30)
    cmd, length, ver, minver, maxlen, mode = struct.unpack("<IIIIII", hello[:24])
    print(f"HELLO cmd=0x{cmd:x} ver={ver} mode={mode} maxlen={maxlen}", flush=True)
    if cmd != CMD_HELLO:
        raise SystemExit("not HELLO")
    ep.write(struct.pack("<IIIIIIIIIIII", CMD_HELLO_RESP, 0x30, ver, minver, maxlen, mode, 0, 0, 0, 0, 0, 0))
    print("HELLO_RESP sent", flush=True)
    if mode != 2:
        print("not memory-debug mode")
        return
    regions = []
    while True:
        hdr = ep.take(8)
        if len(hdr) < 8:
            print("no more packets")
            return
        c, l = struct.unpack("<II", hdr)
        body = ep.take(l - 8) if l > 8 else b""
        print(f"pkt cmd=0x{c:x} len=0x{l:x}", flush=True)
        if c == CMD_MEMORY_DEBUG:
            for i in range(0, len(body), 24):
                addr, ln, mt = struct.unpack("<QQQ", body[i:i + 24])
                regions.append((addr, ln, mt))
                print(f"  region 0x{addr:012x} len 0x{ln:x} ({ln/1048576:.1f} MiB) type {mt}")
            break
        if c in (CMD_DONE, CMD_CMD_READY, CMD_EXEC, CMD_EXEC_RESP):
            if c in (CMD_EXEC, CMD_EXEC_RESP):
                continue
            break
    if not regions:
        print("no regions -> abort")
        return
    base = min(r[0] for r in regions)
    size = limit_mb * 1048576
    print(f"dumping 0x{base:x} .. 0x{base+size:x} ({limit_mb} MiB) -> {out}", flush=True)
    with open(out, "wb") as fh:
        done = 0
        chunk = 0x100000
        while done < size:
            n = min(chunk, size - done)
            ep.write(struct.pack("<II", CMD_READ_DATA, 0x14) + struct.pack("<IQQ", 0, base + done, n))
            data = ep.take(n)
            fh.write(data)
            done += len(data)
            print(f"\r  {done/1048576:.1f} MiB", end="", flush=True)
            if len(data) != n:
                print(f"\n  short read {len(data)}/{n}, stop")
                break
    print("\ndone")
    try:
        ep.write(struct.pack("<II", CMD_RESET, 8))
        print("RESET sent")
    except Exception as e:
        print("reset err", e)


if __name__ == "__main__":
    main()
