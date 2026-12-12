<div align="right">

**English** · [简体中文](README.zh-CN.md)

</div>

# Nubia Z20 (NX627J) · Ubuntu Touch 24.04 Port

Running Ubuntu Touch 24.04 (Lomiri) on a **nubia Z20 (NX627J, Snapdragon 855 Plus / SM8150)**
using UBports' **standalone kernel + Halium 11** workflow, bringing it to a usable daily state,
and filling in the stock-only features: secondary display, calls, fingerprint, camera, Bluetooth.
Four self-built click apps are included as well (Soundtrack, Novel Reader, LAN Share, Recorder).

> This is a personal, experimental port — not an officially supported UBports device. Flashing carries risk;
> always make a full-partition EDL backup first.
> This repository only stores **source code, scripts, device configuration and documentation**. It does not
> contain firmware images, vendor binaries, kernel source trees or partition backups.

---

## Current status

Verified on real hardware (as of 2026-12-12):

| Feature | Status | Implementation notes |
| --- | --- | --- |
| Cold boot into Lomiri lock screen / desktop | ✅ | Halium boot + systemd session; boot watchdog as fallback |
| Primary display 1080×2340 | ✅ | Self-built qtmir (Nubia single-screen patch) + HWC 2.4→2.1 adaptation |
| Rear secondary display switching | ✅ | qtmir display configuration + `nubia-screen-apply/sync/panel-guard` |
| Dual-screen touch / auto-rotation | ✅ | udev touch tagging + sensorfwd waits for HAL |
| Brightness (including auto-brightness) | ✅ | repowerd backlight symlink + auto-brightness threshold table + boot self-check |
| On-screen keyboard | ✅ | Block the fake `uinput_nav` keyboard from the fingerprint HAL + restart maliit with the session |
| WiFi | ✅ | `wlan.ko` matching the kernel ABI + boot-time load service |
| Bluetooth | ✅ | GENI UART `active` pinctrl + fixed first byte of the BT MAC |
| Audio (speaker / headset / calls) | ✅ | PulseAudio droid module self-check + AMIC uplink patch |
| Recording / video capture | ✅ / partial | Recording input routing fixed; video writes, full acceptance pending |
| Telephony (outgoing / incoming / SMS) | ✅ | ofono `binderplugin` + radio HAL permissions |
| Localized carrier names | ✅ | `LD_PRELOAD` micro-patch (China Mobile / Unicom / Telecom) |
| Vibration | ✅ | AW8695 driver node rename + default waveform |
| Camera preview | ✅ | Kernel built with `CONFIG_SPECTRA_CAMERA` + OIS fix |
| Fingerprint (both left and right sensors) | ✅ | biometryd retry + RPMB permissions + per-TA templates |
| Power-button lock / PIN / fingerprint unlock | ✅ | Remove user from `nopasswdlogin` so `CanLock()` takes effect |
| Offline boot clock | ✅ (software fallback) | RTC is read-only; time restored from a persisted file at boot |
| OTA / official Installer | ❌ | Out of scope |
| Secondary display as an independent desktop | ❌ | Front/rear switching only, no dual desktop |

See [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md) for the full feature matrix and technical details.

## Screenshots

No real-device screenshots are bundled (they may contain LAN IPs, device names, pairing codes and other
personal information). The table above is the authoritative feature status; build it yourself and capture
your own screenshots.

---

## Repository layout

