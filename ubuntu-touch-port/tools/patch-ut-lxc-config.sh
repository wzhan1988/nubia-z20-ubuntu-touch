#!/bin/sh
# Add the missing binder device to Ubuntu Touch's Android container config.
#
# Ubuntu Touch's /var/lib/lxc/android/config only binds /dev/binderfs (marked
# optional). The NX627J candidate kernel has no binderfs, so LXC silently skips
# that entry and the container ends up with no binder node at all: Android's
# servicemanager cannot start, without a clear error.
#
# This script appends a plain /dev/binder bind entry instead. It is idempotent,
# refuses to touch a file that does not look like the UT container config, and
# only edits a writable copy (e.g. a RAM-backed root or a mounted image).
#
# Usage: patch-ut-lxc-config.sh <root-dir> [--dry-run]
#   <root-dir>  directory that contains var/lib/lxc/android/config
set -eu

die() { printf 'patch-ut-lxc-config: %s\n' "$*" >&2; exit 1; }

[ "$#" -ge 1 ] || die "usage: $0 <root-dir> [--dry-run]"
root=$1
dry=${2:-}
cfg=$root/var/lib/lxc/android/config

[ -f "$cfg" ] || die "no container config at $cfg"
grep -qx 'lxc.mount.entry = tmpfs dev tmpfs nosuid,mode=0755 0 0' "$cfg" ||
    die "unexpected config layout, refusing to modify $cfg"

entry='lxc.mount.entry = /dev/binder dev/binder none bind,create=file 0 0'
before=$(sha256sum "$cfg" | cut -d' ' -f1)

if grep -qE '^[[:space:]]*lxc\.mount\.entry[[:space:]]*=[[:space:]]*/dev/binder([[:space:]]|$)' "$cfg"; then
    printf 'binder entry already present, nothing to do\n'
    printf 'config sha256 %s\n' "$before"
    exit 0
fi

[ -w "$cfg" ] || die "$cfg is not writable (patch a writable copy)"
[ "$dry" != --dry-run ] || { printf 'would append: %s\n' "$entry"; exit 0; }

printf '%s\n' "$entry" >>"$cfg"

grep -qxF "$entry" "$cfg" || die "append did not take effect"
if [ "$(grep -cE '^[[:space:]]*lxc\.mount\.entry[[:space:]]*=[[:space:]]*/dev/binder([[:space:]]|$)' "$cfg")" -ne 1 ]; then
    die "expected exactly one /dev/binder mount entry"
fi
after=$(sha256sum "$cfg" | cut -d' ' -f1)
printf 'appended binder bind entry\n'
printf 'config sha256 %s -> %s\n' "$before" "$after"
