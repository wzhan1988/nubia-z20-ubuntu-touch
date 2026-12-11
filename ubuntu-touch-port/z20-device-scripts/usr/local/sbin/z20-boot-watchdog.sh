#!/bin/sh
# Z20 boot watchdog: Android container + device perms + SELinux/HWC + display + speaker
i=0
while [ $i -lt 60 ] && [ ! -e /vendor/bin/hw ]; do sleep 1; i=$((i+1)); done
if [ "$(systemctl is-active lxc-android-config.service 2>/dev/null)" != "active" ]; then
    systemctl start lxc-android-config.service
fi
i=0
while [ $i -lt 90 ]; do
    if lxc-info -n android 2>/dev/null | grep -q '^State:.*RUNNING'; then break; fi
    sleep 1; i=$((i+1))
done
# udev rules must be re-applied: binder/GPU nodes are 0600 root at boot
udevadm trigger --action=add
udevadm settle
i=0
while [ $i -lt 60 ] && [ ! -e /sys/fs/selinux/load ]; do sleep 1; i=$((i+1)); done
systemctl start ut-hwc-fix.service
sleep 3
# lightdm 由 graphical.target 启动。这里只做兜底：它没起来时补一次 start。
# 2026-12-10 实测：restart lightdm 会在 lomiri 渲染中重配显示（mir_buffer 失效/整屏黑帧），
# 并留下指向死进程的 /tmp/.X0-lock，导致 greeter 反复 "Mir failed to start"。
if [ "$(systemctl is-active lightdm.service 2>/dev/null)" != "active" ] && [ ! -S /run/mir_socket ]; then
    if [ -f /tmp/.X0-lock ]; then
        kill -0 "$(cat /tmp/.X0-lock 2>/dev/null)" 2>/dev/null || rm -f /tmp/.X0-lock /tmp/.X11-unix/X0
    fi
    systemctl start lightdm.service
fi
# PulseAudio 早于 Android 音频 HAL 启动时只加载 sink.fake.sco（null sink），
# 没有 module-droid-card → 扬声器无声（蓝牙正常）。重启 phablet 的 PA 直到 droid_card 出现。
i=0
while [ $i -lt 6 ]; do
    if sudo -u phablet env XDG_RUNTIME_DIR=/run/user/32011 pactl list short cards 2>/dev/null | grep -q droid_card; then
        break
    fi
    sudo -u phablet env XDG_RUNTIME_DIR=/run/user/32011 systemctl --user restart pulseaudio 2>/dev/null
    sleep 5
    i=$((i+1))
done
exit 0
