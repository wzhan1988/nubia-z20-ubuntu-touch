<div align="right">

**English** · [简体中文](IMPLEMENTATION.zh-CN.md)

</div>

# Implementation walkthrough

This document records the complete path from "stock Android 11" to a "daily-usable Ubuntu Touch 24.04"
on the NX627J, following the technical chains involved, including the key trade-offs, the routes that
failed, and how each result was verified. All paths are relative to the repository root.

## 0. Goal and outcome

| Item | Value |
| --- | --- |
| Device | nubia Z20 / NX627J (SM8150, 8 GB RAM + 128 GB, dual DSI panels) |
| Original system | Android 11 (security patch 2022-02), bootloader unlocked |
| Target system | Ubuntu Touch 24.04 (Lomiri), Halium 11 |
| Kernel | LineageOS 17.1 downstream kernel 4.14.180 (standalone kernel) |
| Build method | UBports `halium-generic-adaptation-build-tools` + Lima Ubuntu 24.04 VM |
| Result | Cold boots to the lock screen/desktop; display, dual-screen touch, WiFi, Bluetooth, audio, telephony, vibration, camera preview, fingerprint and screen lock all usable as a daily driver |

---

## 1. Forensics, backup and evidence criteria

The first rule of porting is **gather evidence before touching anything**. This device has no root, no
exposed serial port, and the screen is the only visible channel, so any "it looks stuck" observation
cannot be treated as a conclusion by itself.

### 1.1 Partition layout and boot structure

`fastboot getvar` confirmed: static partitions, A-only, no `super`; `boot` 96 MiB, `dtbo` 24 MiB,
`vendor` 960 MiB, `system` 5 GiB.

The stock Android 11 `boot.img` was dumped directly over EDL (`backup/images/lun4/boot.bin`) and parsed:

- header **v2**, ramdisk 9.5 MB, separate dtb section 4.2 MB (16 FDTs), `recovery_dtbo` 3.6 MB;
- the earlier conclusion "header v1, no ramdisk", drawn from an Android 9 dump, was disproved;
- all board-level DTS overlays live in the `dtbo` partition and **must never be touched when flashing**.

[`deviceinfo-nx627j`](../ubuntu-touch-port/deviceinfo-nx627j) was rewritten accordingly:
`deviceinfo_bootimg_header_version="2"`, `deviceinfo_bootimg_prebuilt_dtb="nx627j-dtb-a11.bin"`,
an uncompressed `Image` for the kernel, and offsets/partition sizes taken from measurements.

### 1.2 Full-partition EDL backup

`fastboot` cannot read partitions, but 9008/EDL can. Using bkerler/edl with automatic Loader matching to
bring up Sahara/Firehose, [`backup-edl.sh`](../ubuntu-touch-port/backup-edl.sh) dumps LUN0–LUN5 in one go
(skipping the 111 GB userdata, about 7.6 GB total):

```
backup/images/lun0..lun5/   # .img files named after partitions
backup/dump.log             # log
backup/gpt-all.txt          # partition table
```

This backup is the rollback basis for every subsequent flash and for brick recovery, and the precondition
for "daring to try repeatedly".

### 1.3 Evidence criteria (the most expensive lesson)

Early on, "USB device count in `ioreg` == 0" was used to judge device state. But EDL (9008), powered off,
and a hung kernel all look identical from the host side, which led to "the probe ran but stopped in EDL"
being misread as "the probe never ran", and thus to a wrong boot chain conclusion, rejecting a correct
route and wasting several flash cycles.

Since then the rule is fixed: **the criterion must be a signal actively produced by the device and having
exactly one interpretation on the host side**. For example, have the probe write a BCB to `misc` so the
device reboots into fastboot by itself; entering or not entering is then a binary result.

---

## 2. Boot chain and kernel

### 2.1 Boot chain conclusion

Standard SM8150 chain: `PBL → XBL → ABL(fastboot) → kernel → ramdisk /init`.

