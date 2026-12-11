<div align="right">

**English** · [简体中文](SOURCES.zh-CN.md)

</div>

# Sources, versions and licenses

This repository contains **only the scripts, configuration, patches, application code and documentation
written during the porting work**. The operating system, kernel, HALs and toolchain all come from the upstream
projects listed below; firmware, vendor binaries and partition backups are not distributed with the
repository. For each component, the `LICENSE` / `COPYING` / `debian/copyright` in the corresponding upstream
repository is authoritative.

## 1. System and framework

| Component | Source | Version / branch | License |
| --- | --- | --- | --- |
| Ubuntu Touch | [UBports](https://ubports.com/) / [ubports/ubuntu-touch](https://gitlab.com/ubports/ubuntu-touch) | 24.04 (`24.04-2.x`) | Multiple (GPL/LGPL/MIT/BSD etc., per package) |
| Halium | [halium.org](https://halium.org/) / [docs.halium.org](https://docs.halium.org/) | Halium 11 | Varies per subproject (GPL/Apache etc.) |
| Halium build tools | [halium-generic-adaptation-build-tools](https://gitlab.com/ubports/porting/community-ports/halium-generic-adaptation-build-tools) | `main` | Apache-2.0 |
| Lomiri (Unity8) | [ubports/development/core/lomiri](https://gitlab.com/ubports/development/core/lomiri) | 24.04 archive | GPL-3.0 (with LGPL/BSD files) |
| qtmir | [ubports/development/core/qtmir](https://gitlab.com/ubports/development/core/qtmir) | `0.7.2+0~20261126` | GPL-3.0 / LGPL-2.1 etc. (see `debian/copyright`) |
| Mir | [MirServer/mir](https://github.com/MirServer/mir) | 1.8.3 (actual version on device) | GPL-3.0 |
| libhybris | [libhybris/libhybris](https://github.com/libhybris/libhybris) | Ships with UT 24.04 | Multiple (Apache-2.0 / GPL-3.0 / LGPL-2.1 / BSD / MIT) |
| oFono | [ofono/ofono](https://github.com/ofono/ofono); the device runs the UBports `ofono-sailfish` branch | 1.29+git12 | GPL-2.0 |
| PulseAudio | [pulseaudio/pulseaudio](https://gitlab.freedesktop.org/pulseaudio/pulseaudio) | Ships with UT 24.04 | LGPL-2.1 |
| repowerd | repowerd as packaged by UBports | Ships with UT 24.04 | See upstream |
| systemd | [systemd/systemd](https://github.com/systemd/systemd) | Ships with UT 24.04 | LGPL-2.1 |
| maliit keyboard | [maliit/keyboard](https://github.com/maliit/keyboard) | Ships with UT 24.04 | LGPL-2.1 / GPL-3.0 |

## 2. Kernel and device adaptation

| Item | Source | Version / branch | License |
| --- | --- | --- | --- |
| Kernel source | [gesangtome/android_kernel_nubia_sm8150](https://github.com/gesangtome/android_kernel_nubia_sm8150) (now redirects to `meilimaoxyn`) | `lineage-17.1`, Linux 4.14.180 | GPL-2.0 |
| Device tree (reference) | [gesangtome/android_device_nubia_nx627j](https://github.com/gesangtome/android_device_nubia_nx627j) | `lineage-17.1` | Per repository (usually Apache-2.0) |
| Same-SoC reference port | [RyanAM/oneplus-seven-halium-10.0](https://gitlab.com/RyanAM/oneplus-seven-halium-10.0) | `halium-10` | Per repository |
| Stock kernel source (dtsi reference) | ZTE/nubia Android 9 kernel release package | — | GPL-2.0 |
| Android 11 firmware | nubia official `NX627J-update-V3.21.zip` (**not in repo**) | V3.21 / 2022-02 patch | Proprietary |
| Partition / boot / dtb dumps | Exported over EDL from **this project's own device** (`backup/`, `firmware/`, **not in repo**) | Android 11 | Proprietary, personal use only |
| Vendor binaries (HALs, camera, audio, WiFi/BT firmware) | The device's own `/vendor`, `/vendor/firmware_mnt` (**not in repo**) | Android 11 | Proprietary |

> The `firmware/` directory in the repository keeps only text files such as `*.config` and `*cmdline*.txt`;
> images and binaries are excluded by `.gitignore`. Reproducers must extract the corresponding files from
> **their own device**.

## 3. Toolchain

| Tool | Source | License |
| --- | --- | --- |
| Lima (Linux VM on macOS) | [lima-vm/lima](https://github.com/lima-vm/lima) | Apache-2.0 |
| bkerler EDL | [bkerler/edl](https://github.com/bkerler/edl) | GPL-3.0 |
| EDL Loaders | [bkerler/Loaders](https://github.com/bkerler/Loaders) | See upstream |
| Android platform tools (fastboot/adb) | Android SDK Platform Tools | Apache-2.0 |
| Clang/LLD, GNU binutils | Ubuntu 24.04 archive | Apache-2.0 with LLVM exceptions / GPL-3.0 |

`ubuntu-touch-port/tools/edl-code/` and `tools/lima/` are not tracked by default; fetch them yourself as
described in the README "Reproduction overview".

## 4. Applications and data

| Item | Source | License / notes |
| --- | --- | --- |
| Soundtrack (musicdl-web) | Based on [CharlesPikachu/musicdl](https://github.com/CharlesPikachu/musicdl) | **PolyForm Noncommercial 1.0.0**, non-commercial use only; redistribution must include the license text and Required Notice |
| Music sources | Public endpoints of NetEase Cloud Music, Kuwo, QQ Music, Migu etc., accessed through musicdl | Content copyright belongs to each platform; personal study only, comply with platform terms |
| Novel Reader | Written for this project (QML + Python standard library) | MIT |
| legado book sources | [tickmao/Novel](https://github.com/tickmao/Novel) `sources/legado/full.json` | MIT; content on the sites the sources point to belongs to those sites |
| Body text cleanup rules | Third-party compilations such as [legado.aoaostar.com](https://legado.aoaostar.com/) | Not distributed with the repository; using imported rules is at your own risk |
| LAN Share UT / HarmonyOS | Written for this project (QML + Python / ArkTS) | MIT (application code); HarmonyOS SDK and DevEco Studio follow Huawei's terms |
| Recorder | Written for this project | MIT |
| App icons, screenshots | Made for this project / captured on device | Provided under MIT with the project; third-party UI elements in screenshots belong to their owners |

> Book sources, cleanup rules and direct music links are **not distributed with the repository**; users import
> them at runtime. The related apps are for technical validation only — do not use them commercially or for
> large-scale scraping.

## 5. Original content of this project

The following was written for this project and is released under the [MIT License](../LICENSE):

- device configuration, build/flash/backup scripts, patch scripts and notes under `ubuntu-touch-port/`;
- systemd services and device scripts under `ubuntu-touch-port/z20-device-scripts/`
  (`libz20-operator-name.so` is compiled from `src/z20-operator-name.c`);
- application code under `ubuntu-touch-port/apps/` and `click-apps/` (except third-party dependencies);
- documentation such as `docs/`, `README.md`, `NOTICE.md`.

Exceptions: the qtmir patches and `nubiascreenmode.*` under `ubuntu-touch-port/patches/` are derivative works
of qtmir (GPL-3.0) and are provided under GPL-3.0; the Linux kernel patches under `patches/` are provided under
GPL-2.0.

## 6. License summary

| License | Applies to |
| --- | --- |
| MIT | Original scripts, apps and documentation of this project |
| GPL-3.0 | qtmir patches and derivative sources; bkerler/edl (third party, not in repo) |
| GPL-2.0 | Linux kernel patches; oFono |
| Apache-2.0 | Halium build tools, Lima, Android platform tools |
| LGPL-2.1 | PulseAudio, systemd, maliit etc. |
| PolyForm Noncommercial 1.0.0 | musicdl (upstream dependency of the Soundtrack app) |
| Proprietary | Firmware, vendor binaries, stock kernel release packages (none in repo) |

## 7. Compliance notes

1. This repository **does not contain** proprietary nubia/Qualcomm/third-party firmware, vendor binaries,
   partition images or kernel source trees; these exist only in the local working directory and are excluded by
   `.gitignore`.
2. Reproducers must obtain the stock firmware from legitimate channels and comply with vendor licenses and
   local law; the risk of redistributing vendor binaries lies with the redistributor.
3. musicdl is licensed under PolyForm Noncommercial; any commercial use or commercial distribution is not
   permitted. The Soundtrack app is a derivative use for personal study only.
4. Novel book sources, cleanup rules and music endpoints all point to third-party sites; the repository does not
   store their content. Users must determine for themselves whether scraping complies with the target site's
   terms and copyright law.
5. This project is not affiliated with or endorsed by nubia, ZTE, Qualcomm, UBports or Canonical.

## 8. Main references

- Halium documentation: <https://docs.halium.org/>
- Halium boot process: <https://docs.halium.org/en/latest/Distribution.html>
- UBports porting documentation: <https://docs.ubports.com/en/latest/porting/>
- Mir / qtmir sources: <https://github.com/MirServer/mir>, <https://gitlab.com/ubports/development/core/qtmir>
- Android boot image header format: <https://source.android.com/docs/core/architecture/partitions/boot-image-header>
- Qualcomm EDL / Firehose protocol: bkerler/edl sources and documentation
- Forensics records of this project: `ubuntu-touch-port/BOOT-CHAIN.md`, `docs/IMPLEMENTATION.md`
