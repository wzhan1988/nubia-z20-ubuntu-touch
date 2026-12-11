# 实现过程

本文按技术链路记录 NX627J 从“原厂 Android 11”到“可日常使用的 Ubuntu Touch 24.04”的完整移植过程。
逐日的原始操作与报错留在 [`docs/`](../docs/)，可复用的结论沉淀在 [`docs/IMPLEMENTATION.md`](../docs/IMPLEMENTATION.md)。
文中所有路径均相对于仓库根目录。

## 0. 目标与结果

| 项 | 值 |
| --- | --- |
| 设备 | nubia Z20 / NX627J（SM8150，8 GB RAM + 128 GB，双 DSI 屏） |
| 原系统 | Android 11（安全补丁 2022-02），bootloader 已解锁 |
| 目标系统 | Ubuntu Touch 24.04（Lomiri），Halium 11 |
| 内核 | LineageOS 17.1 下游内核 4.14.180（standalone kernel） |
| 构建方式 | UBports `halium-generic-adaptation-build-tools` + Lima Ubuntu 24.04 VM |
| 结果 | 可冷启动进入锁屏/桌面，显示、双屏触摸、WiFi、蓝牙、音频、通话、振动、相机取景、指纹、锁屏均可用的自用机 |

---

## 1. 取证、备份与判据

移植的第一原则是**先取证、再动手**。本机没有 root、没有串口引出、屏幕是唯一可见通道，
所以任何“看起来卡住”的现象都不能直接当结论。

### 1.1 分区与 boot 结构

`fastboot getvar` 确认：静态分区、A-only、无 `super`；`boot` 96 MiB、`dtbo` 24 MiB、`vendor` 960 MiB、`system` 5 GiB。

原厂 Android 11 的 `boot.img` 通过 EDL 直接 dump（`backup/images/lun4/boot.bin`）后解析：

- header **v2**，ramdisk 9.5 MB，独立 dtb 段 4.2 MB（16 个 FDT），`recovery_dtbo` 3.6 MB；
- 早期依据 Android 9 dump 得出的“header v1、无 ramdisk”结论被推翻；
- 板级 DTS overlay 全部在 `dtbo` 分区，**刷写时绝不能碰**。

据此改写 [`deviceinfo-nx627j`](../ubuntu-touch-port/deviceinfo-nx627j)：
`deviceinfo_bootimg_header_version="2"`、`deviceinfo_bootimg_prebuilt_dtb="nx627j-dtb-a11.bin"`、
内核用未压缩 `Image`、偏移与分区大小按实测填写。

### 1.2 EDL 全分区备份

`fastboot` 不能读分区，但 9008/EDL 可以。用 bkerler/edl + 自动匹配 Loader 打通 Sahara/Firehose，
[`backup-edl.sh`](../ubuntu-touch-port/backup-edl.sh) 一次 dump 出 LUN0–LUN5（跳过 111 GB 的 userdata，约 7.6 GB）：

```
backup/images/lun0..lun5/   # 按分区命名的 .img
backup/dump.log             # 日志
backup/gpt-all.txt          # 分区表
```

这份备份是后续所有刷写与救砖的回滚依据，也是“敢反复试”的前提。

### 1.3 判据硬性约束（代价最大的教训）

早期用“`ioreg` 里 USB 设备数 = 0”判断设备状态，结果 EDL(9008)、已关机、内核卡死三种状态
在主机侧表现完全相同，导致把“探针已执行但停在 EDL”误判为“探针没执行”，
进而错判启动链、否掉正确路线，浪费多轮刷写。

此后固定为：**判据必须是设备侧主动产生、主机侧只有一种解释的信号**。
例如让探针往 `misc` 写 BCB 让设备自己重启进 fastboot，进/不进是二值结果。

---

## 2. 启动链与内核

### 2.1 启动链结论

SM8150 标准链路：`PBL → XBL → ABL(fastboot) → kernel → ramdisk /init`。

