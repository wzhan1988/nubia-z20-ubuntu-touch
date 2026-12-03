#!/usr/bin/env python3
"""
NX627J: halium boot ramdisk「持久化启动日志」v9 = v8 打点 + 以下增量。

v8（patch-ramdisk-nxlog.py）已经把 init 各阶段与完整 dmesg 每 2 秒镜像到 cache
(/dev/block/sda7) 偏移 0。v9 在同一次打包里叠加：

  U 系列  init-top/udev：udevd 是否起来、settle 后 by-partlabel 链接与 sd 设备数量
          （原脚本带 `-e`，udevd 起不来会在打点前直接中止 => 用 `|| nxmark` 捕获）
  M7/M8   halium：$_syspart 与 file_layout 取值、system 分区挂载返回码
  回退    datapart / systempart 的 by-partlabel 链接不存在时，退回本机实测设备名
          userdata=/dev/block/sda13、system=/dev/block/sda8（docs/IMPLEMENTATION.md §2）
  PANIC   halium_panic 的原因写进日志（原版只进 kmsg 后 sleep 永久静默）
  B1/S13  init-bottom /dev 搬迁结果；真实根上找不到 init
  收尾    exec run-init 之前 kill 日志循环（内核侧 M9 每分钟快照接管之后的 kmsg）

用法:
  python3 tools/patch-ramdisk-nxlog9.py <halium-boot-ramdisk.img> <ramdisk_out.img>
"""
import importlib.util
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))