The stock cmdline has no `root=`/`init=`/`skip_initramfs`, so the kernel necessarily executes the `/init`
in the boot ramdisk. Android 11 is legacy system-as-root: the ramdisk carries its own first-stage init,
which sets up `dm-0` and then execs `/system/bin/init second_stage`.

Halium's `/init` is instead a Debian initramfs-tools script, and `mountroot()` in `scripts/halium` depends
hard on `systempart=` and `datapart=` in the cmdline. **The most direct cause of the device hanging on the
nubia logo** was that early `deviceinfo` added these two parameters only after the boot image had been
packaged, so init reached `halium_panic "Couldn't find a system partition."` with no output on screen.

Full forensics in [`BOOT-CHAIN.md`](../ubuntu-touch-port/BOOT-CHAIN.md).

### 2.2 Kernel configuration

Source: `gesangtome/android_kernel_nubia_sm8150`, branch `lineage-17.1`, kernel 4.14.180.
It must be built on the VM's **native disk** (macOS shared directories are case-insensitive and lose files
such as `xt_TCPMSS.c`/`xt_tcpmss.c`). Key options:

```
CONFIG_DEVTMPFS / FHANDLE / SYSVIPC / IPC_NS / NET_NS / PID_NS / USER_NS / UTS_NS / VT
# CONFIG_DEBUG_INFO is not set      # clang DwarfDebug crashes
# CONFIG_MODVERSIONS is not set    # __crc_* absolute symbols break lld relocation
```

Additional board/feature options: `CONFIG_SPECTRA_CAMERA=y` (camera), `CONFIG_SECURITY_SELINUX=y`
(together with the `security=selinux` cmdline), plus the module ABI alignment required for WiFi/Bluetooth.

### 2.3 cmdline, dtb and boot packaging

The cmdline in [`deviceinfo-nx627j`](../ubuntu-touch-port/deviceinfo-nx627j) appends to the stock values:

```
console=tty0 systempart=/dev/disk/by-partlabel/system datapart=/dev/disk/by-partlabel/userdata
```

`systempart`/`datapart` are the only basis on which Halium's init finds the rootfs; `console=tty0` makes
kernel panics visible on the screen (this device has no UART).

The dtb is `nx627j-dtb-a11.bin`, extracted from the real device's boot partition and written by mkbootimg
into the separate dtb section. [`make-Image-dtb.sh`](../ubuntu-touch-port/make-Image-dtb.sh) is only used
by the old route: appending the SoC-level dtb table to an uncompressed `Image` (`Image.gz-dtb`), which the
current header v2 route no longer needs.

### 2.4 First flash and rollback

[`flash-ubuntu-touch.sh`](../ubuntu-touch-port/flash-ubuntu-touch.sh) codifies the procedure:

1. check fastboot;
2. **mandatory** `fastboot oem nubia_unlock NUBIA_NX627J` (partition write protection on this model);
3. flash only `boot` and `system`, **never touch `dtbo`**;
4. reboot and watch USB/screen.

If something goes wrong, [`restore-stock-boot.sh`](../ubuntu-touch-port/restore-stock-boot.sh) restores the
stock boot, or write the full-partition EDL backup back to recover.

---

## 3. Root filesystem and boot

The system image is a 3.2 GB sparse `system`; `userdata` (111 GB) is mounted at `/userdata` and bind-mounted
as `/home`, ensured before the session starts by
[`z20-userdata-setup.service`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/system/z20-userdata-setup.service).

Several hard problems on first boot:

- **The Android container must start after multi-user.target**, and must not be mutually exclusive with it;
- **SELinux requires the kernel argument `security=selinux`**; `selinux=1` alone does not work on this kernel;
- the vendor SELinux policy must be written and loaded in one block with `dd`; writing it in chunks with
  `cat` returns `EINVAL`;
- the kernel link parameters must match the stock kernel, otherwise the device reboot-loops;
- GPU/binder nodes come up as `0600 root` and need `udevadm trigger` plus permission fixes;
- HWC version adaptation is covered in §4.1.

