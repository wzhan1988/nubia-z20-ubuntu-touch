#!/usr/bin/env python3
"""Build the minimal mainline initramfs: audited busybox + mainline init only.

This deliberately does NOT reuse the Halium Android ramdisk as a base. That base
carries an /init that execs /lib/systemd/systemd, which does not exist inside a
mini ramdisk, so the kernel kills init before any reporting channel exists.
The /init here exists only to hand over to /bin/ut-main-init.

usage: build-mini-initramfs.py BUSYBOX UT-MAIN-INIT OUT.cpio.gz
"""
import gzip
import io
import sys
from pathlib import Path

INIT = b"""#!/bin/busybox sh
# rdinit target is /bin/ut-main-init; this file only covers a plain /init boot.
exec /bin/busybox sh /bin/ut-main-init
"""


class Cpio:
    def __init__(self):
        self.buf = io.BytesIO()
        self.ino = 1

    def _hdr(self, name, mode, size, nlink=1, rdev=0):
        name_b = name.encode() + b"\x00"
        fields = [self.ino, mode, 0, 0, nlink, 0, size, 0, 0, rdev >> 8,
                  rdev & 0xFF, len(name_b), 0]
        self.ino += 1
        self.buf.write(b"070701")
        for f in fields:
            self.buf.write(b"%08X" % f)
        self.buf.write(name_b)
        # The newc header is 110 bytes, which is not 4-aligned, so padding must
        # be computed over header + name, not over the name alone.
        pad = (-(110 + len(name_b))) % 4
        self.buf.write(b"\x00" * pad)

    def _data(self, data):
        self.buf.write(data)
        self.buf.write(b"\x00" * ((-len(data)) % 4))

    def dir(self, name, mode=0o040755):
        self._hdr(name, mode, 0, nlink=2)

    def file(self, name, data, mode=0o100755):
        self._hdr(name, mode, len(data))
        self._data(data)

    def symlink(self, name, target):
        t = target.encode()
        self._hdr(name, 0o120777, len(t))
        self._data(t)

    def finish(self):
        self._hdr("TRAILER!!!", 0, 0)
        return self.buf.getvalue()


def main():
    if len(sys.argv) not in (4, 5):
        raise SystemExit(__doc__)
    busybox = Path(sys.argv[1]).read_bytes()
    ut_init = Path(sys.argv[2]).read_bytes()
    out = Path(sys.argv[3])
    extra = Path(sys.argv[4]) if len(sys.argv) == 5 else None

    for name, blob in (("busybox", busybox), ("ut-main-init", ut_init)):
        if blob[:4] != b"\x7fELF" and name == "busybox":
            raise SystemExit("busybox is not an ELF binary")
        if not blob.startswith(b"#!") and name == "ut-main-init":
            raise SystemExit("ut-main-init is not a shell script")

    c = Cpio()
    c.dir("bin")
    c.dir("dev")
    c.dir("proc")
    c.dir("sys")
    c.dir("newroot")
    c.dir("run")
    c.file("bin/busybox", busybox)
    c.symlink("bin/sh", "busybox")
    c.file("bin/ut-main-init", ut_init)
    c.file("init", INIT)

    # Extra files land in /lib, which is where ut-main-init looks for the reporter
    # script, the shell unit and the APEX helper it injects into the new root.
    if extra is not None:
        c.dir("lib")
        for f in sorted(extra.iterdir()):
            if not f.is_file():
                continue
            mode = 0o100755 if f.stat().st_mode & 0o111 else 0o100644
            c.file(f"lib/{f.name}", f.read_bytes(), mode=mode)
            print(f"  + lib/{f.name} {mode:o}")

    raw = c.finish()
    out.write_bytes(gzip.compress(raw, 9, mtime=0))
    print(f"BUILT {out} {out.stat().st_size} bytes (cpio {len(raw)})")


if __name__ == "__main__":
    main()
