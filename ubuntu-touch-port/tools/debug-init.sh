#!/bin/sh
# 极简调试 init：只做三件事 —— 挂载、拉起 USB(rndis)、开 telnetd，然后挂住。
# 目的：判定「原厂内核能否跑通 initramfs」，并提供一个可交互的调试 shell。

PATH=/sbin:/usr/sbin:/bin:/usr/bin
export PATH

echo "=== halium-debug-init start ==="

mkdir -p /proc /sys /dev /dev/pts /run /config /tmp
mount -t proc     proc /proc
mount -t sysfs  sysfs /sys
mount -t devtmpfs udev /dev
mkdir -p /dev/pts
mount -t devpts devpts /dev/pts
mount -t tmpfs  tmpfs /run
mount -t configfs none /config

G=/config/usb_gadget
LOCAL_IP=192.168.2.15

mkdir -p $G/g1
echo 0x18D1 > $G/g1/idVendor
echo 0xD001 > $G/g1/idProduct
mkdir -p $G/g1/strings/0x409
echo "nx627j"    > $G/g1/strings/0x409/serialnumber
echo "Halium"    > $G/g1/strings/0x409/manufacturer
echo "Debug"     > $G/g1/strings/0x409/product
mkdir -p $G/g1/configs/c.1

# 依次尝试可用的 rndis 功能名
FUNC=""
for f in rndis.usb0 rndis_bam.rndis ecm.usb0 ncm.usb0; do
    if mkdir -p $G/g1/functions/$f 2>/dev/null; then
        FUNC=$f
        echo "gadget function: $f" > /dev/kmsg
        break
    fi
done

if [ -n "$FUNC" ]; then
    ln -sf $G/g1/functions/$FUNC $G/g1/configs/c.1/ 2>/dev/null
    UDC=$(ls /sys/class/udc 2>/dev/null | grep -v dummy | head -1)
    echo "$UDC" > $G/g1/UDC 2>/dev/null
    echo "udc=$UDC" > /dev/kmsg
    sleep 1
    for i in rndis0 usb0 eth0; do
        if ifconfig $i $LOCAL_IP 2>/dev/null; then
            echo "iface up: $i" > /dev/kmsg
            break
        fi
    done
    if [ -x /bin/busybox ]; then
        echo "start 192.168.2.20" > /tmp/udhcpd.conf
        echo "end 192.168.2.90"  >> /tmp/udhcpd.conf
        echo "lease_file /tmp/udhcpd.leases" >> /tmp/udhcpd.conf
        echo "interface rndis0"  >> /tmp/udhcpd.conf
        /bin/busybox udhcpd /tmp/udhcpd.conf 2>/dev/null
        /bin/busybox telnetd -b ${LOCAL_IP}:23 -l /bin/sh 2>/dev/null
    fi
fi

ifconfig -a > /dev/kmsg 2>&1
echo "=== halium-debug-init ready, halting here ===" > /dev/kmsg

# 挂住，绝不退出（exit 会触发 "Attempted to kill init" panic）
while true; do
    sleep 3600
done
