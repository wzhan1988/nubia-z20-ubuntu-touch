#!/usr/bin/env python3
"""
NX627J: 给 halium boot ramdisk 打「持久化启动日志」补丁。

目的：把 init 的每个阶段 + 完整 dmesg 实时写进 cache 分区(/dev/block/sda7, 8:7)，
      掉电不丢、不依赖 900e、不依赖 adb。这样任何一次启动失败都能在事后
      用 EDL 读回 cache 精确定位到卡在哪一步。

用法:
  python3 tools/patch-ramdisk-nxlog.py <ramdisk_in.img> <ramdisk_out.img>
"""
import gzip
import io
import os
import shutil
import subprocess
import sys
import tempfile

NX_BLOCK = r'''
# --- NX627J persistent boot log (v8) -------------------------------------
NXBLK=/dev/block/sda7
NXLOG=/nxlog.txt
nxmkblk() {
	mkdir -p /dev/block 2>/dev/null
	[ -b $NXBLK ] || mknod $NXBLK b 8 7 2>/dev/null
}
nxmark() {
	printf '[%s] %s\n' "$(cut -d' ' -f1 /proc/uptime 2>/dev/null || echo 0)" "$*" >> $NXLOG 2>/dev/null
}
nxsync() {
	nxmkblk
	[ -b $NXBLK ] || return 0
	{
		cat $NXLOG 2>/dev/null
		printf '=== dmesg @ %s ===\n' "$(cut -d' ' -f1 /proc/uptime 2>/dev/null)"
		dmesg 2>/dev/null
		printf '=== e2fsck.out tail ===\n'
		tail -n 6 /run/e2fsck.out 2>/dev/null
	} > /nxall.txt 2>/dev/null
	dd if=/nxall.txt of=$NXBLK bs=65536 conv=fsync 2>/dev/null
}
( while : ; do nxsync; sleep 2; done ) &
nxmark "NXL S0 init start"
nxmark "NXL cmdline: $(cat /proc/cmdline 2>/dev/null)"
# -------------------------------------------------------------------------
'''

INIT_EDITS = [
    # 1) proc 挂上后（/proc/uptime 与 cmdline 可用）立刻装上日志与后台镜像
    ("mount -t proc -o nodev,noexec,nosuid proc /proc\n",
     "mount -t proc -o nodev,noexec,nosuid proc /proc\n"
     + NX_BLOCK + "\n"
     "nxmark \"NXL S1 proc mounted\"\n"),
    # 2) devtmpfs 挂载结果 + dev 节点
    ("mount -t devtmpfs -o nosuid,mode=0755 udev /dev\n",
     "mount -t devtmpfs -o nosuid,mode=0755 udev /dev\n"
     "nxmark \"NXL S2 devtmpfs rc=$?\"\n"
     "nxmkblk\n"),
    ("mount -t devpts -o noexec,nosuid,gid=5,mode=0620 devpts /dev/pts || true\n",
     "mount -t devpts -o noexec,nosuid,gid=5,mode=0620 devpts /dev/pts || true\n"
     "nxmark \"NXL S3 devpts done\"\n"),
    ('mount -t tmpfs -o "noexec,nosuid,size=10%,mode=0755" tmpfs /run\n',
     'mount -t tmpfs -o "noexec,nosuid,size=10%,mode=0755" tmpfs /run\n'
     'nxmark "NXL S4 run tmpfs done"\n'),
    # 3) 各阶段边界
    ("\nmaybe_break top\n", '\nnxmark "NXL S5 top"\nmaybe_break top\n'),
    ("\nmaybe_break modules\n", '\nnxmark "NXL S6 modules"\nmaybe_break modules\n'),
    ("\nmaybe_break premount\n", '\nnxmark "NXL S7 premount"\nmaybe_break premount\n'),
    ("\nmaybe_break mount\n", '\nnxmark "NXL S8 mount"\nmaybe_break mount\n'),
    ("\nmaybe_break mountroot\n", '\nnxmark "NXL S9 mountroot"\nmaybe_break mountroot\n'),
    ("\nmaybe_break bottom\n", '\nnxmark "NXL S10 bottom"\nmaybe_break bottom\n'),
    # 4) halium 脚本加载完
    (". /scripts/${BOOT}\n",
     ". /scripts/${BOOT}\n"
     "nxmark \"NXL S11 script loaded BOOT=$BOOT\"\n"),
    # 5) switch_root 之前做一次强制落盘
    ("# Chain to real filesystem\nexec run-init",
     "nxmark \"NXL S12 pre-run-init init=$init rootmnt=$rootmnt\"\n"
     "nxsync\n"
     "# Chain to real filesystem\nexec run-init"),
]

