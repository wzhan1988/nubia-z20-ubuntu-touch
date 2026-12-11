<div align="right">

[English](SOURCES.md) · **简体中文**

</div>

# 来源、版本与许可证

本仓库只包含**移植过程中自己编写的脚本、配置、补丁、应用代码与文档**。
操作系统、内核、HAL、工具链等均来自下列上游项目；固件、厂商二进制与分区备份不随仓库分发。
各组件最终以对应上游仓库中的 `LICENSE` / `COPYING` / `debian/copyright` 为准。

## 1. 系统与框架

| 组件 | 来源 | 版本 / 分支 | 许可证 |
| --- | --- | --- | --- |
| Ubuntu Touch | [UBports](https://ubports.com/) / [ubports/ubuntu-touch](https://gitlab.com/ubports/ubuntu-touch) | 24.04（`24.04-2.x`） | 多许可证（GPL/LGPL/MIT/BSD 等，随包） |
| Halium | [halium.org](https://halium.org/) / [docs.halium.org](https://docs.halium.org/) | Halium 11 | 各子项目不同（GPL/Apache 等） |
| Halium 构建工具 | [halium-generic-adaptation-build-tools](https://gitlab.com/ubports/porting/community-ports/halium-generic-adaptation-build-tools) | `main` | Apache-2.0 |
| Lomiri（Unity8） | [ubports/development/core/lomiri](https://gitlab.com/ubports/development/core/lomiri) | 24.04 源 | GPL-3.0（含 LGPL/BSD 文件） |
| qtmir | [ubports/development/core/qtmir](https://gitlab.com/ubports/development/core/qtmir) | `0.7.2+0~20261126` | GPL-3.0 / LGPL-2.1 等（见 `debian/copyright`） |
| Mir | [MirServer/mir](https://github.com/MirServer/mir) | 1.8.3（设备实际版本） | GPL-3.0 |
| libhybris | [libhybris/libhybris](https://github.com/libhybris/libhybris) | 随 UT 24.04 | 多许可证（Apache-2.0 / GPL-3.0 / LGPL-2.1 / BSD / MIT） |
| oFono | [ofono/ofono](https://github.com/ofono/ofono)，设备上为 UBports `ofono-sailfish` 分支 | 1.29+git12 | GPL-2.0 |
| PulseAudio | [pulseaudio/pulseaudio](https://gitlab.freedesktop.org/pulseaudio/pulseaudio) | 随 UT 24.04 | LGPL-2.1 |
| repowerd | UBports 打包的 repowerd | 随 UT 24.04 | 见上游 |
| systemd | [systemd/systemd](https://github.com/systemd/systemd) | 随 UT 24.04 | LGPL-2.1 |
| maliit 键盘 | [maliit/keyboard](https://github.com/maliit/keyboard) | 随 UT 24.04 | LGPL-2.1 / GPL-3.0 |

## 2. 内核与设备适配

| 内容 | 来源 | 版本 / 分支 | 许可证 |
| --- | --- | --- | --- |
| 内核源码 | [gesangtome/android_kernel_nubia_sm8150](https://github.com/gesangtome/android_kernel_nubia_sm8150)（现重定向至 `meilimaoxyn`） | `lineage-17.1`，Linux 4.14.180 | GPL-2.0 |
| 设备树（参考） | [gesangtome/android_device_nubia_nx627j](https://github.com/gesangtome/android_device_nubia_nx627j) | `lineage-17.1` | 以仓库为准（通常 Apache-2.0） |
| 同 SoC 参考实现 | [RyanAM/oneplus-seven-halium-10.0](https://gitlab.com/RyanAM/oneplus-seven-halium-10.0) | `halium-10` | 以仓库为准 |
| 原厂内核源码（参考 dtsi） | 中兴/努比亚 Android 9 内核发布包 | — | GPL-2.0 |
| Android 11 固件 | 努比亚官方 `NX627J-update-V3.21.zip`（**不入库**） | V3.21 / 2022-02 补丁 | 厂商专有 |
| 分区 / boot / dtb dump | 从**本项目自己的设备**经 EDL 导出（`backup/`、`firmware/`，**不入库**） | Android 11 | 厂商专有，仅限自用 |
| vendor 二进制（HAL、相机、音频、WiFi/BT 固件） | 设备自身 `/vendor`、`/vendor/firmware_mnt`（**不入库**） | Android 11 | 厂商专有 |

> 仓库中的 `firmware/` 只保留 `*.config`、`*cmdline*.txt` 等文本，镜像与二进制均被 `.gitignore` 排除。
> 复现者必须从**自己的设备**提取对应文件。

## 3. 工具链

| 工具 | 来源 | 许可证 |
| --- | --- | --- |
| Lima（macOS 上的 Linux VM） | [lima-vm/lima](https://github.com/lima-vm/lima) | Apache-2.0 |
| bkerler EDL | [bkerler/edl](https://github.com/bkerler/edl) | GPL-3.0 |
| EDL Loaders | [bkerler/Loaders](https://github.com/bkerler/Loaders) | 见上游 |
| Android 平台工具（fastboot/adb） | Android SDK Platform Tools | Apache-2.0 |
| Clang/LLD、GNU binutils | Ubuntu 24.04 归档 | Apache-2.0 with LLVM exceptions / GPL-3.0 |

`ubuntu-touch-port/tools/edl-code/` 与 `tools/lima/` 默认不入库，按需自行获取（见 README“复现概览”）。

## 4. 应用与数据

| 内容 | 来源 | 许可证 / 说明 |
| --- | --- | --- |
| 声轨（musicdl-web） | 基于 [CharlesPikachu/musicdl](https://github.com/CharlesPikachu/musicdl) | **PolyForm Noncommercial 1.0.0**，仅限非商业用途；再分发需附带许可证文本与 Required Notice |
| 音乐源 | 网易云、酷我、QQ、咪咕等公开接口，经 musicdl 访问 | 内容版权归各平台；仅限个人学习研究，遵守平台条款 |
| 小说阅读器 | 本项目自写（QML + Python 标准库） | MIT |
| legado 书源 | [tickmao/Novel](https://github.com/tickmao/Novel) `sources/legado/full.json` | MIT；书源指向的站点内容版权归各站点 |
| 正文净化规则 | [legado.aoaostar.com](https://legado.aoaostar.com/) 等第三方整理 | 未随仓库分发；导入规则的使用风险由使用者承担 |
| 互传 UT 端 / 鸿蒙端 | 本项目自写（QML + Python / ArkTS） | MIT（应用代码）；鸿蒙 SDK 与 DevEco Studio 遵循华为许可 |
| 录音机 | 本项目自写 | MIT |
| 应用图标、截图 | 本项目自制 / 真机截屏 | 随项目以 MIT 提供；截图中的第三方界面元素归各自权利人 |

> 书源、净化规则、音乐直链等均**不随仓库分发**，只在运行时由用户自行导入。
> 相关应用仅用于技术验证，请勿用于商业用途或大规模抓取。

## 5. 本项目原创内容

以下内容由本项目编写，采用 [MIT License](../LICENSE)：

- `ubuntu-touch-port/` 下的设备配置、构建/刷写/备份脚本、补丁脚本与说明；
- `ubuntu-touch-port/z20-device-scripts/` 下的 systemd 服务与设备脚本
  （`libz20-operator-name.so` 由其源码 `src/z20-operator-name.c` 编译）；
- `ubuntu-touch-port/apps/` 与 `click-apps/` 下的应用代码（第三方依赖除外）；
- `docs/`、`README.md` / `README.zh-CN.md`、`NOTICE.md` / `NOTICE.zh-CN.md` 等文档。

例外：`ubuntu-touch-port/patches/` 中针对 qtmir 的补丁及 `nubiascreenmode.*` 是 qtmir
（GPL-3.0）的衍生作品，按 GPL-3.0 提供；`patches/` 中针对 Linux 内核的补丁按 GPL-2.0 提供。

## 6. 许可证汇总

| 许可证 | 适用部分 |
| --- | --- |
| MIT | 本项目原创脚本、应用、文档 |
| GPL-3.0 | qtmir 补丁及衍生源码；bkerler/edl（第三方，未入库） |
| GPL-2.0 | Linux 内核补丁；oFono |
| Apache-2.0 | Halium 构建工具、Lima、Android 平台工具 |
| LGPL-2.1 | PulseAudio、systemd、maliit 等 |
| PolyForm Noncommercial 1.0.0 | musicdl（“声轨”应用的上游依赖） |
| 厂商专有 | 固件、vendor 二进制、原厂内核发布包（均不入库） |

## 7. 合规说明

1. 本仓库**不包含**努比亚/高通/第三方的专有固件、vendor 二进制、分区镜像与内核源码树；
   这些内容只存在于本地工作目录并被 `.gitignore` 排除。
2. 复现者需自行从合法渠道获取原厂固件，并遵守厂商许可与当地法律；因再分发厂商二进制
   产生的风险由再分发者承担。
3. musicdl 为 PolyForm Noncommercial 许可，任何商业使用、商业分发均不被允许；
   “声轨”应用仅作为个人学习用途的衍生使用。
4. 小说书源、净化规则、音乐接口均指向第三方站点，仓库不存储其内容；使用者需自行确认
   抓取行为是否符合目标站点条款与著作权法。
5. 本项目与努比亚、中兴、高通、UBports、Canonical 均无隶属或背书关系。

## 8. 主要参考资料

- Halium 文档：<https://docs.halium.org/>
- Halium 启动流程：<https://docs.halium.org/en/latest/Distribution.html>
- UBports 移植文档：<https://docs.ubports.com/en/latest/porting/>
- Mir / qtmir 源码：<https://github.com/MirServer/mir>、<https://gitlab.com/ubports/development/core/qtmir>
- Android boot image 头格式：<https://source.android.com/docs/core/architecture/partitions/boot-image-header>
- 高通 EDL / Firehose 协议：bkerler/edl 源码与文档
- 本项目取证记录：`ubuntu-touch-port/BOOT-CHAIN.zh-CN.md`、`docs/IMPLEMENTATION.zh-CN.md`