原厂 cmdline 没有 `root=`/`init=`/`skip_initramfs`，因此内核必然执行 boot ramdisk 的 `/init`。
Android 11 是 legacy system-as-root：ramdisk 自带 first-stage init，建立 `dm-0` 后执行
`/system/bin/init second_stage`。

Halium 的 `/init` 则是 Debian initramfs-tools 脚本，`scripts/halium` 的 `mountroot()` 强依赖
cmdline 里的 `systempart=` 与 `datapart=`。**设备卡 nubia logo 的最直接原因**，就是
早期 `deviceinfo` 在 boot 镜像打包之后才补上这两个参数，导致 init 走到
`halium_panic "Couldn't find a system partition."`，屏幕没有任何输出。

完整取证见 [`BOOT-CHAIN.md`](../ubuntu-touch-port/BOOT-CHAIN.md)。

### 2.2 内核配置

源码：`gesangtome/android_kernel_nubia_sm8150`，分支 `lineage-17.1`，内核 4.14.180。
必须在虚拟机**原生磁盘**内编译（macOS 共享目录大小写不敏感，会丢 `xt_TCPMSS.c`/`xt_tcpmss.c`
这类同名文件）。关键配置：

```
CONFIG_DEVTMPFS / FHANDLE / SYSVIPC / IPC_NS / NET_NS / PID_NS / USER_NS / UTS_NS / VT
# CONFIG_DEBUG_INFO is not set      # clang DwarfDebug 崩溃
# CONFIG_MODVERSIONS is not set    # __crc_* 绝对符号导致 lld relocation 报错
```

补充的板级/功能配置：`CONFIG_SPECTRA_CAMERA=y`（相机）、`CONFIG_SECURITY_SELINUX=y`
（配合 cmdline `security=selinux`）、以及 WiFi/蓝牙所需的 vendor 模块 ABI 对齐。

### 2.3 cmdline、dtb 与 boot 打包

[`deviceinfo-nx627j`](../ubuntu-touch-port/deviceinfo-nx627j) 中的 cmdline 在原厂参数后追加：

```
console=tty0 systempart=/dev/disk/by-partlabel/system datapart=/dev/disk/by-partlabel/userdata
```

`systempart`/`datapart` 是 Halium init 找 rootfs 的唯一依据；`console=tty0` 用于让内核 panic
显示在屏幕上（本机无 UART）。

dtb 使用从真机 boot 分区抽出的 `nx627j-dtb-a11.bin`，由 mkbootimg 写入独立 dtb 段。
[`make-Image-dtb.sh`](../ubuntu-touch-port/make-Image-dtb.sh) 仅用于旧路线：把 SoC 级
dtb 表拼到未压缩 `Image` 尾部（`Image.gz-dtb`），当前 header v2 路线不再需要。

### 2.4 首次刷写与回滚

[`flash-ubuntu-touch.sh`](../ubuntu-touch-port/flash-ubuntu-touch.sh) 固化流程：

1. 检查 fastboot；
2. **必做** `fastboot oem nubia_unlock NUBIA_NX627J`（本机型分区写保护）；
3. 只刷 `boot` 与 `system`，**绝不碰 `dtbo`**；
4. 重启并观察 USB/屏幕。

异常时可 [`restore-stock-boot.sh`](../ubuntu-touch-port/restore-stock-boot.sh) 回原厂 boot，
或用 EDL 写回全分区备份救砖。

---

## 3. 根文件系统与开机

系统镜像为 3.2 GB sparse `system`，`userdata`（111 GB）挂到 `/userdata` 并 bind 为 `/home`，
[`z20-userdata-setup.service`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/system/z20-userdata-setup.service)
保证在会话启动前完成。

首次启动的几个硬问题：

- **Android 容器必须晚于 multi-user.target 启动**，不能与之互斥；
- **SELinux 必须同时有内核参数 `security=selinux`**，仅 `selinux=1` 在该内核上无效；
- vendor SELinux 策略必须用 `dd` 整块写入加载，分块 `cat` 写入返回 `EINVAL`；
- 内核链接参数必须与原厂内核一致，否则循环重启；
- GPU/binder 节点开机为 `0600 root`，需要重新 `udevadm trigger` 并补权限；
- HWC 版本适配见 §4.1。

