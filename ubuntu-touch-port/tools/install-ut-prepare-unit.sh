#!/bin/sh
# Install the Android namespace preparation step into an Ubuntu Touch root.
#
# Opt-in: never called by the default boot build, so hash-pinned artifacts stay
# byte-identical. Installs the helper to /usr/bin and enables its oneshot unit
# by writing the sysinit.target.wants symlink directly (no systemctl needed on a
# cross-built image).
#
# Usage: install-ut-prepare-unit.sh <root-dir>
set -eu

die() { printf 'install-ut-prepare-unit: %s\n' "$*" >&2; exit 1; }

[ "$#" = 1 ] || die "usage: $0 <root-dir>"
root=${1%/}
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)

[ -d "$root" ] || die "no such root: $root"
[ -f "$here/ut-prepare-android-namespace.sh" ] || die "helper script missing next to $0"
[ -f "$here/boot/ut-prepare-android-namespace.service" ] || die "unit file missing in $here/boot"
[ -f "$here/patch-ut-lxc-config.sh" ] || die "patch helper missing next to $0"

for d in usr/bin usr/lib/systemd/system etc/systemd/system/sysinit.target.wants; do
    mkdir -p "$root/$d"
done

install -m 0755 "$here/ut-prepare-android-namespace.sh" "$root/usr/bin/ut-prepare-android-namespace.sh"
install -m 0755 "$here/patch-ut-lxc-config.sh" "$root/usr/bin/patch-ut-lxc-config.sh"

# The unit calls the patcher through its own directory, so both live in /usr/bin.
install -m 0644 "$here/boot/ut-prepare-android-namespace.service" \
    "$root/usr/lib/systemd/system/ut-prepare-android-namespace.service"
ln -sfn /usr/lib/systemd/system/ut-prepare-android-namespace.service \
    "$root/etc/systemd/system/sysinit.target.wants/ut-prepare-android-namespace.service"

printf 'installed helper, patcher and unit under %s\n' "$root"
printf 'enabled via %s\n' "/etc/systemd/system/sysinit.target.wants/ut-prepare-android-namespace.service"
