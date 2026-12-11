<div align="right">

[English](NOTICE.md) · **简体中文**

</div>

# NOTICE

本项目（nubia Z20 / NX627J Ubuntu Touch 移植）包含或依赖以下第三方作品。
完整来源、版本与合规说明见 [docs/SOURCES.zh-CN.md](docs/SOURCES.zh-CN.md)。

## 许可证例外

仓库根目录的 [MIT License](LICENSE) 适用于本项目原创代码与文档，但以下部分除外：

- `ubuntu-touch-port/patches/` 中针对 qtmir 的补丁与 `nubiascreenmode.*`
  是 qtmir（GPL-3.0）的衍生作品，按 **GPL-3.0** 提供；
- `ubuntu-touch-port/patches/` 中针对 Linux 内核的补丁按 **GPL-2.0** 提供；
- 第三方组件不适用 MIT，遵循下列各自许可证。

## 运行时 / 构建依赖

| 组件 | 许可证 | 说明 |
| --- | --- | --- |
| Ubuntu Touch / UBports | 多许可证（GPL/LGPL/MIT/BSD 等） | 系统与 Lomiri 桌面 |
| Halium | 各子项目不同 | Halium 11 适配层 |
| halium-generic-adaptation-build-tools | Apache-2.0 | 构建工具 |
| qtmir | GPL-3.0 / LGPL-2.1 等 | 本仓库 `patches/` 中的衍生补丁按 GPL-3.0 |
| Mir | GPL-3.0 | 显示合成器 |
| libhybris | Apache-2.0 / GPL-3.0 / LGPL-2.1 等 | Android HAL 兼容层 |
| Linux kernel（LineageOS 17.1） | GPL-2.0 | 内核源码与补丁 |
| oFono | GPL-2.0 | 电话栈 |
| PulseAudio | LGPL-2.1 | 音频服务 |
| systemd | LGPL-2.1 | 服务管理 |
| bkerler/edl | GPL-3.0 | EDL 工具（默认不入库） |
| Lima | Apache-2.0 | 构建虚拟机（默认不入库） |

## 应用依赖与数据

| 组件 | 许可证 | 说明 |
| --- | --- | --- |
| musicdl（CharlesPikachu） | **PolyForm Noncommercial 1.0.0** | “声轨”应用的上游；**仅限非商业用途**，再分发需附带许可证文本与 Required Notice |
| tickmao/Novel legado 书源 | MIT | 书源 JSON 不随仓库分发 |
| legado 净化规则（第三方整理） | 以来源为准 | 不随仓库分发 |
| HarmonyOS SDK / DevEco Studio | 华为许可 | 仅用于构建互传鸿蒙端 |

## 专有内容（不随仓库分发）

努比亚/中兴、高通及其供应商的固件、vendor HAL、相机/音频/网络固件、原厂内核发布包、
EDL 分区备份等均**不在本仓库中**。它们仅存在于本地工作目录，并被 `.gitignore` 排除。
复现者需从自己的设备或合法渠道获取，并遵守相应许可。

## 商标

“nubia”“Z20”“NX627J”“Qualcomm”“Snapdragon”“Ubuntu”“UBports”“HarmonyOS”等
为其各自权利人的商标。本项目与上述公司无隶属或背书关系。
