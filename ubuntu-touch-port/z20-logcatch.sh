#!/bin/bash
# Z20 开机日志循环捕获
# 每次开机新建 Runs 目录，持续跟随：内核 dmesg / systemd journal / lightdm / Android logcat
# 日志落 /home（userdata 持久分区），重启后仍可读取
set -u

BASE=/home/phablet/z20-boot-logs
KEEP=8
mkdir -p "$BASE"
chown phablet:phablet "$BASE" 2>/dev/null

RUN="$BASE/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$RUN/pstore"
exec >>"$RUN/runner.log" 2>&1
echo "=== capture start $(date '+%F %T') boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null) ==="

# 保留最近 KEEP 份，删更旧的
ls -1d "$BASE"/20* 2>/dev/null | sort | head -n -"$KEEP" | xargs -r rm -rf

# 0) pstore / 上次 panic 快照
cp -a /sys/fs/pstore/. "$RUN/pstore/" 2>/dev/null

# 1) 内核日志：先输出环形缓冲区全部历史，再持续跟随
dmesg -w >"$RUN/kernel.log" 2>&1 &

# 2) systemd journal：本次开机全部历史 + 持续跟随
journalctl -b -f -o short-precise --no-pager >"$RUN/journal.log" 2>&1 &

# 3) LightDM / 会话日志（文件不存在时自动重试打开）
tail -n +1 -F --retry \
  /var/log/lightdm/lightdm.log \
  /var/log/lightdm/seat0-greeter.log \
  >>"$RUN/lightdm.log" 2>/dev/null &

# 4) Android 容器 logcat：循环等待容器 RUNNING 后持续抓取，容器重启自动重连
(
  while :; do
    if lxc-info -n android -s 2>/dev/null | grep -q RUNNING; then
      lxc-attach -n android -- /system/bin/logcat -v threadtime -b all \
        >>"$RUN/logcat.log" 2>>"$RUN/logcat.err"
    fi
    echo "=== logcat reconnect $(date '+%F %T') ===" >>"$RUN/logcat.err"
    sleep 5
  done
) &

echo "=== all capturers spawned $(date '+%F %T') ==="
wait
