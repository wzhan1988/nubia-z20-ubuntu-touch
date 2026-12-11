#!/bin/sh
# selinuxfs appears once the Android init inside the container mounts it.
i=0
while [ $i -lt 10 ] && [ ! -e /sys/fs/selinux/load ]; do sleep 1; i=$((i+1)); done
if [ -e /sys/fs/selinux/load ] && [ -f /vendor/etc/selinux/precompiled_sepolicy ]; then
    dd if=/vendor/etc/selinux/precompiled_sepolicy of=/sys/fs/selinux/load bs=1048576 2>/dev/null || true
fi
mkdir -p /root 2>/dev/null || true
if [ ! -f /root/hidl21.so ] && [ -f /system/lib64/android.hardware.graphics.composer@2.1.so ]; then
    cp /system/lib64/android.hardware.graphics.composer@2.1.so /root/hidl21.so 2>/dev/null || true
    perl -pi -e 's/composer\@2\.1\./composer\@2.4./g' /root/hidl21.so 2>/dev/null || true
fi
if [ -f /root/hidl21.so ]; then
    mount --bind /root/hidl21.so /system/lib64/android.hardware.graphics.composer@2.1.so 2>/dev/null || true
fi
# vndservicemanager caches the no-policy state; give it a clean start first, then
# restart the composer so its QService registration happens against a live manager.
pkill -9 -f /vendor/bin/vndservicemanager 2>/dev/null || true
sleep 2
pkill -9 -f /vendor/bin/hw/android.hardware.graphics.composer@2.4-service 2>/dev/null || true
sleep 4
