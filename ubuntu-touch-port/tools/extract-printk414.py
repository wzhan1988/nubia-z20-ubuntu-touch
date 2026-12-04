#!/usr/bin/env python3
"""Carve contiguous arm64 LE Linux 4.14 printk records from a local dump.

Not a complete ring reconstruction: does not infer wrap, chronology, dump
identity, or boot outcome. Uses v4.14 kernel/printk/printk.c printk_log layout.
"""
import argparse
import mmap
from pathlib import Path
import re
import struct
import sys

HEADER = struct.Struct('<QHHHBB')
BANNER = re.compile(rb'Linux version 4\.14\.[0-9]+')


def records(data, offset):
    while offset + HEADER.size <= len(data):
        ts, length, text, dictionary, facility, flags = HEADER.unpack_from(data, offset)
        used = HEADER.size + text + dictionary
        if (not 0 <= length - used <= 7 or length % 4 or offset + length > len(data)
                or facility > 23 or not (text or dictionary)):
            break
        payload = data[offset + HEADER.size:offset + HEADER.size + text]
        yield ts, payload
        offset += length


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('dump', type=Path)
    parser.add_argument('--tail', type=int, default=3, help='show this many final records per run')
    parser.add_argument('--expect', help='require this exact substring in the matched boot banner')
    args = parser.parse_args()
    if not 0 <= args.tail <= 1000:
        parser.error('--tail must be 0–1000')
    found = False
    with args.dump.open('rb') as source:
        if not args.dump.stat().st_size:
            return 1
        with mmap.mmap(source.fileno(), 0, access=mmap.ACCESS_READ) as data:
            for match in BANNER.finditer(data):
                start = match.start() - HEADER.size
                if start < 0 or start % 4:
                    continue
                run = list(records(data, start))
                if len(run) < 3 or not run[0][1].startswith(match[0]):
                    continue
                banner = run[0][1].decode('ascii', errors='backslashreplace')
                if args.expect and args.expect not in banner:
                    continue
                found = True
                print(f'{args.dump.name}: offset={start:#x}, records={len(run)} (contiguous only)')
                print(banner)
                for ts, text in run[-args.tail:] if args.tail else ():
                    print(f'  {ts / 1e9:12.6f} {text.decode("ascii", errors="backslashreplace")!r}')
    if not found:
        print('No matching contiguous boot records; not evidence of a failed boot.', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
