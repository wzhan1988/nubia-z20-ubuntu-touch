#!/bin/sh
# Repack an existing Ubuntu Touch initramfs so it also carries the Android
# namespace preparation unit (vendor mount, firmware bind, container binder).
#
# Kept out of the default boot build on purpose: the pinned initramfs archives
# are hash-checked, so this is a separate, explicit step applied to a copy.
# Repacking is deterministic (owner 0:0, mtime 0, sorted, gzip -n -9).
#
# Usage: repack-ut-initramfs-with-prep.sh <in.cpio.gz> <out.cpio.gz>
set -eu

die() { printf 'repack-ut-initramfs-with-prep: %s\n' "$*" >&2; exit 1; }

[ "$#" = 2 ] || die "usage: $0 <in.cpio.gz> <out.cpio.gz>"
in=$1 out=$2
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)

[ -f "$in" ] || die "no input archive: $in"
[ ! -e "$out" ] || die "refusing to overwrite existing output: $out"
command -v cpio >/dev/null || die "cpio not found"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT INT HUP TERM
root=$work/root
mkdir -p "$root"

# --no-absolute-filenames: never let a crafted archive write outside the tree.
( cd "$root" && gzip -dc "$in" | cpio -idm --quiet --no-absolute-filenames ) || die "extract failed"
[ -f "$root/init" ] || die "archive has no /init, not an initramfs we recognise"

sh "$here/install-ut-prepare-unit.sh" "$root" >"$work/install.log" || {
    sed -n '1,20p' "$work/install.log" >&2
    die "installer failed"
}

# Deterministic repack, matching tools/build-ut-ram-pid1.sh.
find "$root" -exec touch -h -d @0 {} + 2>/dev/null || die "touch failed"
( cd "$root" && find . -print0 | sort -z |
  cpio --quiet --null --reproducible -o -H newc --owner=0:0 | gzip -n -9 ) >"$work/repacked.gz" ||
    die "repack failed"

# Verify the added paths really are inside the new archive.
found=$(cd "$root" && gzip -dc "$work/repacked.gz" | cpio -t --quiet 2>/dev/null |
        grep -cE '^(\./)?(usr/bin/ut-prepare-android-namespace\.sh|usr/bin/patch-ut-lxc-config\.sh|usr/lib/systemd/system/ut-prepare-android-namespace\.service|etc/systemd/system/sysinit\.target\.wants/ut-prepare-android-namespace\.service)$')
[ "$found" = 4 ] || die "expected 4 installed paths in repacked archive, found $found"

cp "$work/repacked.gz" "$out" || die "cannot write $out"
cmp -s "$work/repacked.gz" "$out" || die "copy mismatch"
printf 'repacked %s -> %s\n' "$in" "$out"
printf 'size %s bytes\n' "$(stat -c %s "$out" 2>/dev/null || wc -c <"$out")"
sha256sum "$out"