HALIUM_EDITS = [
    ('\tpartlist="userdata UDA DATAFS USERDATA"\n',
     '\tpartlist="userdata UDA DATAFS USERDATA"\n'
     '\tnxmark "NXL M0 mountroot enter"\n'),
    ("\texec &>/dev/kmsg\n",
     "\texec &>/dev/kmsg\n"
     "\tnxmark \"NXL M1 exec-kmsg ok\"\n"),
    ("\tudevadm settle\n",
     "\tudevadm settle\n"
     "\tnxmark \"NXL M2 udevadm settle done\"\n"),
    ('\tif [ -z "$path" ]; then\n\t\thalium_panic "Couldn\'t find data partition."\n\tfi\n',
     '\tif [ -z "$path" ]; then\n\t\thalium_panic "Couldn\'t find data partition."\n\tfi\n'
     '\tnxmark "NXL M3 datapart=$path"\n'),
    ("\te2fsck -y $path >/run/e2fsck.out 2>&1\n",
     "\tnxmark \"NXL M4 e2fsck start $path\"\n"
     "\te2fsck -y $path >/run/e2fsck.out 2>&1\n"
     "\tnxmark \"NXL M5 e2fsck done rc=$?\"\n"),
    ("\tmount -o discard,$OPTIONS $path /tmpmnt\n",
     "\tmount -o discard,$OPTIONS $path /tmpmnt\n"
     "\tnxmark \"NXL M6 data mounted rc=$?\"\n"),
    ('\t[ "$quiet" != "y" ] && log_begin_msg "Running /scripts/local-bottom"\n',
     '\tnxmark "NXL M9 mountroot finished"\n'
     '\t[ "$quiet" != "y" ] && log_begin_msg "Running /scripts/local-bottom"\n'),
]


def extract(ramdisk_img, dest):
    with gzip.open(ramdisk_img, "rb") as f:
        data = f.read()
    if not data.startswith(b"070701"):
        raise SystemExit("!! 解压后不是 newc cpio（前 6 字节 %r）" % data[:6])
    p = subprocess.run(["cpio", "-idm", "--quiet"], cwd=dest,
                       input=data, capture_output=True)
    if p.returncode != 0:
        raise SystemExit("!! cpio 解包失败: %s" % p.stderr.decode())


def patch_file(path, edits, label):
    s = open(path, "r", encoding="utf-8", errors="surrogateescape").read()
    for old, new in edits:
        n = s.count(old)
        if n != 1:
            raise SystemExit("!! %s 锚点命中 %d 次（需 1 次）: %r" % (label, n, old[:60]))
        s = s.replace(old, new)
    open(path, "w", encoding="utf-8", errors="surrogateescape").write(s)


def repack(dest, out_img):
    p = subprocess.run(["sh", "-c", "find . -print | cpio -o -H newc --quiet 2>/dev/null"],
                       cwd=dest, capture_output=True)
    if p.returncode != 0 or not p.stdout.startswith(b"070701"):
        raise SystemExit("!! cpio 打包失败")
    raw = p.stdout
    with gzip.GzipFile(filename="", mode="wb", fileobj=open(out_img, "wb"), compresslevel=9) as g:
        g.write(raw)
    return raw


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    src, dst = sys.argv[1], sys.argv[2]
    tmp = tempfile.mkdtemp(prefix="nxrd-")
    try:
        extract(src, tmp)
        patch_file(os.path.join(tmp, "init"), INIT_EDITS, "init")
        patch_file(os.path.join(tmp, "scripts/halium"), HALIUM_EDITS, "scripts/halium")
        raw = repack(tmp, dst)

        # 自检：重新解开输出，确认内容与锚点数
        chk = tempfile.mkdtemp(prefix="nxrd-chk-")
        extract(dst, chk)
        init_txt = open(os.path.join(chk, "init"), encoding="utf-8", errors="surrogateescape").read()
        hal_txt = open(os.path.join(chk, "scripts/halium"), encoding="utf-8", errors="surrogateescape").read()
        n_init = init_txt.count("nxmark")
        n_hal = hal_txt.count("nxmark")
        print("原始 ramdisk : %d 字节" % os.path.getsize(src))
        print("新  ramdisk : %d 字节 (cpio %d)" % (os.path.getsize(dst), len(raw)))
        print("init 中 nxmark 次数 : %d" % n_init)
        print("halium 中 nxmark 次数: %d" % n_hal)
        print("含 NXL S0 :", "NXL S0 init start" in init_txt)
        print("含 M4 e2fsck start :", "NXL M4 e2fsck start" in hal_txt)
        print("含 run-init 原句 :", "exec run-init" in init_txt)
        shutil.rmtree(chk, ignore_errors=True)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
