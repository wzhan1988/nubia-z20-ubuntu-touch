#!/usr/bin/env python3
"""Compare stock module CRC requirements to a candidate kernel build. Run on Linux/kmod."""
import argparse
import json
from pathlib import Path
import subprocess


def run(*args):
    return subprocess.run(args, check=True, text=True, capture_output=True).stdout.strip()


def load_exports(path):
    exports = {}
    for line in path.read_text().splitlines():
        if not line.strip():
            continue
        crc, symbol, owner, *_ = line.split()
        exports.setdefault(symbol, set()).add((int(crc, 16), owner))
    if not exports:
        raise ValueError('empty Module.symvers')
    return exports


def load_layout(path, nm):
    matches = [fields[0] for line in run(nm, str(path.resolve())).splitlines()
               if len(fields := line.split()) == 3 and fields[1:] == ['A', '__crc_module_layout']]
    if len(matches) != 1:
        raise ValueError('expected exactly one absolute __crc_module_layout symbol')
    return {'module_layout': {(int(matches[0], 16), 'kernel/module.o')}}


def inspect(path, exports, layout_only=False):
    counts = dict(matched=0, mismatched=0, missing=0, ambiguous=0)
    problems = []
    for line in run('modprobe', '--show-modversions', str(path.resolve())).splitlines():
        crc, symbol = line.split()
        if layout_only and symbol != 'module_layout':
            continue
        required = int(crc, 16)
        candidates = sorted(exports.get(symbol, ()))
        values = {c[0] for c in candidates}
        status = ('missing' if not values else 'mismatched' if required not in values
                  else 'ambiguous' if len(candidates) > 1 else 'matched')
        counts[status] += 1
        if status != 'matched':
            problems.append(dict(symbol=symbol, required=hex(required), status=status,
                                 candidates=[dict(crc=hex(c), owner=o) for c, o in candidates]))
    return dict(module=path.name, vermagic=run('modinfo', '-F', 'vermagic', str(path.resolve())),
                signer=run('modinfo', '-F', 'signer', str(path.resolve())),
                dependencies=run('modinfo', '-F', 'depends', str(path.resolve())),
                counts=counts, verdict=('no-crc-data' if not sum(counts.values()) else
                                       'incompatible' if any(counts[k] for k in ('missing', 'mismatched')) else
                                       'ambiguous' if counts['ambiguous'] else 'crc-only-match'),
                problems=problems)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('symvers', type=Path, help='Module.symvers, or kernel/module.o with --layout-only')
    parser.add_argument('modules', type=Path)
    parser.add_argument('--layout-only', action='store_true',
                        help='screen an ARM64 module.o before a complete kernel build')
    parser.add_argument('--nm', default='aarch64-linux-gnu-nm', help='nm for --layout-only')
    parser.add_argument('--require-crc-match', action='store_true',
                        help='exit 1 unless every module has a unique CRC match')
    args = parser.parse_args()
    exports = load_layout(args.symvers, args.nm) if args.layout_only else load_exports(args.symvers)
    paths = sorted(args.modules.glob('*.ko'))
    if not paths:
        parser.error('no .ko files in module directory')
    rows = [inspect(p, exports, args.layout_only) for p in paths]
    scope = 'module_layout only' if args.layout_only else 'Module.symvers exports'
    print(json.dumps(dict(scope=scope, note='Missing means absent from the candidate build exports, including exports of stock sibling modules not built in this candidate. CRC match does not demonstrate signature trust or loadability.', modules=rows), indent=2))
    if args.require_crc_match and any(row['verdict'] != 'crc-only-match' for row in rows):
        raise SystemExit(1)


if __name__ == '__main__':
    main()
