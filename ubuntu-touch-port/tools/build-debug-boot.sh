#!/bin/bash
# 在虚拟机(ut24)内运行：重新打包一个「带 cache 日志」的 halium boot.img
# 用法: bash /mnt/ut-port/tools/build-debug-boot.sh
set -e

PORT=/mnt/ut-port
W=$HOME/rddbg
MK=$HOME/utwork/downloads/android_system_tools_mkbootimg/mkbootimg.py
SRC=$PORT/build-tools/workdir/downloads/halium-boot-ramdisk.img

echo "== 1/5 解包 halium ramdisk"
sudo rm -rf "$W"
mkdir -p "$W/root"
cd "$W"
cp "$SRC" rd.gz
gunzip -c rd.gz > rd.cpio
cd "$W/root"
sudo cpio -idm --quiet < ../rd.cpio
echo "   条目数: $(sudo find . | wc -l)"

echo "== 2/5 打日志补丁"
sudo python3 "$PORT/tools/patch-halium-log.py" "$W/root"

echo "== 3/5 注入 init-top 钩子"
sudo cp "$PORT/tools/nx627j-hook.sh" "$W/root/scripts/init-top/00-nx627j-hook"
sudo chmod 755 "$W/root/scripts/init-top/00-nx627j-hook"
sudo sed -i '1i /scripts/init-top/00-nx627j-hook "$@"' "$W/root/scripts/init-top/ORDER"
sudo head -3 "$W/root/scripts/init-top/ORDER"

echo "== 4/5 重打包 initramfs"
cd "$W/root"
sudo find . | sudo cpio -o -H newc --quiet > "$W/new.cpio"
gzip -9 -c "$W/new.cpio" > "$PORT/firmware/out/nx627j-debug-initrd.img"
ls -l "$PORT/firmware/out/nx627j-debug-initrd.img"

echo "== 5/5 打包 boot.img（原厂内核 + 原厂 dtb + 调试 ramdisk + debug cmdline）"
CMD="$(tr -d '\n' < "$PORT/firmware/stock-cmdline-halium.txt") debug"
echo "   cmdline 长度: ${#CMD}"
python3 "$MK" \
	--kernel "$PORT/firmware/stock-kernel-a11.bin" \
	--ramdisk "$PORT/firmware/out/nx627j-debug-initrd.img" \
	--header_version 2 \
	--dtb "$PORT/firmware/nx627j-dtb-a11.bin" --dtb_offset 0x01f00000 \
	--recovery_dtbo "$PORT/firmware/nx627j-recovery-dtbo-a11.bin" \
	--cmdline "$CMD" \
	--base 0 --kernel_offset 0x00008000 --ramdisk_offset 0x01000000 \
	--second_offset 0x00000000 --tags_offset 0x00000100 --pagesize 4096 \
	--os_version 11.0.0 --os_patch_level 2022-02 \
	-o "$PORT/firmware/out/nx627j-debug-boot.img"

ls -l "$PORT/firmware/out/nx627j-debug-boot.img"
echo "== 完成"
