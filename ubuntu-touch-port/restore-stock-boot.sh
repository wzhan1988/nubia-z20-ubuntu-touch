#!/bin/bash
# 恢复原厂 boot 分区（救砖 / 回滚）
# 依据：backup/images/lun4/boot.bin = 本机 Android 11 原厂 boot 分区 EDL dump（96 MiB）
set -e
cd "$(dirname "$0")"

IMG="backup/images/lun4/boot.bin"

if [ ! -f "$IMG" ]; then
    echo "缺少备份 $IMG" >&2
    exit 1
fi

if ! fastboot devices | grep -q .; then
    echo "没有 fastboot 设备。先让手机进入 bootloader：" >&2
    echo "  长按电源键 15 秒强制关机 → 按住音量下 + 电源键 → 出现 fastboot 界面" >&2
    exit 1
fi

SIZE=$(wc -c < "$IMG")
if [ "$SIZE" -ne 100663296 ]; then
    echo "备份大小异常：$SIZE（应为 100663296）" >&2
    exit 1
fi

# 硬性约束：每次刷写前必须解锁分区写保护
fastboot oem nubia_unlock NUBIA_NX627J
fastboot flash boot "$IMG"
fastboot reboot

echo "已恢复原厂 boot，手机应正常启动 Android。"
