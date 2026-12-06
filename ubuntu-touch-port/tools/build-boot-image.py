#!/usr/bin/env python3
"""Pack an Android boot image (header v2) from explicit inputs.

Written because the build host used by the rest of the toolchain is not always
reachable, while the packing step is pure arithmetic and must never be guessed.
Layout mirrors the device's own factory boot (backup/images/lun4/boot.bin):
header page, kernel, ramdisk, recovery_dtbo, dtb -- each page aligned.

usage: build-boot-image.py KERNEL RAMDISK DTB RECOVERY_DTBO CMDLINE_FILE OUT
"""
import struct
import sys
from pathlib import Path

PAGE = 4096
KERNEL_ADDR = 0x00008000
RAMDISK_ADDR = 0x01000000
TAGS_ADDR = 0x00000100
DTB_ADDR = 0x01F00000
OS_VERSION = 0x16000162  # Android 11, matching the factory image


def pad(n, page=PAGE):
    return (n + page - 1) // page * page


def build(kernel, ramdisk, dtb, dtbo, cmdline, out):
    cmdline = cmdline.replace("\n", " ").replace("\r", " ").strip()
    cb = cmdline.encode()
    if len(cb) >= 512:
        raise SystemExit(f"cmdline too long: {len(cb)} bytes")

    hdr = bytearray(PAGE)
    struct.pack_into("<8s10I", hdr, 0,
                     b"ANDROID!",
                     len(kernel), KERNEL_ADDR,
                     len(ramdisk), RAMDISK_ADDR,
                     0, 0,                       # second stage: unused
                     TAGS_ADDR, PAGE,
                     2,                          # header v2
                     OS_VERSION)
    hdr[48:64] = b"\x00" * 16
    hdr[64:64 + len(cb)] = cb

    koff = PAGE
    roff = koff + pad(len(kernel))
    doff = roff + pad(len(ramdisk))
    toff = doff + pad(len(dtbo))

    struct.pack_into("<I", hdr, 1632, len(dtbo))
    struct.pack_into("<Q", hdr, 1636, doff)
    struct.pack_into("<I", hdr, 1644, 1660)
    struct.pack_into("<I", hdr, 1648, len(dtb))
    struct.pack_into("<Q", hdr, 1652, DTB_ADDR)
    # id[] stays zero: no signing key is carried and ABL does not need it here.

    blob = bytearray()
    blob += hdr
    blob += kernel + b"\x00" * (pad(len(kernel)) - len(kernel))
    blob += ramdisk + b"\x00" * (pad(len(ramdisk)) - len(ramdisk))
    blob += dtbo + b"\x00" * (pad(len(dtbo)) - len(dtbo))
    blob += dtb + b"\x00" * (pad(len(dtb)) - len(dtb))

    if len(blob) != toff + pad(len(dtb)):
        raise SystemExit("internal size mismatch")
    out.write_bytes(bytes(blob))
    print(f"PACKED {out} {len(blob)} bytes")
    print(f"  kernel   {len(kernel):>9} @ 0x{koff:x}")
    print(f"  ramdisk  {len(ramdisk):>9} @ 0x{roff:x}")
    print(f"  dtbo     {len(dtbo):>9} @ 0x{doff:x}")
    print(f"  dtb      {len(dtb):>9} @ 0x{toff:x}")
    print(f"  cmdline  {len(cb):>9} bytes")


if __name__ == "__main__":
    if len(sys.argv) != 7:
        raise SystemExit(__doc__)
    k, r, d, t, c, o = (Path(a) for a in sys.argv[1:])
    build(k.read_bytes(), r.read_bytes(), d.read_bytes(), t.read_bytes(),
          c.read_text(), o)
