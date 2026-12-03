#!/bin/bash
# 检查 build-tools/ota/ 里 prepare-fake-ota.sh 需要的 6 个文件是否齐备且内容像真的
# 用法：bash tools/check-ota.sh
cd "$(dirname "$0")/.." || exit 1
OTA="build-tools/ota"

check() {
    local f="$1" magic="$2" min="$3" name="$4"
    local p="$OTA/$f"
    if [ ! -f "$p" ]; then
        printf '  %-46s 缺失\n' "$f"
        return 1
    fi
    local size got
    size=$(wc -c <"$p" | tr -d ' ')
    got=$(od -An -tx1 -N6 "$p" | tr -d ' \n')
    if [ -n "$magic" ] && [[ "$got" != $magic* ]]; then
        printf '  %-46s 大小 %s，但文件头是 %s（不是 %s）——大概是下载到了错误页\n' "$f" "$size" "$got" "$name"
        return 1
    fi
    if [ "$size" -lt "$min" ]; then
        printf '  %-46s 只有 %s 字节，太小\n' "$f" "$size"
        return 1
    fi
    printf '  %-46s OK  %s 字节\n' "$f" "$size"
    return 0
}

echo "检查目录：$OTA"
fail=0
check image-signing.tar.xz        fd377a585a00 1024          "xz 压缩包"      || fail=1
check image-signing.tar.xz.asc    ""           1             "PGP 签名"       || fail=1
check image-master.tar.xz         fd377a585a00 1024          "xz 压缩包"      || fail=1
check image-master.tar.xz.asc     ""           1             "PGP 签名"       || fail=1
check ubuntu-touch-android9plus-rootfs-arm64.tar.gz 1f8b 104857600 "gzip 压缩包" || fail=1
check halium_halium_arm64.tar.xz  fd377a585a00 104857600     "xz 压缩包"      || fail=1

echo
if [ "$fail" = "0" ]; then
    echo "全部齐了，可以跑："
    echo "  cd build-tools && ./prepare-fake-ota.sh out/device_nx627j.tar.xz ota"
else
    echo "还有文件没下好，见上面标了「缺失 / 太小 / 文件头不对」的行。"
fi
