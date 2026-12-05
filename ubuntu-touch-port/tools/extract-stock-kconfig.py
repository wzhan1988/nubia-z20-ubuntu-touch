#!/usr/bin/env python3
"""Extract the kernel config embedded in an Android boot image (CONFIG_IKCONFIG).

Locates the IKCFG_ST/IKCFG_ED markers, gunzips the payload between them and
writes the resulting .config.  Read-only: never modifies the input image.

Usage: extract-stock-kconfig.py <boot.img> [out.config]
"""
import gzip
import hashlib
import sys
from pathlib import Path

START = b"IKCFG_ST"
END = b"IKCFG_ED"


def main(argv):
    if len(argv) not in (2, 3):
        sys.exit(__doc__)
    src = Path(argv[1])
    dst = Path(argv[2]) if len(argv) == 3 else Path("stock.config")
    data = src.read_bytes()
    start = data.find(START)
    end = data.find(END, start + len(START))
    if start < 0 or end < 0:
        sys.exit("no IKCFG markers in %s (CONFIG_IKCONFIG likely disabled)" % src)
    blob = data[start + len(START):end]
    cfg = gzip.decompress(blob)
    dst.write_bytes(cfg)
    print("image      %s  sha256=%s" % (src, hashlib.sha256(data).hexdigest()))
    print("markers    %d..%d  blob=%d bytes" % (start, end, len(blob)))
    print("blob       sha256=%s" % hashlib.sha256(blob).hexdigest())
    print("config     %s  bytes=%d sha256=%s" % (dst, len(cfg), hashlib.sha256(cfg).hexdigest()))
    first = cfg.decode("utf-8", "replace").splitlines()[:3]
    for line in first:
        print("header    ", line)


if __name__ == "__main__":
    main(sys.argv)