def load_v8():
    spec = importlib.util.spec_from_file_location(
        "nxlog_v8", os.path.join(HERE, "patch-ramdisk-nxlog.py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


INIT_EDITS = [
    # 记住日志循环的 PID，run-init 之前停掉
    ("( while : ; do nxsync; sleep 2; done ) &\n",
     "( while : ; do nxsync; sleep 2; done ) &\nNXLOOP=$!\n"),
    ("nxsync\n# Chain to real filesystem\nexec run-init",
     "nxsync\nkill $NXLOOP 2>/dev/null\n# Chain to real filesystem\nexec run-init"),
    ('\tpanic "No init found. Try passing init= bootarg."\n',
     '\tnxmark "NXL S13 no init on rootmnt"\n'
     '\tpanic "No init found. Try passing init= bootarg."\n'),
]

HALIUM_EDITS = [
    # userdata 回退：必须放在 halium_panic 之前
    ('\tif [ -z "$path" ]; then\n\t\thalium_panic "Couldn\'t find data partition."\n\tfi\n',
     '\tif [ -z "$path" ] && [ -b /dev/block/sda13 ]; then\n'
     '\t\ttell_kmsg "NX627J: datapart lookup empty, falling back to /dev/block/sda13"\n'
     '\t\tpath=/dev/block/sda13\n'
     '\tfi\n'
     '\tif [ -z "$path" ]; then\n\t\thalium_panic "Couldn\'t find data partition."\n\tfi\n'),
    # system 回退：A/B slot 逻辑之后、identify_file_layout 之前
    ('\t\ttell_kmsg "system partition is at $_syspart"\n\tfi\n',
     '\t\ttell_kmsg "system partition is at $_syspart"\n\tfi\n'
     '\tif [ -n "$_syspart" ] && [ ! -e "$_syspart" ] && [ -b /dev/block/sda8 ]; then\n'
     '\t\ttell_kmsg "NX627J: $_syspart missing, falling back to /dev/block/sda8"\n'
     '\t\t_syspart=/dev/block/sda8\n'
     '\tfi\n'),
    ("identify_file_layout\n\n\t# If both $imagefile",
     "identify_file_layout\n"
     '\tnxmark "NXL M7 syspart=$_syspart opts=$_syspart_options layout=$file_layout image=$imagefile mode=$ANDROID_IMAGE_MODE ab=[$ab_slot_suffix] bootmode=$BOOT_MODE"\n'
     "\n\t# If both $imagefile"),
    ('\t\tmount -o "$_syspart_options" $_syspart /halium-system\n',
     '\t\tmount -o "$_syspart_options" $_syspart /halium-system\n'
     '\t\tnxmark "NXL M8 syspart mounted rc=$?"\n'),
    ('\ttell_kmsg "PANIC for reason: $REASON"\n',
     '\ttell_kmsg "PANIC for reason: $REASON"\n'
     '\tnxmark "NXL PANIC $REASON"\n'),
    ("\t\ttell_kmsg \"Normal boot\"\n",
     "\t\ttell_kmsg \"Normal boot\"\n"
     '\t\tnxmark "NXL M10 normal boot branch"\n'),
    ("\tmount --move /android-rootfs ${rootmnt}/var/lib/lxc/android/rootfs\n",
     "\tmount --move /android-rootfs ${rootmnt}/var/lib/lxc/android/rootfs\n"
     '\tnxmark "NXL M11 rootfs prepared"\n'),
]

UDEV_TOP_EDITS = [
    ("\nSYSTEMD_LOG_LEVEL=$log_level /lib/systemd/systemd-udevd --daemon --resolve-names=never\n",
     "\nSYSTEMD_LOG_LEVEL=$log_level /lib/systemd/systemd-udevd --daemon --resolve-names=never"
     ' || nxmark "NXL U1 udevd FAILED rc=$?"\n'
     'nxmark "NXL U1 udevd started"\n'),
    ("\nudevadm settle || true\n",
     "\nudevadm settle || true\n"
     'nxmark "NXL U2 settle done sdn=$(grep -c \'^ *[0-9]* *[0-9]* sd\' /proc/partitions) bypl=[$(ls /dev/disk/by-partlabel 2>/dev/null | tr \'\\n\' \' \')]"\n'),
]

UDEV_BOTTOM_EDITS = [
    ("\nmount -n -o move /dev ${rootmnt}/dev || mount -n --move /dev ${rootmnt}/dev\n",
     "\nmount -n -o move /dev ${rootmnt}/dev || mount -n --move /dev ${rootmnt}/dev\n"
     'nxmark "NXL B1 dev moved rc=$?"\n'),
]


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    src, dst = sys.argv[1], sys.argv[2]
    v8 = load_v8()
    tmp = tempfile.mkdtemp(prefix="nxrd9-")
    chk = None
    try:
        v8.extract(src, tmp)
        # v8 全部打点
        v8.patch_file(os.path.join(tmp, "init"), v8.INIT_EDITS, "init(v8)")
        v8.patch_file(os.path.join(tmp, "scripts/halium"), v8.HALIUM_EDITS, "halium(v8)")
        # v9 增量
        v8.patch_file(os.path.join(tmp, "init"), INIT_EDITS, "init(v9)")
        v8.patch_file(os.path.join(tmp, "scripts/halium"), HALIUM_EDITS, "halium(v9)")
        v8.patch_file(os.path.join(tmp, "scripts/init-top/udev"), UDEV_TOP_EDITS, "init-top/udev(v9)")
        v8.patch_file(os.path.join(tmp, "scripts/init-bottom/udev"), UDEV_BOTTOM_EDITS, "init-bottom/udev(v9)")
        raw = v8.repack(tmp, dst)

        chk = tempfile.mkdtemp(prefix="nxrd9-chk-")
        v8.extract(dst, chk)
        texts = {}
        for rel in ("init", "scripts/halium", "scripts/init-top/udev", "scripts/init-bottom/udev"):
            texts[rel] = open(os.path.join(chk, rel), encoding="utf-8", errors="surrogateescape").read()
        print("原始 ramdisk : %d 字节" % os.path.getsize(src))
        print("新  ramdisk : %d 字节 (cpio %d)" % (os.path.getsize(dst), len(raw)))
        for rel, t in texts.items():
            print("  %-26s nxmark=%2d" % (rel, t.count("nxmark")))
        alltxt = "\n".join(texts.values())
        for key in ("NXL U1 udevd", "NXL U2 settle", "NXL M7 syspart", "NXL M8 syspart",
                    "NXL PANIC", "NXL B1 dev moved", "NXL S13 no init", "NXLOOP=$!", "kill $NXLOOP",
                    "falling back to /dev/block/sda13", "falling back to /dev/block/sda8"):
            print("  %-36s %s" % (key, "OK" if key in alltxt else "MISSING"))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
        if chk:
            shutil.rmtree(chk, ignore_errors=True)


if __name__ == "__main__":
    main()