上述动作由
[`z20-boot-watchdog.sh`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/z20-boot-watchdog.sh)
兜底：等容器、触发 udev、加载 SELinux/HWC、必要时补启 lightdm、检查 PulseAudio 声卡。
看门狗只在“没起来”时动手，避免在 Lomiri 渲染中反复重启造成 `mir_buffer` 失效。

根分区只有 4.8 GB。journald 默认上限会把根盘写满，导致 lomiri 无法创建
`/tmp/.X0-lock`，`Mir fatal error: Cannot create X11 lockfile!`，图形会话直接起不来。
最终用最高优先级 drop-in
[`zz-z20-cap.conf`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/journald.conf.d/zz-z20-cap.conf)
限制 `SystemMaxUse=64M` / `SystemKeepFree=256M`。

---

## 4. 显示链路（本项目的核心难点）

### 4.1 HWC 版本适配

设备 vendor 只提供 HWC 2.4 服务，而 Lomiri/qtmir 客户端请求 HWC 2.1。做法是修改对应共享库中的
版本字符串做兼容，避免“合成器找不到 composer”导致的启动失败。

### 4.2 qtmir 与单屏补丁

Lomiri 没有成熟的多屏方案，初始会把 DSI-1/DSI-2 都当外接屏，进入
“Your device is now connected to an external display”模式。解决方式是在 qtmir 中新增
`applyNubiaScreenConfiguration`：按 `~/.config/nubia-screen-mode` 选择前屏/背屏，
只启用目标输出（前屏 1080 宽、scale 2.625；背屏 720 宽、scale 1），并在
`createScreensController` 的会话启动阶段调用一次。

补丁源码与构建方案见
[`patches/nubiascreenmode.cpp`](../ubuntu-touch-port/patches/nubiascreenmode.cpp)、
[`patches/qtmir-nubia-screen-mode.patch`](../ubuntu-touch-port/patches/qtmir-nubia-screen-mode.patch)、
[`qtmir-build-plan.md`](../ubuntu-touch-port/qtmir-build-plan.md)。

**已知缺陷**：补丁在 `createScreensController` 与 `DisplayConfigurationPolicy::apply_to`
两处都会触发，应用启动时会重复下发显示配置，导致 Mir 重建缓冲并报
`mir_buffer_is_valid() is false`，表现为应用卡加载。三次修复尝试（idem/idem2/firstapply）
都因自编库与设备上的 Mir 1.8.3 非二进制等价而失败，已全部回滚，当前使用
“官方库 + Nubia 单屏补丁”的稳定版本。彻底修复需要在匹配的构建基线上重编。

### 4.3 显示环境变量注入

仅通过 `/etc/environment` 或 lightdm drop-in 设置 EGL 库路径无效——LightDM 会清洗传给合成器的
环境变量，必须在 lomiri-system-compositor 启动脚本中直接注入，见
[`z20-mir-env.conf`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/user/lomiri-full-greeter.service.d/z20-mir-env.conf)。

libdeviceinfo 查找设备配置时，文件名与 YAML 顶层键必须与 Android 码名完全一致，并包含
`Names:` 列表，否则抛“配置未找到”。

### 4.4 面板、背光与亮度

- 面板电源变更后背光可能被驱动重置为默认值 736；非活动面板的重置会持续约 10 秒。
  [`nubia-panel-guard`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/nubia-panel-guard)
  以 **~40 ms** 周期把非活动面板背光压回 0，否则会出现可见的背屏闪烁。
  同时它对非活动面板的触摸设备做 `EVIOCGRAB` 独占，防止在暗屏上误触点亮屏 UI。
- `ut-backlight-fix.service` 用 tmpfs 遮蔽 `/sys/class/backlight` 以隐藏错误的 WLED 节点，
  但**必须**在 tmpfs 中为 `panel0-backlight` 建 symlink，否则 repowerd 找不到背光节点，
  亮度滑块彻底失效。