These actions are backed by
[`z20-boot-watchdog.sh`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/z20-boot-watchdog.sh):
wait for the container, trigger udev, load SELinux/HWC, restart lightdm if necessary, and check for the
PulseAudio sound card. The watchdog only acts when things are "not up", to avoid repeatedly restarting while
Lomiri is rendering and invalidating `mir_buffer`.

The root partition is only 4.8 GB. journald's default cap fills the root disk, so lomiri cannot create
`/tmp/.X0-lock` and the graphical session fails outright with
`Mir fatal error: Cannot create X11 lockfile!`. The final fix is a highest-priority drop-in
[`zz-z20-cap.conf`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/journald.conf.d/zz-z20-cap.conf)
limiting `SystemMaxUse=64M` / `SystemKeepFree=256M`.

---

## 4. Display chain (the core difficulty of this project)

### 4.1 HWC version adaptation

The device vendor only ships an HWC 2.4 service, while the Lomiri/qtmir client requests HWC 2.1. The fix is
to patch the version string in the corresponding shared library for compatibility, avoiding a startup failure
where "the compositor cannot find a composer".

### 4.2 qtmir and the single-screen patch

Lomiri has no mature multi-display story: it initially treats both DSI-1 and DSI-2 as external displays and
enters "Your device is now connected to an external display" mode. The fix adds
`applyNubiaScreenConfiguration` to qtmir, which selects front or rear screen according to
`~/.config/nubia-screen-mode`, enables only the target output (front: 1080 wide, scale 2.625; rear: 720 wide,
scale 1), and is called once during session startup inside `createScreensController`.

Patch sources and build plan:
[`patches/nubiascreenmode.cpp`](../ubuntu-touch-port/patches/nubiascreenmode.cpp),
[`patches/qtmir-nubia-screen-mode.patch`](../ubuntu-touch-port/patches/qtmir-nubia-screen-mode.patch),
[`qtmir-build-plan.md`](../ubuntu-touch-port/qtmir-build-plan.md).

**Known defect**: the patch fires both in `createScreensController` and in
`DisplayConfigurationPolicy::apply_to`, so the display configuration is pushed twice when an app starts,
causing Mir to rebuild buffers and report `mir_buffer_is_valid() is false`, which manifests as apps stuck on
their loading screen. All three fix attempts (idem/idem2/firstapply) failed because the self-built library is
not binary-equivalent to the Mir 1.8.3 on the device, and were rolled back. The current stable setup is
"official library + Nubia single-screen patch". A complete fix requires rebuilding against a matching
baseline.

### 4.3 Display environment variable injection

Setting EGL library paths only via `/etc/environment` or a lightdm drop-in does not work — LightDM scrubs
the environment passed to the compositor. The variables must be injected directly in the
lomiri-system-compositor startup script; see
[`z20-mir-env.conf`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/user/lomiri-full-greeter.service.d/z20-mir-env.conf).

When libdeviceinfo looks up the device configuration, the file name and the top-level YAML key must exactly
match the Android codename and include the `Names:` list, otherwise it throws "configuration not found".

### 4.4 Panels, backlight and brightness

- After a panel power change the backlight may be reset by the driver to its default value 736; this reset on
  the inactive panel lasts about 10 seconds. [`nubia-panel-guard`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/nubia-panel-guard)
  forces the inactive panel's backlight back to 0 on a **~40 ms** cycle, otherwise visible flicker appears on
  the rear screen. It also applies `EVIOCGRAB` to the inactive panel's touch device to prevent accidental
  touches lighting up the UI on a dark screen.
- `ut-backlight-fix.service` masks `/sys/class/backlight` with tmpfs to hide the wrong WLED node, but a
  symlink for `panel0-backlight` **must** be created in the tmpfs, otherwise repowerd cannot find a backlight
  node and the brightness slider stops working entirely.
- Auto-brightness requires adding 9 lux thresholds and 10 backlight levels to repowerd's
  `config-default.xml` and enabling `config_automatic_brightness_available`; after restarting repowerd the
  GSettings value must be re-applied with `userAutobrightnessEnable true`.
  [`z20-brightness-check`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/z20-brightness-check)
  recreates the symlink at boot, restores brightness that ended up at 0, and syncs the auto-brightness switch.

