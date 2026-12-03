#!/bin/bash
# 在 ut24 内运行：把 v4 静态探针 rdprobe5 作为 halium initramfs 的 /init，打出 boot.img
# 判据：探针写 misc BCB bootonce-bootloader + 主动 reboot → 设备自己进 fastboot
set -e
PORT=/mnt/ut-port
GH=/home/user.guest
W=$GH/rdprobe5
MK=$GH/utwork/downloads/android_system_tools_mkbootimg/mkbootimg.py
SRC=$PORT/build-tools/workdir/downloads/halium-boot-ramdisk.img
PROBE=$GH/rdbuild/rdprobe5

[ -f "$PROBE" ] || { echo "缺少 $PROBE"; exit 1; }
rm -rf "$W"; mkdir -p "$W/root"
gunzip -c "$SRC" > "$W/rd.cpio"
cd "$W/root" && cpio -idm --quiet < "$W/rd.cpio"

[ -f init.ut ] || mv init init.ut
cp "$PROBE" init
chmod 755 init
ls -l init init.ut

cd "$W/root"
find . | cpio -o -H newc --quiet > "$W/new.cpio"
gzip -9 -c "$W/new.cpio" > "$PORT/firmware/out/nx627j-rdprobe5-initrd.img"

CMD="$(tr -d '\n' < "$PORT/firmware/stock-cmdline.txt") systempart=/dev/disk/by-partlabel/system datapart=/dev/disk/by-partlabel/userdata"
echo "cmdline: $CMD"
python3 "$MK" \
	--kernel "$PORT/firmware/stock-kernel-a11.bin" \
	--ramdisk "$PORT/firmware/out/nx627j-rdprobe5-initrd.img" \
	--header_version 2 \
	--dtb "$PORT/firmware/nx627j-dtb-a11.bin" --dtb_offset 0x01f00000 \
	--recovery_dtbo "$PORT/firmware/nx627j-recovery-dtbo-a11.bin" \
	--cmdline "$CMD" \
	--base 0 --kernel_offset 0x00008000 --ramdisk_offset 0x01000000 \
	--second_offset 0x00000000 --tags_offset 0x00000100 --pagesize 4096 \
	--os_version 11.0.0 --os_patch_level 2022-02 \
	-o "$PORT/firmware/out/nx627j-rdprobe5.img"
ls -l "$PORT/firmware/out/nx627j-rdprobe5.img"
echo "== 完成"
