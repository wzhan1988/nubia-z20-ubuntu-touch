#!/bin/busybox sh
# Publish a boot-stage tag on the USB gadget so a headless board test gets a
# positive signal that does not depend on systemd or on any partition mount.
#
# The tag is written into the gadget's product and serial strings, which the
# host reads from USB enumeration alone (no networking, no console).
#
# Function choice is deliberate: RNDIS is the interface the device has actually
# enumerated on this hardware. NCM (-ncm) never enumerated here, and this kernel
# has CONFIG_USB_CONFIGFS_ACM=n, so neither is a candidate.
#
# Re-invoking with a new tag unbinds, rewrites and rebinds the gadget, because
# descriptor strings are only read at bind time.
#
# Usage: ut-report-gadget.sh <TAG>
set -u
B=/bin/busybox
tag=${1:-UNKNOWN}
g=/sys/kernel/config/usb_gadget/utreport
base="NX627J-UT-${tag}"

"$B" mount -t configfs configfs /sys/kernel/config 2>/dev/null || :
[ -d /sys/kernel/config/usb_gadget ] || exit 1

udcname=$("$B" ls /sys/class/udc 2>/dev/null | "$B" head -1)
[ -n "$udcname" ] || exit 1

if [ ! -d "$g" ]; then
    "$B" mkdir -p "$g" || exit 1
    printf 0x0525 > "$g/idVendor" || exit 1
    printf 0xa4a2 > "$g/idProduct" || exit 1
    "$B" mkdir -p "$g/strings/0x409" "$g/configs/c.1" "$g/functions/rndis.usb0" || exit 1
    "$B" ln -s "$g/functions/rndis.usb0" "$g/configs/c.1/" 2>/dev/null || :
else
    # Unbind first: product/serial strings are latched when the UDC is bound.
    bound=$("$B" cat "$g/UDC" 2>/dev/null)
    [ -z "$bound" ] || printf '\n' > "$g/UDC" 2>/dev/null || :
    "$B" sleep 1
fi

printf '%s' "$base" > "$g/strings/0x409/product" || exit 1
printf '%s' "$base" > "$g/strings/0x409/serialnumber" || exit 1

printf '%s' "$udcname" > "$g/UDC" || exit 1
exit 0