### 4.5 Screen switching

Switching consists of three parts:

1. `/usr/local/sbin/nubia-screen-apply` pushes the display configuration;
2. the `nubia-screen-sync` daemon watches GSettings and the mode file and keeps them consistent;
3. `nubia-panel-guard` handles touch grabbing and backlight suppression.

The switching app and the GSettings schema are in
[`patches/nubia-screen-switch/`](../ubuntu-touch-port/patches/nubia-screen-switch).
To avoid "a black panel lights up first and content flashes in afterwards", both panel backlights are held at
0 throughout the switch and turned on in one step only after the target output actually starts rendering.

**Boot must return to the front panel**: `~/.config/nubia-screen-mode` is persistent, so rebooting while the
rear screen was last active leaves the front completely black.
[`z20-screen-mode-boot`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/z20-screen-mode-boot)
resets both the mode file and GSettings before the session starts, preventing `nubia-screen-sync` from
switching back to the rear panel because GSettings takes precedence.

---

## 5. Input, rotation and on-screen keyboard

- Touch on the secondary panel is misdetected by libinput as a tablet device and ignored; a udev rule forces
  it to be tagged as a touchscreen
  ([`72-nubia-touch.rules`](../ubuntu-touch-port/patches/nubia-screen-switch/72-nubia-touch.rules)).
- In single-screen mode, touch on the inactive panel is still forwarded to the active screen, so `EVIOCGRAB`
  must be used (see §4.4).
- `sensorfwd` started before the Android Sensors HAL gets an empty list and never retries; a new
  [`ut-sensors-hal-wait.service`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/system/ut-sensors-hal-wait.service)
  starts it only after the HAL is ready (240 s timeout). The orientation sensor jumps around badly on this
  device, so app orientation was finally locked to portrait.
- The on-screen keyboard never appears: the Android fingerprint HAL holds `/dev/uinput` and creates a
  `uinput_nav` virtual keyboard with letter keys, which Mir/libinput sees as a physical keyboard, so the
  system disables the OSK. Besides a udev ignore rule, maliit is tied to `lomiri-full-greeter` startup and
  shutdown to avoid a disconnected Mir connection after a lightdm restart making the keyboard never appear
  again.

---

## 6. Audio

### 6.1 Output

If PulseAudio starts before the Android audio HAL, `module-droid-discover` finds no sound card, creates only
a fake SCO null sink, and the speaker is silent while Bluetooth still works. The fix: a self-check in the app
launcher, plus the boot watchdog restarting PA when a droid sound card is missing, waiting for the primary
sink and then setting it as the default output.

Silent ringtone previews were caused by media-hub crashing; switching the GStreamer backend works around it.

### 6.2 Call uplink

The symptom was normal downlink and a completely silent uplink, with `parecord` showing `MAXABS=0`. Container
logs showed voice uplink going through `voice-dmic-ef → dmic-endfire` (digital mic), while this device's
handset mic is an analog mic (AMIC/ADC7). Replacing the control sequence for `voice-dmic-ef` in
`/vendor/etc/mixer_paths_tavil.xml` with the AMIC chain used by `handset-mic` made calls bidirectional on the
real device.

**Lesson**: repeatedly restarting telephony/PulseAudio to validate patches scrambles the container's audio
policy, producing the false failure "call is active but the earpiece is torn down after about 1 second". When
call audio misbehaves, do one clean full reboot first.

### 6.3 Recording

The root cause of all-zero recordings is not the mixer but the audio policy: the `primary input` route in
`audio_policy_configuration.xml` lacks Built-In Mic, so PA picks FM Tuner by priority and the HAL uses FM
virtual recording. After adding `Built-In Mic` / `Built-In Back Mic` to the sources of `primary input`, the
HAL uses `audio-record` + AMIC and the recording self-test reported `MAXABS=15418`.

