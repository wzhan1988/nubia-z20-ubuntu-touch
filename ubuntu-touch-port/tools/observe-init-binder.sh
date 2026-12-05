#!/bin/sh
# Run concurrently with the container. Caller supplies its trusted outer init PID
# (from the instance launcher, not a global name lookup) and waits for this script.
set -eu
B=/bin/busybox
# Optional fixed-size USB report. Only the trusted launcher supplies this path;
# use a private RAM directory and publish only after this run finishes.
report=${UT_BINDER_REPORT:-}
publish() {
    [ -z "$report" ] || (umask 077; printf 'init_binder=%s\n' "$1" >"$report.tmp" && "$B" mv -f "$report.tmp" "$report")
}
fail() {
    case "$1" in
        service-not-seen) publish timeout ;;
        instance-ended|instance-changed) publish instance-ended ;;
        *) publish failed ;;
    esac
    echo "UT-INIT-OBS-FAIL $*" >&2; exit 1
}
[ "$#" = 1 ] || fail usage
case "$1" in ''|0|1|*[!0-9]*) fail invalid-init ;; esac
r=/proc/$1
ns=$("$B" readlink "$r/ns/pid") || fail missing-init
[ "$ns" != "$("$B" readlink /proc/self/ns/pid)" ] || fail not-child-namespace
[ "$r/exe" -ef "$r/root/system/bin/init" ] || fail not-android-init
# NSpid isn't guaranteed in every procfs configuration; do not guess.
[ "$("$B" awk '/^NSpid:/{print $NF}' "$r/status")" = 1 ] || fail not-container-pid1
stamp() { "$B" awk '{print $22}' "$r/stat"; }
start=$(stamp) || fail missing-init
live() { [ "$(stamp)" = "$start" ] && [ "$("$B" readlink "$r/ns/pid")" = "$ns" ]; }
for n in $("$B" seq 1 40); do
    live || fail instance-ended
    for f in /proc/[0-9]*/comm; do
        { read -r name <"$f"; } 2>/dev/null || continue
        [ "$name" = servicemanager ] || continue
        d=${f%/comm}; [ "$("$B" readlink "$d/ns/pid" 2>/dev/null)" = "$ns" ] || continue
        # Capture the child marker; never publish success for a stale instance.
        result=$("$B" sh "${0%/*}/check-init-binder-ipc.sh" "${d##*/}") || fail query
        live && [ "$("$B" readlink "$d/ns/pid")" = "$ns" ] || fail instance-changed
        publish passed
        printf '%s\n' "$result"; exit 0
    done
    "$B" sleep 0.25
done
fail service-not-seen
