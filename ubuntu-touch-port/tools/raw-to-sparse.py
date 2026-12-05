#!/usr/bin/env python3
"""Wrap a raw disk image in the Android sparse format.

Why: this host's fastboot fails with "Failed reading from system" on files larger
than 4 GiB because it addresses the payload with 32-bit offsets. Sparse images are
sent chunk by chunk, so the limit disappears, and ext4's empty space collapses to
fill/don't-care chunks that travel much faster.

Format: 28-byte file header, then 12-byte chunk headers, all little endian.
"""
import argparse
import struct
import sys

MAGIC = 0xed26ff3a
RAW, FILL, DONT_CARE = 0xCAC1, 0xCAC2, 0xCAC3
BLOCK = 4096
MAX_CHUNK_BLOCKS = 1 << 20          # 4 MiB per chunk, keeps headers small


def chunks(data):
    total = len(data) // BLOCK
    i = 0
    while i < total:
        block = data[i * BLOCK:(i + 1) * BLOCK]
        if block == b'\0' * BLOCK:
            run = 1
            while (i + run < total and run < MAX_CHUNK_BLOCKS
                   and data[(i + run) * BLOCK:(i + run + 1) * BLOCK] == b'\0' * BLOCK):
                run += 1
            if i + run == total:
                # Trailing zeros need not be written at all.
                yield (DONT_CARE, run, None)
                return
            yield (DONT_CARE, run, None)
            i += run
            continue
        if block == b'\xff' * BLOCK:
            run = 1
            while (i + run < total and run < MAX_CHUNK_BLOCKS
                   and data[(i + run) * BLOCK:(i + run + 1) * BLOCK] == b'\xff' * BLOCK):
                run += 1
            yield (FILL, run, 0xffffffff)
            i += run
            continue
        run = 1
        while (i + run < total and run < MAX_CHUNK_BLOCKS
               and data[(i + run) * BLOCK:(i + run + 1) * BLOCK] not in
               (b'\0' * BLOCK, b'\xff' * BLOCK)):
            run += 1
        yield (RAW, run, data[i * BLOCK:(i + run) * BLOCK])
        i += run


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('raw')
    ap.add_argument('out')
    a = ap.parse_args()

    data = open(a.raw, 'rb').read()
    if len(data) % BLOCK:
        data += b'\0' * (BLOCK - len(data) % BLOCK)
    parts = list(chunks(data))
    total_blocks = len(data) // BLOCK
    with open(a.out, 'wb') as f:
        f.write(struct.pack('<IHHHHIIII', MAGIC, 1, 0, 28, 12, BLOCK,
                            total_blocks, len(parts), 0))
        for kind, blocks, extra in parts:
            if kind == RAW:
                f.write(struct.pack('<HHII', kind, 0, blocks, 12 + blocks * BLOCK))
                f.write(extra)
            elif kind == DONT_CARE:
                f.write(struct.pack('<HHII', kind, 0, blocks, 12))
            else:
                f.write(struct.pack('<HHII', kind, 0, blocks, 16))
                f.write(struct.pack('<I', extra))
    print('raw    %d bytes (%d blocks)' % (len(data), total_blocks))
    print('sparse %d bytes, %d chunks' % (__import__('os').path.getsize(a.out), len(parts)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