Video capture has a separate chain: `MediaRecorderClient::start()` in `camera_service` cannot find
`android.media.IMediaRecorderObserver`, so
[`ut-media-recorder-observer.service`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/system/ut-media-recorder-observer.service)
registers that interface as a systemd daemon.

---

## 7. Networking, Bluetooth and telephony

### 7.1 WiFi

The stock `wlan.ko` does not match the `cfg80211` internals of the device kernel; using it directly causes
out-of-bounds crashes and even reboot loops. The approach: patch only the driver source and rebuild
`wlan.ko` against the current kernel structures, place the module in the boot ramdisk at `/lib/wlan.ko`, have
init copy it to `/newroot/root/modules/wlan.ko` (**it must not go to `/usr/lib/modules`**, which systemd's
empty-directory handling wipes), and let
[`ut-wlan.service`](../ubuntu-touch-port/z20-device-scripts/etc/systemd/system/ut-wlan.service)
`insmod` it before NetworkManager.

### 7.2 Bluetooth

- The stock dtbo configures the GENI UART `pinctrl-0` (default state) as `function gpio`; only active/sleep
  are `qup13`. The kernel probe picks default by default, so the pins never switch to UART. The probe in
  `msm_geni_serial.c` was changed to explicitly use the `active` state.
- The WCN3990 power domain regulators in the `btpower` driver are undefined in the DTS and all fall back to
  dummy regulators; they must be added or bypassed for proper power-up.
- If the first byte of the stock BT MAC has its top two bits `00`, bluebinder treats it as a private random
  address and exits; the first byte of `/mnt/vendor/persist/bluetooth/.bt_nv.bin` must be adjusted.
- A `bluebinder` startup timeout hangs the whole device, so it stays masked.
- Reading back GENI UART registers hangs the whole device; such debug code must be removed.

### 7.3 Telephony

On Qualcomm Android 11, ofono's default rilplugin depends on `/dev/socket/rild`, which no longer exists. The
`binderplugin` must be enabled explicitly and the slot paths configured:

- older `libdeviceinfo` has no `OfonoPlugin` configuration key, so a systemd drop-in overrides the launch
  arguments;
- `/etc/ofono/binder.conf` must contain slot paths, otherwise `Missing path for slot` is reported;
- the radio user must be added to the `android_graphics` group to access `/dev/hwbinder`;
- values containing spaces in systemd `Environment=` must be quoted, otherwise they are split;
- **do not modify the `ExecStart` of `rild.service`**: `wait-and-detect-rild` is the only producer of
  `/run/ril_ofono_env`, and breaking it makes ofono fail to start and telephony lose the network.

Carrier name localization uses an `LD_PRELOAD` micro-patch instead of rebuilding ofono: it hooks libdbus's
`dbus_message_iter_append_basic` and maps `CMCC`/`CU`/`CT` etc. to Chinese names. Source:
[`z20-operator-name.c`](../ubuntu-touch-port/z20-device-scripts/src/z20-operator-name.c), applied through a
dedicated drop-in that appends `LD_PRELOAD`, without touching ofono itself or existing drop-ins.

### 7.4 Networking gotcha

If the device resolves only IPv6 while that path is dead, every request times out; disable IPv6 or adjust
`gai.conf` to prefer IPv4.

---

## 8. Camera, vibration and fingerprint

### 8.1 Camera

The camera opens but shows black; the root cause is that the kernel was built without Qualcomm's Spectra
camera driver (`CONFIG_SPECTRA_CAMERA` unset). Enabling it also requires:

- fixing floating-point math in the OIS driver `LC898124/OisInter.c` (no FPU in kernel space);
- disabling the separate AWB color-temperature sensor `CONFIG_TCS3707` (heavy floating point, not needed for
  the main camera);
- adding `ut-apex-art-fix.service`: an absolute symlink of `libandroidicu.so` pointing at the empty
  `/apex/com.android.art` crashes the camera process on load, so `com.android.art.release` is bind-mounted
  onto `com.android.art` at boot.

