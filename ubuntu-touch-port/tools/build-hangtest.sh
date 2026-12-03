#!/bin/bash
# 单变量实验：ramdisk 里只放一个永不退出的 init。
# 手机停住 → ramdisk 被执行；照常进 Android → ramdisk 被跳过。
set -e
PORT=/mnt/ut-port
W=$HOME/rdhang
MK=$HOME/utwork/downloads/android_system_tools_mkbootimg/mkbootimg.py

sudo rm -rf "$W"; mkdir -p "$W/root/bin" "$W/root/dev" "$W/root/proc" "$W/root/sys" "$W/root/tmp"
sudo cp "$HOME/rddbg/root/bin/busybox" "$W/root/bin/busybox"
sudo ln -sf busybox "$W/root/bin/sh"
sudo ln -sf busybox "$W/root/bin/sleep"
sudo ln -sf busybox "$W/root/bin/mount"
sudo ln -sf busybox "$W/root/bin/echo"

sudo tee "$W/root/init" >/dev/null <<'INIT'
#!/bin/sh
echo "NX627J: ramdisk init started" > /dev/kmsg
exec /bin/sleep 999999
INIT
sudo chmod 755 "$W/root/init"

cd "$W/root"
sudo find . | sudo cpio -o -H newc --quiet > "$W/hang.cpio"
gzip -9 -c "$W/hang.cpio" > "$W/hang-ramdisk.img"
ls -l "$W/hang-ramdisk.img"

CMD=$(tr -d '\n' < "$PORT/firmware/stock-cmdline.txt")
python3 "$MK" --kernel "$PORT/firmware/stock-kernel-a11.bin" \
	--ramdisk "$W/hang-ramdisk.img" --header_version 2 \
	--dtb "$PORT/firmware/nx627j-dtb-a11.bin" --dtb_offset 0x01f00000 \
	--recovery_dtbo "$PORT/firmware/nx627j-recovery-dtbo-a11.bin" \
	--cmdline "$CMD" --base 0 --kernel_offset 0x00008000 \
	--ramdisk_offset 0x01000000 --second_offset 0 --tags_offset 0x00000100 \
	--pagesize 4096 --os_version 11.0.0 --os_patch_level 2022-02 \
	-o "$PORT/firmware/out/nx627j-hangtest.img"
ls -l "$PORT/firmware/out/nx627j-hangtest.img"