- 自动亮度需要在 repowerd 的 `config-default.xml` 中补 9 个 lux 阈值与 10 档背光值，
  并打开 `config_automatic_brightness_available`；重启 repowerd 后还要按 GSettings
  重新 `userAutobrightnessEnable true`。[`z20-brightness-check`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/z20-brightness-check)
  在开机时重建 symlink、恢复异常为 0 的亮度，并同步自动亮度开关。

### 4.5 屏幕切换

切换由三部分组成：

1. `/usr/local/sbin/nubia-screen-apply` 下发显示配置；
2. `nubia-screen-sync` 守护监听 GSettings 与 mode 文件并保持一致；
3. `nubia-panel-guard` 负责触摸独占与背光压制。

切换应用与 GSettings schema 见
[`patches/nubia-screen-switch/`](../ubuntu-touch-port/patches/nubia-screen-switch)。
为避免“先亮一块黑屏、内容再闪进来”，切换全程把两块屏背光写 0，等目标输出真正开始渲染后
再一次性点亮。

**开机必须回到正面屏**：`~/.config/nubia-screen-mode` 是持久化的，上次停在背屏时重启会
正面全黑。[`z20-screen-mode-boot`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/z20-screen-mode-boot)
在会话启动前同时重置 mode 文件与 GSettings，避免 `nubia-screen-sync` 以 GSettings 为准把系统切回背屏。

---

## 5. 输入、旋转与屏幕键盘

- 副屏触摸会被 libinput 误判为平板设备并忽略，需要 udev 规则强制标记为触摸屏
  （[`72-nubia-touch.rules`](../ubuntu-touch-port/patches/nubia-screen-switch/72-nubia-touch.rules)）。
- 单屏模式下非活动面板的触摸仍会转发到活动屏，必须 `EVIOCGRAB` 独占（见 §4.4）。
- `sensorfwd` 启动早于 Android Sensors HAL 时会拿到空列表且不重试；新增
  [`ut-sensors-hal-wait.service`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/system/ut-sensors-hal-wait.service)
  等 HAL 就绪（超时 240 s）后再启动。方向传感器在该设备上跳变严重，最终把应用方向锁为竖屏。
- 屏幕键盘不弹出：Android 指纹 HAL 持有 `/dev/uinput`，创建了带字母键的
  `uinput_nav` 虚拟键盘，Mir/libinput 把它识别为物理键盘，于是系统级禁用 OSK。
  除加 udev 忽略规则外，还让 maliit 随 `lomiri-full-greeter` 启停，避免
  lightdm 重启后留下断开的 Mir 连接导致键盘永久不出现。

---

## 6. 音频

### 6.1 输出

PulseAudio 若早于 Android 音频 HAL 启动，`module-droid-discover` 探测不到声卡，只创建假 SCO
null sink → 扬声器无声而蓝牙正常。修复为：应用启动器自检 + 开机看门狗检测到缺少 droid 声卡时
重启 PA 并等待主 sink，随后设为默认输出。

铃声预览无声则由 media-hub 崩溃引起，切换 GStreamer 后端绕过。

### 6.2 通话上行

现象是下行正常、上行纯静音，`parecord` 的 `MAXABS=0`。容器日志显示语音上行走了
`voice-dmic-ef → dmic-endfire`（数字麦），而本机手持麦克风是模拟麦（AMIC/ADC7）。
把 `/vendor/etc/mixer_paths_tavil.xml` 中 `voice-dmic-ef` 的控制序列替换为与
`handset-mic` 一致的 AMIC 链路后，真机通话双向正常。

**教训**：为验证补丁反复重启 telephony/PulseAudio 会打乱容器音频策略，出现“通话 active
但听筒约 1 秒后被拆掉”的假故障。遇到通话音频异常，优先做一次干净整机重启。

### 6.3 录音

录音全零的根因不在 mixer，而在音频策略：`audio_policy_configuration.xml` 的
`primary input` 路由缺少 Built-In Mic，PA 按优先级选了 FM Tuner，HAL 走 FM 虚拟录音。
在 `primary input` 的 sources 中补上 `Built-In Mic` / `Built-In Back Mic` 后，
HAL 改走 `audio-record` + AMIC，录音自测 `MAXABS=15418`。

