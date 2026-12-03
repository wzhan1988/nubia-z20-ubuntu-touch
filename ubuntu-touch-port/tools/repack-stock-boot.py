#!/usr/bin/env python3
"""以原厂 boot.img 为模板，只替换 ramdisk 段，其余字节完全保留。

用法: repack-stock-boot.py <stock_boot.img> <new_ramdisk> <out.img>
"""
import struct
import sys


def pages(n, pg):
    return (n + pg - 1) // pg


def main():
    stock, new_rd_path, out = sys.argv[1], sys.argv[2], sys.argv[3]
    d = bytearray(open(stock, 'rb').read())
    assert d[:8] == b'ANDROID!', 'not an android boot image'

    ks, ka = struct.unpack('<II', d[8:16])
    rs, ra = struct.unpack('<II', d[16:24])
    ss, sa = struct.unpack('<II', d[24:32])
    pg = struct.unpack('<I', d[36:40])[0]
    hv = struct.unpack('<I', d[40:44])[0]
    rds, rdo = struct.unpack('<IQ', d[1632:1644])
    dtbs = struct.unpack('<I', d[1648:1652])[0]
    print(f'stock: hv={hv} pg={pg} kernel={ks} ramdisk={rs} second={ss} rdto={rds} dtb={dtbs}')

    off_k = pg
    off_rd = off_k + pages(ks, pg) * pg
    off_ss = off_rd + pages(rs, pg) * pg
    off_rdto = off_ss + pages(ss, pg) * pg
    off_dtb = off_rdto + pages(rds, pg) * pg

    new_rd = open(new_rd_path, 'rb').read()
    print(f'new ramdisk: {len(new_rd)} bytes')

    # 头部只改 ramdisk_size
    hdr = bytearray(d[:pg])
    struct.pack_into('<I', hdr, 16, len(new_rd))

    body = bytearray()
    body += d[off_k:off_k + ks]
    body += b'\0' * (pages(ks, pg) * pg - ks)

    body += new_rd
    body += b'\0' * (pages(len(new_rd), pg) * pg - len(new_rd))

    if ss:
        body += d[off_ss:off_ss + ss]
        body += b'\0' * (pages(ss, pg) * pg - ss)
    if rds:
        body += d[off_rdto:off_rdto + rds]
        body += b'\0' * (pages(rds, pg) * pg - rds)
    if dtbs:
        body += d[off_dtb:off_dtb + dtbs]
        body += b'\0' * (pages(dtbs, pg) * pg - dtbs)

    result = bytes(hdr) + bytes(body)
    open(out, 'wb').write(result)
    print(f'wrote {out}: {len(result)} bytes (stock was {len(d)})')


if __name__ == '__main__':
    main()
