<div align="right">

[English](README.md) · **简体中文**

</div>

# 努比亚 Z20 (NX627J) · Ubuntu Touch 24.04 移植

在 **nubia Z20（NX627J，骁龙 855 Plus / SM8150）** 上，用 UBports 的
**standalone kernel + Halium 11** 流程把 Ubuntu Touch 24.04（Lomiri）跑到可用状态，
并补齐双屏、通话、指纹、相机、蓝牙等原厂特性，另附四个自建 click 应用（声轨、小说阅读器、互传、录音机）。

> 这是个人实验性移植，不是 UBports 官方支持的设备。刷机有风险，务必先做 EDL 全分区备份。
> 本仓库只保存**源码、脚本、设备配置与文档**，不包含固件镜像、厂商二进制、内核源码树与分区备份。

---

## 当前状态

真机验证通过（截至 2026-12-12）：

| 功能 | 状态 | 实现要点 |
| --- | --- | --- |
| 冷启动进入 Lomiri 锁屏/桌面 | ✅ | Halium boot + systemd 会话；开机看门狗兜底 |
| 主屏显示 1080×2340 | ✅ | 自编 qtmir（Nubia 单屏补丁）+ HWC 2.4→2.1 适配 |
| 背面副屏切换 | ✅ | qtmir 显示配置 + `nubia-screen-apply/sync/panel-guard` |
| 双屏触摸 / 自动旋转 | ✅ | udev 触摸标记 + sensorfwd 等待 HAL |
| 亮度（含自动亮度） | ✅ | repowerd 背光 symlink + 自动亮度阈值表 + 开机自检 |
| 屏幕键盘 | ✅ | 屏蔽指纹 HAL 的 `uinput_nav` 假键盘 + maliit 随会话重启 |
| WiFi | ✅ | 匹配内核 ABI 的 `wlan.ko` + 开机加载服务 |
| 蓝牙 | ✅ | GENI UART `active` pinctrl + 修正 BT MAC 首字节 |
| 音频（扬声器/耳机/通话） | ✅ | PulseAudio droid 模块自检 + AMIC 上行补丁 |
| 录音 / 录像 | ✅ / 部分 | 录音修好输入路由；录像可写入，完整验收待做 |
| 电话（呼出/接通/短信） | ✅ | ofono `binderplugin` + radio HAL 权限 |
| 运营商名称中文化 | ✅ | `LD_PRELOAD` 微补丁（移动/联通/电信） |
| 振动 | ✅ | AW8695 驱动节点改名 + 默认波形 |
| 相机取景 | ✅ | 内核启用 `CONFIG_SPECTRA_CAMERA` + OIS 修复 |
| 指纹（左右双侧） | ✅ | biometryd 重试 + RPMB 权限 + 双 TA 模板 |
| 电源键锁屏 / PIN / 指纹解锁 | ✅ | 移出 `nopasswdlogin` 组使 `CanLock()` 生效 |
| 离线开机时钟 | ✅（软件兜底） | RTC 只读，开机从持久化文件恢复时间 |
| OTA / 官方 Installer | ❌ | 非目标 |
| 副屏作为独立桌面 | ❌ | 仅做正/背屏切换，不做双桌面 |

完整功能矩阵与技术细节见 [docs/IMPLEMENTATION.zh-CN.md](docs/IMPLEMENTATION.zh-CN.md)。

## 截图

仓库不随附真机截图（截图可能包含局域网 IP、设备名与配对码等个人信息）。
功能状态以上表为准，可自行构建后截图。

---

## 仓库结构