录像另有一条链路：`camera_service` 的 `MediaRecorderClient::start()` 找不到
`android.media.IMediaRecorderObserver`，新增
[`ut-media-recorder-observer.service`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/system/ut-media-recorder-observer.service)
以 systemd 常驻方式注册该接口。

---

## 7. 网络、蓝牙与电话

### 7.1 WiFi

原厂 `wlan.ko` 与设备内核的 `cfg80211` 内部结构不一致，直接用会越界崩溃甚至循环重启。
处理方式：只改驱动源码、针对当前内核结构重编 `wlan.ko`，把模块放进 boot ramdisk 的
`/lib/wlan.ko`，init 复制到 `/newroot/root/modules/wlan.ko`（**不能放 `/usr/lib/modules`**，
会被 systemd 的空目录机制清掉），再由
[`ut-wlan.service`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/system/ut-wlan.service)
在 NetworkManager 之前 `insmod`。

### 7.2 蓝牙

- 原厂 dtbo 把 GENI UART 的 `pinctrl-0`（default 状态）配成 `function gpio`，只有
  active/sleep 才是 `qup13`。内核 probe 默认选 default，导致引脚没切到 UART。
  在 `msm_geni_serial.c` 的 probe 阶段显式使用 `active` 状态。
- `btpower` 驱动的 WCN3990 电源域 regulator 在 DTS 中未定义，全部退化为 dummy regulator，
  需要补齐/绕过才能正常上电。
- 原厂 BT MAC 首字节高两位为 `00` 时会被 bluebinder 判为私有随机地址并主动退出，
  需调整 `/mnt/vendor/persist/bluetooth/.bt_nv.bin` 首字节。
- `bluebinder` 启动超时会导致整机卡死，保持 mask。
- GENI UART 寄存器回读会导致整机卡死，相关调试代码必须移除。

### 7.3 电话

ofono 在 Android 11 高通平台默认的 rilplugin 依赖已不存在的 `/dev/socket/rild`，
必须显式启用 `binderplugin` 并配置 slot 路径：

- `libdeviceinfo` 旧版没有 `OfonoPlugin` 配置键，用 systemd drop-in 强覆盖启动参数；
- `/etc/ofono/binder.conf` 必须写 slot 路径，否则报 `Missing path for slot`；
- radio 用户需加入 `android_graphics` 组以访问 `/dev/hwbinder`；
- systemd `Environment=` 含空格的值必须加引号，否则被按空格拆开；
- **禁止修改 `rild.service` 的 ExecStart**：`wait-and-detect-rild` 是 `/run/ril_ofono_env`
  的唯一生成者，改坏会导致 ofono 启动失败、电话无网络。

运营商名称中文化采用 `LD_PRELOAD` 微补丁，不重编 ofono：钩住 libdbus 的
`dbus_message_iter_append_basic`，把 `CMCC`/`CU`/`CT` 等映射为中文名。
源码 [`z20-operator-name.c`](../ubuntu-touch-port/z20-device-scripts/src/z20-operator-name.c)，
通过独立 drop-in 追加 `LD_PRELOAD`，不改 ofono 本体与既有 drop-in。

### 7.4 网络小坑

设备只解析出 IPv6 而链路不通时，所有请求会超时；禁用 IPv6 或调整 `gai.conf` 优先 IPv4 即可。

---

## 8. 相机、振动与指纹

### 8.1 相机

相机能打开但黑屏，根因是内核没有编译高通 Spectra 相机驱动（`CONFIG_SPECTRA_CAMERA` 未设置）。
启用后还需：

- 修 OIS 驱动 `LC898124/OisInter.c` 的浮点运算（内核态无 FPU）；
- 关闭独立的 AWB 色温传感器 `CONFIG_TCS3707`（大量浮点，非主相机必需）；
- 新增 `ut-apex-art-fix.service`：`libandroidicu.so` 的绝对符号链接指向空的
  `/apex/com.android.art`，会把相机进程加载崩，开机时把 `com.android.art.release`
  bind mount 到 `com.android.art`。

