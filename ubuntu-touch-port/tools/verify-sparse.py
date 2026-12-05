#!/usr/bin/env python3
"""Check an Android sparse image against the raw image it was made from.

Written because the first sparse conversion was flashed without ever being read
back: the device then failed to mount the root filesystem, and the converter is
the only unaudited link in that chain. Compares chunk by chunk, so it needs no
extra disk space.
"""
import struct
import sys

RAW, FILL, DONT_CARE = 0xCAC1, 0xCAC2, 0xCAC3


def main():
    raw_path, simg_path = sys.argv[1], sys.argv[2]
    simg = open(simg_path, 'rb').read()
    magic, major, minor, fhdr, chdr, blk, tblks, tchunks, csum = \
        struct.unpack_from('<IHHHHIIII', simg, 0)
    print('header magic %#x major %d blk %d total_blks %d chunks %d'
          % (magic, major, blk, tblks, tchunks))
    if magic != 0xed26ff3a:
        print('FAIL bad magic')
        return 1
    raw = open(raw_path, 'rb')
    pos = fhdr
    cur = 0
    problems = 0
    for i in range(tchunks):
        typ, _res, csz, tsz = struct.unpack_from('<HHII', simg, pos)
        pos += chdr
        start = cur * blk
        if typ == RAW:
            length = csz * blk
            payload = simg[pos:pos + length]
            pos += length
            if len(payload) != length or tsz != chdr + length:
                print('FAIL truncated raw chunk %d at block %d' % (i, cur))
                problems += 1
                break
            raw.seek(start)
            ref = raw.read(length)
            if ref != payload:
                for k in range(0, length, blk):
                    if ref[k:k + blk] != payload[k:k + blk]:
                        print('FAIL raw chunk %d differs at block %d'
                              % (i, cur + k // blk))
                        problems += 1
                        break
                break
        elif typ == FILL:
            val = struct.unpack_from('<I', simg, pos)[0]
            pos += 4
            if tsz != chdr + 4:
                print('FAIL fill chunk %d has bad size field' % i)
                problems += 1
                break
            raw.seek(start)
            ref = raw.read(csz * blk)
            if ref != struct.pack('<I', val) * (csz * blk // 4):
                print('FAIL fill chunk %d at block %d' % (i, cur))
                problems += 1
                break
        elif typ == DONT_CARE:
            if tsz != chdr:
                print('FAIL dont-care chunk %d has bad size field' % i)
                problems += 1
                break
        else:
            print('FAIL unknown chunk type %#x at chunk %d' % (typ, i))
            problems += 1
            break
        cur += csz
    print('blocks accounted %d / %d, chunks %d, problems %d'
          % (cur, tblks, tchunks, problems))
    if cur != tblks:
        print('FAIL block count mismatch')
        problems += 1
    print('RESULT', 'OK' if problems == 0 else 'CORRUPT')
    return 0 if problems == 0 else 1


if __name__ == '__main__':
    sys.exit(main())