```
.
├── README.md                     # 英文说明（默认）
├── README.zh-CN.md               # 本文件（简体中文）
├── LICENSE                       # 原创代码许可证（MIT）
├── NOTICE.md                     # 第三方组件与许可证摘要（英文）
├── NOTICE.zh-CN.md               # 第三方组件与许可证摘要（中文）
├── DEVLOG.md                     # 工程日志索引：铁律、已确认事实、死路清单（中文）
├── devlog/                       # 每日变更与执行日志 YYYY-MM-DD.md（中文）
├── docs/
│   ├── IMPLEMENTATION.md         # 完整实现过程（英文）
│   ├── IMPLEMENTATION.zh-CN.md   # 完整实现过程（中文）
│   ├── SOURCES.md                # 上游来源、版本、许可证、资料来源（英文）
│   └── SOURCES.zh-CN.md          # 上游来源、版本、许可证、资料来源（中文）
└── ubuntu-touch-port/
    ├── deviceinfo-nx627j         # UBports standalone-kernel 设备配置
    ├── ut-build-2404.yaml        # Lima 构建虚拟机定义（Ubuntu 24.04）
    ├── flash-ubuntu-touch.sh     # 刷写 boot/system（含 nubia_unlock）
    ├── restore-stock-boot.sh     # 回滚原厂 boot
    ├── backup-edl.sh             # EDL 全分区备份
    ├── make-Image-dtb.sh         # Image + SoC dtb 表 → Image.gz-dtb
    ├── BOOT-CHAIN.md             # 启动链取证与分析（英文）
    ├── BOOT-CHAIN.zh-CN.md       # 启动链取证与分析（中文）
    ├── qtmir-build-plan.md       # qtmir 补丁构建方案与失败记录（英文）
    ├── qtmir-build-plan.zh-CN.md # qtmir 补丁构建方案与失败记录（中文）
    ├── patches/                  # 内核/qtmir/显示/振动补丁与源码
    ├── z20-device-scripts/       # 设备端 systemd 服务与脚本（/etc、/usr/local）
    ├── apps/
    │   ├── novel-reader/         # 小说阅读器（UT click 应用）
    │   ├── musicdl-web/          # 声轨（UT click 应用 + Web 播放器）
    │   ├── lanshare/             # 互传（UT click 应用）
    │   └── lanshare-harmony/     # 互传（鸿蒙 ArkTS 端）
    ├── click-apps/               # 录音机 click 应用
    └── firmware/                 # 仅保留 cmdline / defconfig 等文本（镜像不入库）
```

## 文档索引

| 文档 | 内容 |
| --- | --- |
| [docs/IMPLEMENTATION.zh-CN.md](docs/IMPLEMENTATION.zh-CN.md) | 从取证、内核、启动链到显示/音频/电话/指纹/应用的完整实现过程 |
| [docs/SOURCES.zh-CN.md](docs/SOURCES.zh-CN.md) | 上游项目、版本、许可证、固件与数据来源、合规说明 |
| [ubuntu-touch-port/BOOT-CHAIN.zh-CN.md](ubuntu-touch-port/BOOT-CHAIN.zh-CN.md) | SM8150 启动链取证、ramdisk/system-as-root 结论 |
| [ubuntu-touch-port/qtmir-build-plan.zh-CN.md](ubuntu-touch-port/qtmir-build-plan.zh-CN.md) | qtmir 显示配置补丁的三次尝试与回滚 |
| [DEVLOG.md](DEVLOG.md) | 原始工程日志索引：铁律、已确认事实、死路清单、当前状态、日期索引 |
| [devlog/](devlog) | 每日变更与执行日志，含失败尝试与回滚记录 |

## 复现概览

> 详细命令、参数与坑见 [docs/IMPLEMENTATION.zh-CN.md](docs/IMPLEMENTATION.zh-CN.md)。

### 1. 准备构建环境

macOS 上用 Lima 起 Ubuntu 24.04 虚拟机（4 核 / 8 GB 起，建议 8 核 / 16 GB）：

```bash
cd ubuntu-touch-port
limactl start --name=ut24 ut-build-2404.yaml
limactl shell ut24
```

内核必须在**虚拟机原生磁盘**编译（macOS 共享目录大小写不敏感，会丢同名文件导致编译失败）。

### 2. 先备份（强制）

```bash
bash ubuntu-touch-port/backup-edl.sh   # 产出 backup/images/lun0..lun5
```

EDL 工具（bkerler/edl，GPL-3.0）与 Loaders 不随仓库分发，按 [docs/SOURCES.zh-CN.md](docs/SOURCES.zh-CN.md) 获取。
备份完成前不要刷任何分区。**永远不要刷写或擦除 `dtbo` 分区**（板级 DTS overlay 全在里面）。

### 3. 取上游源码并构建

```bash
# 内核（LineageOS 17.1，4.14.180）
git clone -b lineage-17.1 https://github.com/gesangtome/android_kernel_nubia_sm8150.git ~/kernel-nx627j
# 设备树（参考）
git clone -b lineage-17.1 https://github.com/gesangtome/android_device_nubia_nx627j.git ~/device_nubia_nx627j
# UBports Halium 构建工具
git clone https://gitlab.com/ubports/porting/community-ports/halium-generic-adaptation-build-tools.git ~/build-tools

export LD=ld.lld
cd build-tools
cp ../deviceinfo-nx627j ./deviceinfo-nx627j
ln -sf deviceinfo-nx627j deviceinfo
./build.sh -d nx627j -b $HOME/utwork
```