### 8.2 Vibration

The AW8695 driver's default node name `vibrator_aw8695` is not recognized by hfd-service; it was renamed to
the standard `vibrator`. The driver has no default waveform sequence and plays an empty one when triggered, so
a verified waveform ID must be specified in the playback logic. When debugging, prefer hfd-service's D-Bus
interface — direct sysfs reads can block on i2c and hang the serial console.

### 8.3 Fingerprint

- biometryd exits with status 78 when it registers before the fingerprint HAL, and the default
  `RestartPreventExitStatus=78` means it never retries → a drop-in clears that setting and sets
  `Restart=always`;
- with AppArmor off and SELinux on, biometryd asserts and crashes because it cannot get an AppArmor label →
  inject `BIOMETRYD_DBUS_SKELETON_IS_RUNNING_UNDER_TESTING=1`;
- `/dev/sg2` (UFS RPMB) defaults to `0600 root:system` and gatekeeper cannot open it → a boot service changes
  it to `0660`;
- `Biometryd.available` is a one-shot snapshot taken at startup, so the graphical session must start after
  biometryd;
- the templates of the two fingerprint sensors are stored in separate TAs: before enrolling, press the target
  side on the lock screen so `sys.fp.auth_ta` switches to that side, then unlock with the PIN and add a
  fingerprint in Settings, pressing only the target side throughout; lock-screen authentication listens on
  both sides automatically;
- the interrupt GPIO of the left sensor was never successfully claimed by the driver, so there is no hardware
  interrupt and currently only the right side can enroll and unlock.

---

## 9. Power, clock and stability

### 9.1 Power-button screen lock

Chain: power button → repowerd turns the screen off → Lomiri `Powerd.status=Off` → `PromptLock()` → in-session
greeter.

The root cause is subtle: phablet was historically added to the `nopasswdlogin` group for passwordless login,
and `CanLock()` always returns false for members of that group, so `PromptLock()` silently does nothing.
Running `gpasswd -d phablet nopasswdlogin` fixes it, and automatic login at boot is unaffected
(`pam_permit.so` does not check that group). Do not verify with `dm-tool lock` — the standalone greeter session
on this device goes black.

### 9.2 Boot clock

`qpnp-rtc` has no `qcom,qpnp-rtc-write` property in the device tree, so read-only ops are registered,
`RTC_SET_TIME` returns `EINVAL`, and the DT cannot be changed. The software fallback:

- [`z20-clock-save`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/z20-clock-save)
  writes the epoch to `/var/lib/z20/last-clock` every 10 minutes;
- [`z20-clock-restore`](../ubuntu-touch-port/z20-device-scripts/usr/local/sbin/z20-clock-restore)
  reads it during `sysinit.target` and only sets time forward with `date -s` when the current time is earlier
  than the saved value;
- NTP corrects it again once online, with no accumulated drift.

### 9.3 Other stability fixes

- cap journald on the root partition (§3);
- clean up leftover `/tmp/.X0-lock` and X11 sockets at boot to avoid Xwayland hitting a stale lock;
- half-installed click apps poison the startup chain and make every click app show "icon but no window":
  **never install click packages from `/tmp`**, and clean up immediately if the icons and `click list`
  disagree;
- `mtp-server-usb-moded-watcher` depends on a non-existent `com.meego.usb_moded` and fails 32 times a minute;
  mask it at user level;
- `ayatana-indicator-keyboard` is X11-only and asserts/crashes in a Mir session; mask it;
- lock-screen Infographics emit null errors into the log when the data source is not ready; null guards were
  added to the QML.

---

## 10. Application layer

### 10.1 Recorder

click app `com.example.recorder`: QML front end + Python standard library backend, record/playback/delete,
files stored in `~/Music/Recordings`.

### 10.2 Soundtrack (musicdl-web)

