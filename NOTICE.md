<div align="right">

**English** · [简体中文](NOTICE.zh-CN.md)

</div>

# NOTICE

This project (nubia Z20 / NX627J Ubuntu Touch port) contains or depends on the following third-party works.
See [docs/SOURCES.md](docs/SOURCES.md) for complete sources, versions and compliance notes.

## License exceptions

The [MIT License](LICENSE) in the repository root applies to the original code and documentation of this
project, with the following exceptions:

- the qtmir patches and `nubiascreenmode.*` under `ubuntu-touch-port/patches/` are derivative works of qtmir
  (GPL-3.0) and are provided under **GPL-3.0**;
- the Linux kernel patches under `ubuntu-touch-port/patches/` are provided under **GPL-2.0**;
- third-party components are not covered by the MIT license and follow the licenses listed below.

## Runtime / build dependencies

| Component | License | Notes |
| --- | --- | --- |
| Ubuntu Touch / UBports | Multiple (GPL/LGPL/MIT/BSD etc.) | System and Lomiri desktop |
| Halium | Varies per subproject | Halium 11 adaptation layer |
| halium-generic-adaptation-build-tools | Apache-2.0 | Build tools |
| qtmir | GPL-3.0 / LGPL-2.1 etc. | Derivative patches in `patches/` are GPL-3.0 |
| Mir | GPL-3.0 | Display compositor |
| libhybris | Apache-2.0 / GPL-3.0 / LGPL-2.1 etc. | Android HAL compatibility layer |
| Linux kernel (LineageOS 17.1) | GPL-2.0 | Kernel source and patches |
| oFono | GPL-2.0 | Telephony stack |
| PulseAudio | LGPL-2.1 | Audio service |
| systemd | LGPL-2.1 | Service management |
| bkerler/edl | GPL-3.0 | EDL tool (not tracked by default) |
| Lima | Apache-2.0 | Build VM (not tracked by default) |

## Application dependencies and data

| Component | License | Notes |
| --- | --- | --- |
| musicdl (CharlesPikachu) | **PolyForm Noncommercial 1.0.0** | Upstream of the Soundtrack app; **non-commercial use only**, redistribution must include the license text and Required Notice |
| tickmao/Novel legado book sources | MIT | The book source JSON is not distributed with the repository |
| legado cleanup rules (third-party compilations) | Per source | Not distributed with the repository |
| HarmonyOS SDK / DevEco Studio | Huawei terms | Used only to build the HarmonyOS side of LAN Share |

## Proprietary content (not distributed with the repository)

Firmware, vendor HALs, camera/audio/network firmware, stock kernel release packages and EDL partition backups
from nubia/ZTE, Qualcomm and their suppliers are **not part of this repository**. They exist only in the local
working directory and are excluded by `.gitignore`. Reproducers must obtain them from their own device or
legitimate channels and comply with the applicable licenses.

## Trademarks

"nubia", "Z20", "NX627J", "Qualcomm", "Snapdragon", "Ubuntu", "UBports", "HarmonyOS" and others are trademarks
of their respective owners. This project is not affiliated with or endorsed by these companies.
