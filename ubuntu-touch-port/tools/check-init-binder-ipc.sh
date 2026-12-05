#!/bin/sh
# Guest-side only. Invoke with BusyBox sh and the outer PID of Android servicemanager.
# No device setup, permission changes or service startup. Emit OK only after both queries.
set -eu
B=/bin/busybox
fail() { echo "UT-INIT-BINDER-FAIL $*" >&2; exit 1; }
[ "$#" = 1 ] || fail usage
p=$1
case "$p" in ''|*[!0-9]*|0|1) fail invalid-pid ;; esac
base=/proc/$p
identity() {
    [ "$("$B" cat "$base/comm")" = servicemanager ] &&
    [ "$base/exe" -ef "$base/root/system/bin/servicemanager" ] &&
    "$B" awk '{print $22}' "$base/stat"
}
start=$(identity) || fail wrong-process
[ -n "$start" ] || fail no-start-time
node=$base/root/dev/binder
[ -c "$node" ] || fail not-char-device
dev=$("$B" stat -Lc '%t:%T' "$node") || fail stat
query() { "$B" timeout -k 1 12 "$B" nsenter -t "$p" -p -m -r -- /system/bin/service "$@"; }
list=$(query list) || fail list-exit
printf '%s\n' "$list" | "$B" grep -Eq '^[[:space:]]*[0-9]+[[:space:]]+manager: \[android\.os\.IServiceManager\]$' || fail manager-not-listed
negative=$(query check ut.diagnostic.nonexistent) || fail check-exit
[ "$negative" = 'Service ut.diagnostic.nonexistent: not found' ] || fail unexpected-check
[ "$(identity)" = "$start" ] || fail manager-changed
printf 'UT-INIT-BINDER-IPC-OK pid=%s device_hex=%s\n' "$p" "$dev"