```
.
├── README.md                     # This file (English, default)
├── README.zh-CN.md               # Simplified Chinese
├── LICENSE                       # License for original code (MIT)
├── NOTICE.md                     # Third-party components and licenses (English)
├── NOTICE.zh-CN.md               # Third-party components and licenses (Chinese)
├── DEVLOG.md                     # Engineering log index: ground rules, confirmed facts, dead ends (Chinese)
├── devlog/                       # Daily change and execution logs, YYYY-MM-DD.md (Chinese)
├── docs/
│   ├── IMPLEMENTATION.md         # Complete implementation write-up (English)
│   ├── IMPLEMENTATION.zh-CN.md   # Complete implementation write-up (Chinese)
│   ├── SOURCES.md                # Upstream sources, versions, licenses, references (English)
│   └── SOURCES.zh-CN.md          # Upstream sources, versions, licenses, references (Chinese)
└── ubuntu-touch-port/
    ├── deviceinfo-nx627j         # UBports standalone-kernel device configuration
    ├── ut-build-2404.yaml        # Lima build VM definition (Ubuntu 24.04)
    ├── flash-ubuntu-touch.sh     # Flash boot/system (includes nubia_unlock)
    ├── restore-stock-boot.sh     # Roll back to the stock boot image
    ├── backup-edl.sh             # Full-partition EDL backup
    ├── make-Image-dtb.sh         # Image + SoC dtb table → Image.gz-dtb
    ├── BOOT-CHAIN.md             # Boot chain forensics and analysis (English)
    ├── BOOT-CHAIN.zh-CN.md       # Boot chain forensics and analysis (Chinese)
    ├── qtmir-build-plan.md       # qtmir patch build plan and failure log (English)
    ├── qtmir-build-plan.zh-CN.md # qtmir patch build plan and failure log (Chinese)
    ├── patches/                  # Kernel/qtmir/display/vibration patches and sources
    ├── z20-device-scripts/       # Device-side systemd services and scripts (/etc, /usr/local)
    ├── apps/
    │   ├── novel-reader/         # Novel Reader (UT click app)
    │   ├── musicdl-web/          # Soundtrack (UT click app + web player)
    │   ├── lanshare/             # LAN Share (UT click app)
    │   └── lanshare-harmony/     # LAN Share (HarmonyOS ArkTS side)
    ├── click-apps/               # Recorder click app
    └── firmware/                 # Text only: cmdline / defconfig etc. (images not tracked)
```

## Documentation index

| Document | Contents |
| --- | --- |
| [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md) | Full implementation path from forensics, kernel and boot chain to display/audio/telephony/fingerprint/apps |
| [docs/SOURCES.md](docs/SOURCES.md) | Upstream projects, versions, licenses, firmware and data sources, compliance notes |
| [ubuntu-touch-port/BOOT-CHAIN.md](ubuntu-touch-port/BOOT-CHAIN.md) | SM8150 boot chain forensics, ramdisk/system-as-root conclusions |
| [ubuntu-touch-port/qtmir-build-plan.md](ubuntu-touch-port/qtmir-build-plan.md) | Three attempts at the qtmir display configuration patch and the rollback |
| [DEVLOG.md](DEVLOG.md) | Raw engineering log (Chinese): ground rules, confirmed facts, dead ends, current state, date index |
| [devlog/](devlog) | Daily change and execution logs (Chinese), including failed attempts and rollbacks |

## Reproduction overview

> Commands, parameters and pitfalls in detail: [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md).

### 1. Prepare the build environment

Use Lima to create an Ubuntu 24.04 VM on macOS (4 cores / 8 GB minimum, 8 cores / 16 GB recommended):

```bash
cd ubuntu-touch-port
limactl start --name=ut24 ut-build-2404.yaml
limactl shell ut24
```

The kernel must be built on the VM's **native disk** (macOS shared directories are case-insensitive and
will drop files whose names differ only by case, causing the build to fail).

### 2. Back up first (mandatory)

```bash
bash ubuntu-touch-port/backup-edl.sh   # produces backup/images/lun0..lun5
```

The EDL tool (bkerler/edl, GPL-3.0) and Loaders are not distributed with this repository; obtain them as
described in [docs/SOURCES.md](docs/SOURCES.md). Do not flash any partition before the backup is complete.
**Never flash or erase the `dtbo` partition** (all board-level DTS overlays live there).

### 3. Fetch upstream sources and build

```bash
# Kernel (LineageOS 17.1, 4.14.180)
git clone -b lineage-17.1 https://github.com/gesangtome/android_kernel_nubia_sm8150.git ~/kernel-nx627j
# Device tree (reference)
git clone -b lineage-17.1 https://github.com/gesangtome/android_device_nubia_nx627j.git ~/device_nubia_nx627j
# UBports Halium build tools
git clone https://gitlab.com/ubports/porting/community-ports/halium-generic-adaptation-build-tools.git ~/build-tools

export LD=ld.lld
cd build-tools
cp ../deviceinfo-nx627j ./deviceinfo-nx627j
ln -sf deviceinfo-nx627j deviceinfo
./build.sh -d nx627j -b $HOME/utwork
```

The outputs are `halium-boot.img` and `ubuntu-touch-system.img` (named in this project as
`firmware/out/nx627j-boot-ota.img` / `nx627j-system-ota.img`).

