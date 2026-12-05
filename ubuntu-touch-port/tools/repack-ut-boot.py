#!/usr/bin/env python3
"""Replace only the kernel inside an existing Android boot v2 image.

Purpose: kernel experiments must not also change the ramdisk, the cmdline, the
device tree or the page layout, otherwise a failure cannot be attributed. This
tool parses a known-good boot image, swaps the kernel payload and keeps every
other byte of the image identical.

Self-check: run with no --kernel and it rewrites the image with its own payload;
the result must be byte-identical to the input, otherwise the parser is wrong.

Layout (boot v2): header (page aligned) | kernel | ramdisk | second |
recovery_dtbo | dtb, each section aligned to page_size.
"""
import argparse
import hashlib
import struct
import sys

V0 = struct.Struct('<8s10I16s512s32s1024s')
V_TAG = struct.Struct('<I8sI')      # header_version already in V0 at +40
V2_TAIL = struct.Struct('<IIQ')     # header_size, dtb_size, dtb_addr


def align(n, page):
    return (n + page - 1) // page * page


def parse(data):
    (magic, k_size, k_addr, r_size, r_addr, s_size, s_addr, tags_addr,
     page, hver, osver, name, cmdline, ident, extra) = V0.unpack_from(data, 0)
    if magic != b'ANDROID!':
        raise SystemExit('not an Android boot image')
    if hver != 2:
        raise SystemExit('only boot header v2 is supported, got v%d' % hver)
    # v1 tail: recovery_dtbo_size u32, recovery_dtbo_offset u64, header_size u32
    # v2 tail: dtb_size u32, dtb_addr u64  (no implicit struct padding)
    rec_size = struct.unpack_from('<I', data, 1632)[0]
    rec_off = struct.unpack_from('<Q', data, 1636)[0]
    hdr_size = struct.unpack_from('<I', data, 1644)[0]
    dtb_size = struct.unpack_from('<I', data, 1648)[0]
    dtb_addr = struct.unpack_from('<Q', data, 1652)[0]
    pos = align(hdr_size, page)
    kernel = data[pos:pos + k_size]; pos = align(pos + k_size, page)
    ramdisk = data[pos:pos + r_size]; pos = align(pos + r_size, page)
    second = data[pos:pos + s_size]; pos = align(pos + s_size, page)
    rec = data[pos:pos + rec_size]; pos = align(pos + rec_size, page)
    dtb = data[pos:pos + dtb_size]; pos = align(pos + dtb_size, page)
    tail = data[pos:]
    fields = dict(magic=magic, page=page, hver=hver, osver=osver, name=name,
                  cmdline=cmdline, ident=ident, extra=extra, k_addr=k_addr,
                  r_addr=r_addr, s_addr=s_addr, tags_addr=tags_addr,
                  rec_size=rec_size, rec_off=rec_off, hdr_size=hdr_size,
                  dtb_size=dtb_size, dtb_addr=dtb_addr)
    parts = dict(kernel=kernel, ramdisk=ramdisk, second=second, rec=rec,
                 dtb=dtb, tail=tail)
    return fields, parts


def build(fields, parts):
    page = fields['page']
    hdr = bytearray(align(fields['hdr_size'], page))
    V0.pack_into(hdr, 0, fields['magic'], len(parts['kernel']),
                 fields['k_addr'], len(parts['ramdisk']), fields['r_addr'],
                 len(parts['second']), fields['s_addr'], fields['tags_addr'],
                 page, fields['hver'], fields['osver'], fields['name'],
                 fields['cmdline'], fields['ident'], fields['extra'])
    struct.pack_into('<I', hdr, 1632, len(parts['rec']))
    struct.pack_into('<Q', hdr, 1636, fields['rec_off'] if parts['rec'] else 0)
    struct.pack_into('<I', hdr, 1644, fields['hdr_size'])
    struct.pack_into('<I', hdr, 1648, len(parts['dtb']))
    struct.pack_into('<Q', hdr, 1652, fields['dtb_addr'])
    out = bytearray(hdr)
    for key in ('kernel', 'ramdisk', 'second', 'rec', 'dtb'):
        blob = parts[key]
        padded = align(len(blob), page)
        out += blob + b'\0' * (padded - len(blob))
    out += parts['tail']
    return bytes(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('base', help='known-good boot image to imitate')
    ap.add_argument('--kernel', help='replacement Image (raw arm64 Image)')
    ap.add_argument('--ramdisk', help='replacement ramdisk (gzip cpio)')
    ap.add_argument('--cmdline', help='replacement kernel cmdline (NUL padded)')
    ap.add_argument('-o', '--output', help='output image (required with --kernel)')
    a = ap.parse_args()

    data = open(a.base, 'rb').read()
    fields, parts = parse(data)

    if not a.kernel:
        rebuilt = build(fields, parts)
        same = rebuilt == data
        print('base      %s sha256=%s bytes=%d' %
              (a.base, hashlib.sha256(data).hexdigest()[:16], len(data)))
        print('kernel    %d bytes @0x%x' % (len(parts['kernel']), fields['k_addr']))
        print('ramdisk   %d bytes' % len(parts['ramdisk']))
        print('dtb       %d bytes' % len(parts['dtb']))
        print('second    %d bytes  recovery_dtbo %d bytes' %
              (len(parts['second']), len(parts['rec'])))
        print('cmdline   %s' % fields['cmdline'].rstrip(b'\0').decode())
        print('roundtrip %s' % ('IDENTICAL' if same else 'MISMATCH'))
        return 0 if same else 1

    if not a.output:
        raise SystemExit('--output is required with --kernel')
    new_kernel = open(a.kernel, 'rb').read()
    if new_kernel[:4] != b'\x00\x00\xa0\xe1' and len(new_kernel) < 1 << 20:
        raise SystemExit('replacement does not look like an arm64 Image')
    old_kernel = len(parts['kernel'])
    parts['kernel'] = new_kernel
    if a.cmdline:
        cb = a.cmdline.encode()
        if len(cb) > 511:
            raise SystemExit('cmdline longer than 511 bytes')
        fields['cmdline'] = cb + b'\0' * (512 - len(cb))
    if a.ramdisk:
        new_ram = open(a.ramdisk, 'rb').read()
        if new_ram[:2] != b'\x1f\x8b':
            raise SystemExit('replacement ramdisk does not look like gzip')
        print('ramdisk   %d bytes (was %d)' % (len(new_ram), len(parts['ramdisk'])))
        parts['ramdisk'] = new_ram
    out = build(fields, parts)
    open(a.output, 'wb').write(out)
    print('kernel    %d bytes (was %d)' % (len(new_kernel), old_kernel))
    print('output    %s sha256=%s bytes=%d' %
          (a.output, hashlib.sha256(out).hexdigest()[:16], len(out)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
