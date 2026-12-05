#!/bin/sh
# Offline bench for tools/boot/ut-main-init.
#
# Builds a GPT disk whose first partition is literally named "system", puts a stub
# /lib/systemd/systemd inside it, then boots the given initramfs in QEMU with a
# serial console. This exercises the whole mainline path that the phone has to run
# blind: partition discovery by PARTNAME, rw mount, systemd presence check,
# mount --move of dev/proc/sys and switch_root into the new root.
#
# Run inside the build VM:  sh tools/bench-ut-main-init.sh /tmp/ram-main.cpio.gz
set -e
RAM=${1:?usage: bench-ut-main-init.sh <initramfs.cpio.gz>}
KERNEL=${KERNEL:-/tmp/kq.img}
DISK=/tmp/bench-disk.img
FS=/tmp/bench-fs.img
MNT=/tmp/bench-root
SIZE_MB=${SIZE_MB:-512}

[ -r "$KERNEL" ] || { echo "kernel not readable: $KERNEL"; exit 1; }

sudo rm -rf "$MNT" "$DISK" "$FS"
sudo mkdir -p "$MNT"

# Filesystem content first, on its own file, then drop it into partition 1.
truncate -s ${SIZE_MB}M "$FS"
mkfs.ext4 -q -F "$FS"
# The stub below is a shell script, so the new root needs the archive's own
# interpreter and shared libraries; otherwise exec after switch_root fails with
# ENOENT and looks like a switch_root bug.
sudo rm -rf /tmp/bench-src; sudo mkdir -p /tmp/bench-src
cd /tmp/bench-src && sudo gzip -dc "$RAM" | sudo cpio -idm --quiet 2>/dev/null || true
sudo mount -o loop "$FS" "$MNT"
sudo mkdir -p "$MNT/lib/systemd" "$MNT/bin" "$MNT/lib64" "$MNT/usr"
for d in lib lib64 usr/lib usr/lib64; do
    [ -d "/tmp/bench-src/$d" ] && sudo cp -a "/tmp/bench-src/$d" "$MNT/$(dirname "$d")/" 2>/dev/null || true
done
sudo cp /tmp/bench-src/bin/busybox "$MNT/bin/busybox"
sudo tee "$MNT/lib/systemd/systemd" >/dev/null <<'EOF'
#!/bin/busybox sh
echo "BENCH: switch_root succeeded, stub systemd is PID 1 (pid=$$)" >/dev/console
echo "BENCH: root is now the ext4 partition" >/dev/console
/bin/busybox ls -l /usr/local/bin/ut-status /etc/systemd/system/ut-status.service >/dev/console 2>&1
readlink /etc/systemd/system/multi-user.target.wants/ut-status.service >/dev/console 2>&1
/bin/busybox find /etc/systemd/system -name "*.conf" >/dev/console 2>&1
/bin/busybox ls -l /usr/local/bin/ut-mount-apexes >/dev/console 2>&1
while :; do /bin/busybox sleep 3600; done
EOF
sudo chmod 0755 "$MNT/lib/systemd/systemd" "$MNT/bin/busybox"
sudo umount "$MNT"

# GPT with partition 1 named "system", exactly the hook the init script looks for.
truncate -s $((SIZE_MB + 4))M "$DISK"
sgdisk -Z "$DISK" >/dev/null 2>&1 || true
sgdisk -n 1:2048:0 -c 1:system "$DISK" >/dev/null
dd if="$FS" of="$DISK" bs=512 seek=2048 conv=notrunc status=none
rm -f "$FS"

echo "=== bench disk ready, booting QEMU ==="
timeout 90 qemu-system-aarch64 -M virt -cpu cortex-a57 -m 2048 \
    -nodefaults -display none -serial stdio -monitor none -no-reboot \
    -kernel "$KERNEL" -initrd "$RAM" \
    -drive file="$DISK",format=raw,if=virtio \
    -append "console=ttyAMA0 rdinit=/bin/ut-main-init ut_console=1 loglevel=4" \
    > /tmp/bench.log 2>&1 || true
echo "=== bench result ==="
grep -aE "UT-MAIN|BENCH|Run /bin|Kernel panic|can't|No such" /tmp/bench.log | tail -25