产物为 `halium-boot.img` 与 `ubuntu-touch-system.img`（本项目实际命名为
`firmware/out/nx627j-boot-ota.img` / `nx627j-system-ota.img`）。

### 4. 刷写

```bash
bash ubuntu-touch-port/flash-ubuntu-touch.sh
# 脚本内含：fastboot oem nubia_unlock NUBIA_NX627J → flash boot → flash system → reboot
```

回滚原厂 boot：`bash ubuntu-touch-port/restore-stock-boot.sh`；整机救砖走 EDL 写回备份。

### 5. 安装设备侧修复

```bash
cd ubuntu-touch-port
sudo cp -a z20-device-scripts/etc/. /etc/
sudo cp -a z20-device-scripts/usr/. /usr/
sudo systemctl daemon-reload
```

包含开机看门狗、显示/背光/指纹/时钟/录音/网络等系统服务，清单见
[z20-device-scripts](ubuntu-touch-port/z20-device-scripts)。

### 6. 安装应用

```bash
bash ubuntu-touch-port/apps/novel-reader/deploy.sh
bash ubuntu-touch-port/apps/musicdl-web/deploy.sh
bash ubuntu-touch-port/apps/lanshare/deploy.sh
```

鸿蒙端互传工程用 DevEco Studio 打开 `apps/lanshare-harmony/` 构建。

## 应用

| 应用 | 说明 | 目录 |
| --- | --- | --- |
| 小说阅读器 | 本地 TXT + legado 书源在线搜索/阅读，分页翻页、目录置顶、正文净化、进度持久化 | [apps/novel-reader](ubuntu-touch-port/apps/novel-reader) |
| 声轨 | 基于 musicdl 的搜索/下载/播放，Suru 风格、歌词、播放列表、后台守护切歌 | [apps/musicdl-web](ubuntu-touch-port/apps/musicdl-web) |
| 互传 | UDP 广播发现 + 配对 + 文字/图片/文件传输，UT 与鸿蒙双端互通 | [apps/lanshare](ubuntu-touch-port/apps/lanshare) / [apps/lanshare-harmony](ubuntu-touch-port/apps/lanshare-harmony) |
| 录音机 | 录音/回放/删除，存 `~/Music/Recordings` | [click-apps/com.example.recorder](ubuntu-touch-port/click-apps) |

## 已知限制

- 副屏只做“正/背屏切换”，不是独立桌面；切换过渡用全黑遮蔽，仍有极短黑场。
- 相机仅验证取景；录像“录制→停止”链路未完整验收。
- 指纹模板存于 TA/RPMB，**每次重启后需重新录入**。
- RTC 硬件只读，离线开机时间靠软件恢复，联网后由 NTP 校正。
- 系统分区仅 4.8 GB，journald 必须限容，否则写满会导致图形会话起不来。
- qtmir 自编库与官方 Mir 1.8.3 非二进制等价，目前使用官方库 + Nubia 单屏补丁；
  彻底消除应用启动时重复下发显示配置仍需在**匹配的构建基线**上重编。

## 免责声明

- 本项目仅供个人学习、研究与设备自用，不提供任何明示或暗示的担保。
- 刷机、解锁、EDL 写入均可能导致设备变砖、数据丢失或失去保修，操作前请自行备份并确认风险。
- 仓库不包含努比亚/高通的专有固件与 vendor 二进制；复现时需从**你自己的设备**提取，
  并遵守厂商许可与当地法律。
- 第三方音乐/书籍内容版权归各平台与作者所有，相关应用仅作技术演示，请勿用于商业用途。

## 许可证与来源

- 本项目原创代码与文档：[MIT](LICENSE)。
- 第三方组件（Halium、UBports、qtmir、Linux kernel、bkerler/edl、musicdl、legado 书源等）
  遵循各自许可证，详见 [NOTICE.zh-CN.md](NOTICE.zh-CN.md) 与 [docs/SOURCES.zh-CN.md](docs/SOURCES.zh-CN.md)。
- 特别说明：`musicdl` 使用 **PolyForm Noncommercial 1.0.0**，仅限非商业用途；
  “声轨”应用作为其衍生使用同样仅限个人非商业场景。

## 致谢

感谢 Halium / UBports / Lomiri / Mir / libhybris 社区，以及
[gesangtome](https://github.com/gesangtome) 的 NX627J 内核与设备树、
[bkerler/edl](https://github.com/bkerler/edl)、
[CharlesPikachu/musicdl](https://github.com/CharlesPikachu/musicdl)、
[tickmao/Novel](https://github.com/tickmao/Novel) 等开源工作。