### 8.2 振动

AW8695 驱动默认节点名 `vibrator_aw8695` 不被 hfd-service 识别，改为标准 `vibrator`；
驱动默认没有波形序列，触发时播放空波形，需在播放逻辑中指定已验证的波形编号。
调试时优先走 hfd-service 的 D-Bus 接口，直接读 sysfs 可能触发 i2c 阻塞把串口卡死。

### 8.3 指纹

- biometryd 早于指纹 HAL 注册时以状态码 78 退出，而默认 `RestartPreventExitStatus=78`
  导致永不重试 → drop-in 清空该配置并 `Restart=always`；
- AppArmor 关闭 + SELinux 启用时，biometryd 取不到 AppArmor 标签会断言崩溃 →
  注入 `BIOMETRYD_DBUS_SKELETON_IS_RUNNING_UNDER_TESTING=1`；
- `/dev/sg2`（UFS RPMB）默认 `0600 root:system`，gatekeeper 打不开 → 开机服务改为 `0660`；
- `Biometryd.available` 是启动时的一次性快照，必须保证图形会话在 biometryd 之后启动；
- 双指纹传感器模板分别存于两侧 TA：录入前先在锁屏按压目标侧把 `sys.fp.auth_ta`
  切到该侧，再用 PIN 解锁、进设置新增指纹，全程只按目标侧；锁屏认证会自动双边监听；
- 左侧传感器中断 GPIO 未被驱动成功申请，硬件层面无中断，当前仅右侧可录入/解锁。

---

## 9. 电源、时钟与稳定性

### 9.1 电源键锁屏

链路：电源键 → repowerd 熄屏 → Lomiri `Powerd.status=Off` → `PromptLock()` → 会话内 greeter。

根因很隐蔽：phablet 早期为免密登录被加入 `nopasswdlogin` 组，`CanLock()` 对该组成员恒返回
false，`PromptLock()` 静默无动作。执行 `gpasswd -d phablet nopasswdlogin` 即可，开机自动登录
不受影响（`pam_permit.so` 不检查该组）。不要用 `dm-tool lock` 验证——本机独立 greeter 会话会黑屏。

### 9.2 开机时钟

`qpnp-rtc` 在设备树没有 `qcom,qpnp-rtc-write` 属性，注册的是只读 ops，`RTC_SET_TIME`
直接 `EINVAL`，DT 又不能动。软件兜底：

- [`z20-clock-save`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/z20-clock-save)
  每 10 分钟把 epoch 写入 `/var/lib/z20/last-clock`；
- [`z20-clock-restore`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/z20-clock-restore)
  在 `sysinit.target` 阶段读取，仅当当前时间早于保存值时 `date -s` 向前设置；
- 联网后 NTP 再校正，无累积偏差。

### 9.3 其他稳定性修复

- 根分区 journald 限容（§3）；
- 开机清理残留 `/tmp/.X0-lock` 与 X11 socket，避免 Xwayland 撞旧锁；
- 半安装的 click 应用会污染启动链路，导致所有 click 应用“有图标无窗口”：
  **禁止从 `/tmp` 安装 click**，发现图标与 `click list` 不一致立即清理；
- `mtp-server-usb-moded-watcher` 依赖不存在的 `com.meego.usb_moded`，每分钟失败 32 次，
  用用户级 mask 停掉；
- `ayatana-indicator-keyboard` 是 X11 专用，在 Mir 会话中会断言崩溃，mask；
- 锁屏 Infographics 在数据源未就绪时空值报错刷日志，QML 加空值保护。

---

## 10. 应用层

### 10.1 录音机

click 应用 `com.example.recorder`：QML 界面 + Python 标准库后端，录音/回放/删除，
文件存 `~/Music/Recordings`。

### 10.2 声轨（musicdl-web）

