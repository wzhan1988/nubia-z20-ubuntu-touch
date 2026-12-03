#!/bin/bash
# 在 ut24 内运行：把静态探针 rdprobe 作为 halium initramfs 的 /init，打出 boot.img
set -e
PORT=/mnt/ut-port
GH=/home/user.guest
W=$GH/rdprobe2
MK=$GH/utwork/downloads/android_system_tools_mkbootimg/mkbootimg.py
SRC=$PORT/build-tools/workdir/downloads/halium-boot-ramdisk.img

rm -rf "$W"; mkdir -p "$W/root"
gunzip -c "$SRC" > "$W/rd.cpio"
cd "$W/root" && cpio -idm --quiet < "$W/rd.cpio"

[ -f init.ut ] || mv init init.ut
cp "$GH/rdbuild/rdprobe" init
chmod 755 init
ls -l init init.ut

cd "$W/root"
find . | cpio -o -H newc --quiet > "$W/new.cpio"
gzip -9 -c "$W/new.cpio" > "$PORT/firmware/out/nx627j-rdprobe2-initrd.img"

CMD="$(tr -d '\n' < "$PORT/firmware/stock-cmdline.txt") systempart=/dev/disk/by-partlabel/system datapart=/dev/disk/by-partlabel/userdata"
python3 "$MK" \
	--kernel "$PORT/firmware/stock-kernel-a11.bin" \
	--ramdisk "$PORT/firmware/out/nx627j-rdprobe2-initrd.img" \
	--header_version 2 \
	--dtb "$PORT/firmware/nx627j-dtb-a11.bin" --dtb_offset 0x01f00000 \
	--recovery_dtbo "$PORT/firmware/nx627j-recovery-dtbo-a11.bin" \
	--cmdline "$CMD" \
	--base 0 --kernel_offset 0x00008000 --ramdisk_offset 0x01000000 \
	--second_offset 0x00000000 --tags_offset 0x00000100 --pagesize 4096 \
	--os_version 11.0.0 --os_patch_level 2022-02 \
	-o "$PORT/firmware/out/nx627j-rdprobe2.img"
ls -l "$PORT/firmware/out/nx627j-rdprobe2.img"
echo "== 完成"