### 4. Flash

```bash
bash ubuntu-touch-port/flash-ubuntu-touch.sh
# The script runs: fastboot oem nubia_unlock NUBIA_NX627J → flash boot → flash system → reboot
```

To roll back the stock boot: `bash ubuntu-touch-port/restore-stock-boot.sh`. To recover a bricked device,
write the EDL backup back.

### 5. Install the device-side fixes

```bash
cd ubuntu-touch-port
sudo cp -a z20-device-scripts/etc/. /etc/
sudo cp -a z20-device-scripts/usr/. /usr/
sudo systemctl daemon-reload
```

This covers the boot watchdog, display/backlight/fingerprint/clock/recording/network services and more;
see [z20-device-scripts](ubuntu-touch-port/z20-device-scripts) for the full list.

### 6. Install the apps

```bash
bash ubuntu-touch-port/apps/novel-reader/deploy.sh
bash ubuntu-touch-port/apps/musicdl-web/deploy.sh
bash ubuntu-touch-port/apps/lanshare/deploy.sh
```

For the HarmonyOS side of LAN Share, open `apps/lanshare-harmony/` in DevEco Studio and build.

## Applications

| App | Description | Directory |
| --- | --- | --- |
| Novel Reader | Local TXT plus legado book-source online search/reading; paged scrolling, pinned table of contents, body text cleanup, persisted progress | [apps/novel-reader](ubuntu-touch-port/apps/novel-reader) |
| Soundtrack | Search/download/playback built on musicdl; Suru styling, lyrics, playlists, background track switching daemon | [apps/musicdl-web](ubuntu-touch-port/apps/musicdl-web) |
| LAN Share | UDP broadcast discovery + pairing + text/image/file transfer; UT and HarmonyOS interoperate | [apps/lanshare](ubuntu-touch-port/apps/lanshare) / [apps/lanshare-harmony](ubuntu-touch-port/apps/lanshare-harmony) |
| Recorder | Record/playback/delete, stored in `~/Music/Recordings` | [click-apps/com.example.recorder](ubuntu-touch-port/click-apps) |

## Known limitations

- The secondary display only supports "front/rear switching", it is not an independent desktop; the
  transition is masked with a full black frame, so a very short black gap remains.
- The camera is only verified for preview; the record → stop chain for video capture is not fully accepted.
- Fingerprint templates live in the TA/RPMB and **must be re-enrolled after every reboot**.
- The RTC hardware is read-only, so offline boot time relies on software restoration and is corrected by
  NTP once online.
- The system partition is only 4.8 GB; journald must be capped, otherwise the disk fills up and the
  graphical session fails to start.
- The self-built qtmir library is not binary-equivalent to the official Mir 1.8.3, so the official library
  plus the Nubia single-screen patch is used. Fully eliminating the duplicate display configuration pushed
  at app startup still requires rebuilding against a **matching build baseline**.

## Disclaimer

- This project is for personal study, research and personal device use only, with no warranty of any kind,
  express or implied.
- Flashing, unlocking and EDL writes may brick the device, cause data loss or void the warranty. Back up
  first and accept the risk.
- The repository does not contain proprietary nubia/Qualcomm firmware or vendor binaries. To reproduce,
  extract them from **your own device** and comply with vendor licences and local law.
- Copyright of third-party music/book content belongs to the respective platforms and authors. The related
  apps are technical demos only — do not use them commercially.

## License and sources

- Original code and documentation in this project: [MIT](LICENSE).
- Third-party components (Halium, UBports, qtmir, the Linux kernel, bkerler/edl, musicdl, legado book
  sources, etc.) follow their own licences; see [NOTICE.md](NOTICE.md) and [docs/SOURCES.md](docs/SOURCES.md).
- Note: `musicdl` uses the **PolyForm Noncommercial 1.0.0** licence and is limited to non-commercial use.
  The Soundtrack app, as a derivative work, is likewise restricted to personal, non-commercial scenarios.

## Acknowledgements

Thanks to the Halium / UBports / Lomiri / Mir / libhybris communities, and to
[gesangtome](https://github.com/gesangtome) for the NX627J kernel and device tree,
[bkerler/edl](https://github.com/bkerler/edl),
[CharlesPikachu/musicdl](https://github.com/CharlesPikachu/musicdl),
[tickmao/Novel](https://github.com/tickmao/Novel) and other open-source work.