基于 [musicdl](https://github.com/CharlesPikachu/musicdl) 的 Web 播放器，难点在“搜索慢且会卡界面”：

- 后端直接驱动 musicdl 的 `_search`，监听结果列表增长，用 SSE 逐条推给前端；
- 每个音源独立线程 + 单源超时看门狗，慢源不拖垮整个界面；
- 音频走后端代理（支持 Range），搜索时已解析直链，即点即放；
- 下载分块并实时显示进度；
- 前端改成 Suru/Lomiri 设计语言，歌词并入播放页；
- 播放列表/下载历史/播放记录持久化，点歌自动入列，冷启动续播；
- 锁屏/后台由守护进程按同步队列切歌（UT 退后台会对整个 cgroup 发 SIGSTOP，
  应用内无法后台播放）；
- QtWebEngine 会缓存主文档，升级前端后必须给 URL 加 `?t=Date.now()`。

### 10.3 小说阅读器

QML 前端 + Python 标准库后端（后端用 systemd-run 脱离应用 cgroup，避免退后台被冻结）：

- 本地 TXT 阅读：分页、左右翻页跟手动画、目录、进度持久化；
- 在线书源：实现 legado/阅读 3.0 规则的简化解析子集（`class./id./tag.` 链、CSS、`@text`
  等提取、`rule##正则##替换`、`searchUrl` 模板），支持导入 JSON 书源与链接导入；
- 搜索全部启用书源并发、流式返回、可随时停止；
- 正文净化：内置通用规则 + 导入了可编译的 legado 净化规则；
- 交互修复：加入失败不跳转、加入后目录后台加载、打开新书先清空旧内容防闪旧书；
- 进度修复：书架数据不再只启动加载一次；防抖保存绑定书籍 ID 与章节号；章节请求带序号
  与书籍 ID 校验，避免迟到响应覆盖当前内容；
- 排版：正文统一换行、逐行去首尾空白并加两个全角空格做首行缩进（不能用 `\s` 正则，
  Z20 的 Qt 上会误伤汉字）；目录下滑后浮出“置顶”按钮。

### 10.4 互传（lanshare）

UT 端（QML + Python 标准库）与鸿蒙端（ArkTS）共用协议 v1：

- UDP 8899 广播发现（1.5 s 一次，收到广播后随机延迟单播回应）；
- HTTP 同端口 REST：配对、文字、文件、目录浏览；
- 消息 JSONL 落盘，附件在 `~/Downloads/lanshare`；
- 鸿蒙端申请数据传输长时任务，切后台不断传；UT 端修复输入框异色与键盘避让。

---

## 11. 时间线

| 日期 | 里程碑 |
| --- | --- |
| 12-03 | 启动链取证；ramdisk/system-as-root 多次证伪；确定判据硬性约束 |
| 12-04 | EDL 恢复官方 Android；全分区备份；重梳理 standalone kernel 路线 |
| 12-05 | Halium boot 打通，systemd 首次启动 |
| 12-07 | 触摸；音频输出；Lomiri 会话；应用启动慢定位 |
| 12-08 | WiFi/蓝牙/振动/亮度/自动旋转/相机取景/应用列表 |
| 12-09 | 冷启动自动进桌面；屏幕键盘；ofono binder；通话；声轨第一版 |
| 12-10 | 通话 AMIC 上行；录音路由；指纹；运营商中文化；电源键锁屏；时钟；亮度自检 |
| 12-11 | qtmir 显示补丁三次尝试与回滚；小说阅读器；互传双端；声轨改版 |
| 12-12 | 小说阅读器：目录置顶、切书进度、搜索后台化、正文净化 |

## 12. 复现建议

1. **先备份再刷机**，并确认 EDL 回滚链路可用；
2. 严格按 [`docs/IMPLEMENTATION.md`](../docs/IMPLEMENTATION.md) 的“硬性约束 / 死路清单 / 红线”执行，不要重复已证伪的路线；
3. 每次只改一个变量，判据必须唯一；
4. 验证优先 `systemctl restart lightdm`，不要为单个改动反复整机重启，更不要零碎重启
   telephony / PulseAudio；
5. 已稳定的功能先登记红线，再讨论优化。