A web player built on [musicdl](https://github.com/CharlesPikachu/musicdl); the hard part was "search is slow
and blocks the UI":

- the backend drives musicdl's `_search` directly, watches the result list grow and pushes items to the front
  end one by one over SSE;
- one thread per source plus a per-source timeout watchdog, so slow sources cannot stall the whole UI;
- audio is proxied by the backend (with Range support); direct links are already resolved during search, so
  playback starts on tap;
- downloads are chunked with live progress;
- the front end was restyled to the Suru/Lomiri design language, with lyrics folded into the player page;
- playlists/download history/play history are persisted, tapping a song enqueues it, and the last session
  resumes on cold start;
- background/locked-screen track switching is driven by a daemon through a sync queue (backgrounding an app
  on UT sends SIGSTOP to the whole cgroup, so in-app background playback is impossible);
- QtWebEngine caches the main document, so after a front-end upgrade the URL must get `?t=Date.now()`.

### 10.3 Novel Reader

QML front end + Python standard library backend (the backend uses systemd-run to leave the app's cgroup so it
is not frozen when backgrounded):

- local TXT reading: pagination, finger-following page-turn animation, table of contents, persisted progress;
- online book sources: implements a simplified subset of the legado/阅读 3.0 rules (`class./id./tag.` chains,
  CSS, `@text` extraction, `rule##regex##replacement`, `searchUrl` templates), with JSON source import and
  link import;
- searches all enabled sources concurrently, streamed, and can be stopped at any time;
- body text cleanup: built-in generic rules plus imported compilable legado cleanup rules;
- interaction fixes: a failed "add" no longer navigates away, the table of contents loads in the background
  after adding, and opening a new book clears old content first to avoid flashing the previous book;
- progress fixes: bookshelf data is no longer loaded only once at startup; debounced saves are bound to book ID
  and chapter number; chapter requests carry a sequence number and book ID check so late responses cannot
  overwrite current content;
- typography: normalized line breaks in the body, per-line trimming, and two full-width spaces for first-line
  indent (a `\s` regex cannot be used — it eats CJK characters in Qt on the Z20); a "scroll to top" button
  floats in once the table of contents is scrolled down.

### 10.4 LAN Share (lanshare)

The UT side (QML + Python standard library) and the HarmonyOS side (ArkTS) share protocol v1:

- UDP 8899 broadcast discovery (once every 1.5 s, with a random-delay unicast reply after receiving a
  broadcast);
- REST over HTTP on the same port: pairing, text, files, directory browsing;
- messages are stored as JSONL, attachments in `~/Downloads/lanshare`;
- the HarmonyOS side requests a long-running data-transfer task so transfers continue in the background; the
  UT side fixes text-field color and keyboard avoidance.

---

## 11. Timeline

| Date | Milestone |
| --- | --- |
| 12-03 | Boot chain forensics; ramdisk/system-as-root disproved several times; evidence criteria fixed |
| 12-04 | EDL restore to official Android; full-partition backup; standalone kernel route reworked |
| 12-05 | Halium boot up; systemd starts for the first time |
| 12-07 | Touch; audio output; Lomiri session; slow app startup diagnosed |
| 12-08 | WiFi/Bluetooth/vibration/brightness/auto-rotation/camera preview/app list |
| 12-09 | Cold boot straight to desktop; on-screen keyboard; ofono binder; calls; first Soundtrack version |
| 12-10 | Call AMIC uplink; recording routing; fingerprint; carrier name localization; power-button lock; clock; brightness self-check |
| 12-11 | Three qtmir display patch attempts and rollback; Novel Reader; LAN Share on both platforms; Soundtrack redesign |
| 12-12 | Novel Reader: pinned table of contents, per-book progress, background search, body text cleanup |

## 12. Reproduction advice

1. **Back up before flashing**, and confirm the EDL rollback path works;
2. follow the hard constraints and verified routes in this document strictly; do not repeat disproved routes;
3. change only one variable at a time, and keep the evidence criterion unique;
4. prefer `systemctl restart lightdm` for validation instead of full reboots for every change, and certainly do
   not restart telephony / PulseAudio piecemeal;
5. register already-stable features as frozen before discussing optimization.
