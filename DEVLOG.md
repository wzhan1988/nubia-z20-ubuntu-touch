# DEVLOG.md — 努比亚 Z20 (NX627J) Ubuntu Touch 移植

> 本文件是项目的**唯一事实来源**，并按日期拆分以控制阅读量：
> - **本文件**：常读核心（铁律、已确认事实、死路清单、有效路径、未解决/风险）+ 当前状态 + 日期索引；
> - **`devlog/YYYY-MM-DD.md`**：按日期的变更与执行日志，**按需只读相关日期**，不要全量通读。
> - 维护约定：每完成一步操作，必须追加到当天日期文件（格式见 §6）；`devlog/` 的更新随仓库同步提交推送。

> 本文件与 `devlog/` 是中文原始工程日志（含试错与回滚记录），随仓库公开同步；
> 面向外部的概述见 [README.md](README.md) / [README.zh-CN.md](README.zh-CN.md) 与
> [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md) / [docs/IMPLEMENTATION.zh-CN.md](docs/IMPLEMENTATION.zh-CN.md)。

> **设备连接已固化在 §4.7**（SSH：`ssh -i ~/.ssh/id_z20 root@<设备IP>`；串口：`tools/z20-serial.py`）。
> 直接照用，不要每次先重新探测连接方式。

## 当前状态（截至 2026-12-09）

- **主线可用**：系统可冷启动自动进入 Lomiri 锁屏/桌面；显示（含正/副屏切换与双屏触摸）、WiFi、音频、蓝牙、振动、自动旋转、亮度、相机取景、应用列表与 click 应用、屏幕键盘均已在真机验证。
- **存储**：111GB `userdata`（`/dev/sda13`）已挂到 `/userdata` 并 bind 为 `/home`（可用约 99GB）。
- **电话**：ofono 走 binder radio HAL 后 modem 正常识别，可呼出/接通；通话**上下行音频均已通**（上行 AMIC 补丁 `voice-dmic-ef`，2026-12-10 真机验证通过）。运营商名称已中文化（CMCC→中国移动，LD_PRELOAD 微补丁，见 §0.12）。
- **录音**：已修（2026-12-10）。`/vendor/etc/audio/audio_policy_configuration.xml` 的 `primary input` 路由原先缺 Built-In Mic，PA 只能选 `input-fm_tuner` → HAL 走 `fm-virtual-record`/`capture-fm` → 全零。补上内置麦后 HAL 走 `audio-record`+AMIC `handset-mic`，录音自测 MAXABS 15418（播 1kHz 音），见 §0.7。
- **录像**：已能写入数据，「录制→停止」尚未完整验收（与录音是两条链路）。
- **录音机**：自建 click 应用 `com.example.recorder`（录音/回放/删除，存 `~/Music/Recordings`，2026-12-10 安装，后端 API 自测通过），见 `devlog/2026-12-10.md`。
- **声轨（musicdl）**：Web 播放器工程在 `ubuntu-touch-port/apps/musicdl-web/`，功能已做到 Suru/Lomiri 风格 + 全屏歌词 + 播放列表/下载历史/播放记录持久化（点歌自动入列、可本地播放、冷启动续播）。**当前设备已安装（1.0.0，2026-12-11 11:45 重装）**：已下载曲目按歌名+艺人跨音源去重（点击下载提示「已下载」）、应用改名「声轨」、移除开屏黑底与「音乐下载器」提示、歌词已并入播放页（无独立歌词页）、锁屏/后台由守护进程按同步队列自动切歌。**升级前端后必须给 WebEngine URL 加启动时间戳**（`Main.qml` 的 `backendUrl` 已加 `?t=Date.now()`），否则 QtWebEngine 会复用旧主文档缓存，用户看到的还是旧页面。**UT 不支持应用内后台播放**（退后台时 UAL 对整个应用 cgroup 发 SIGSTOP，QML `MediaPlayer` 也不走 media-hub，平台层限制）。重新安装用 `deploy.sh`，命令与坑见 `devlog/2026-12-10.md`。**2026-12-12 修四件事（见 `devlog/2026-12-12.md`）**：①「已下载却播不了」根因是 `Library.get()` 先命中播放列表那条（没有 `path`），于是回退到早就过期的远端 URL——`local_path()` 现在跨桶按 id/歌名+艺人兜底，`playlist/add` 支持从下载历史加进列表并带上 `path`；②页面禁用缩放（viewport `user-scalable=no` + `touch-action:manipulation` + 拦双指/Ctrl 滚轮）；③播放失败自动跳下一首（守护进程 GStreamer `ERROR` 按队列前进，整条队列都失败才停；前端 `prepare` 失败同样跳）；④蓝牙断开自动暂停（守护进程轮询 `pactl list short sinks`，`bluez` sink 从有变无且正在播放 → 暂停并置 `paused_by=bluetooth`）。**2026-12-12 晚接 MPRIS**：守护进程注册 `org.mpris.MediaPlayer2.musicdl`，顶部声音指示器因此显示封面/歌名/上一首·播放-暂停·下一首，耳机线控与蓝牙 AVRCP 也能控制（Pause/Play/Next/Seek 已用 `gdbus` 实测，`PropertiesChanged`/`Seeked` 正常）。**锁屏不显示**——`/usr/share/lomiri/Greeter` 里没有任何 MPRIS 消费方，是系统侧限制。指示器按 `DesktopEntry + ".desktop"` 找应用信息，所以 `deploy.sh` 会额外补一个 `com.example.musicdl_musicdl.desktop` 别名文件（装出来的文件名带版本号，直接引用会对不上）。扬声器无声（PA 缺 `module-droid-card`）已修复：launcher 启动前自检 + 开机 watchdog 重启 PA（2026-12-09）。
- **指纹**：右侧传感器录入/识别链路已通（无界面录入 `ENROLL_OK`，模板已保存；锁屏时 HAL 出现 `gf_hal_authenticate`）。**锁屏/电源键锁屏已可用（2026-12-10 修复，见 §0.13）**：电源键熄屏 → `PromptLock` → 会话内 greeter 锁屏，PIN/指纹均可解锁；**不要用 `dm-tool lock`/lightdm 独立 greeter 会话**（本机切换后黑屏，是会话切换问题）。**左右双侧均已录入并验证解锁（2026-12-10 21:47）**：中断 handler 左为 `gf`（msmgpio-dc 101）、右为 `gf_right`（msmgpio-dc 118），硬件/驱动/HAL 双 TA 均正常；左右两侧**模板独立、可共存**，`onEnumerate` 同时列出左侧 fid `-1969895359`、右侧 fid `-1493445795`；锁屏认证**自动双边监听**，按哪侧就切哪侧 TA（右解锁 `match_score=45`，左解锁 `match_score=87`）。**录入是单侧的**：enroll 只给“HAL 内部最后按压侧”供电，单靠 `setprop sys.fp.auth_ta` 不可靠（会被手指按压覆盖）；可靠流程：**先在锁屏按压目标侧一次（认证失败也会把 TA 切到该侧）→ 用 PIN 解锁 → 设置里新增指纹 → 全程只按目标侧**（右侧需约 10 段、左侧 3 段）。按错侧的表现：另一侧无中断（60s 后 `onError(3)`），或同一手指已在该 TA 时报 `GF_ERROR_DUPLICATE_FINGER`(1013)。设置应用打开会触发 `mir_buffer_is_valid` 卡死。
- **最近工作**：2026-12-10（通话上行验证通过；**电源键锁屏已修：根因 phablet 在 `nopasswdlogin` 组导致 Lomiri `CanLock()=false`，见 §0.13**；**左右双侧指纹均已录入、锁屏双侧解锁均已验证（右 fid `-1493445795`、左 fid `-1969895359`）**；RPMB 权限服务已修；
  **「每次开机停在锁屏/时钟界面」已修：根分区 100% 占满导致 lomiri 无法建 Xwayland 锁文件**，冷启动已验收；
  **「大多数应用打不开」已定案：会话被反复 `restart lightdm` 破坏（`mir_buffer_is_valid` 失效、qtmir 收不到应用 surface），不是 libhybris 缺陷**；一次干净整机重启后应用可正常打开并已截图验证），详见 `devlog/2026-12-10.md`。

## 日期索引（按需读取）

| 日期 | 文件 | 主要内容 |
| --- | --- | --- |
| 2026-12-13 | `devlog/2026-12-13.md` | **AIChat 简体中文版（`apps/aichat-zh/`）：375 处 `i18n.tr()` 文案内联汉化（282 条唯一串）+ 后端可见报错汉化 + 桌面名「AI 聊天」；沿用原包名 `aichat`（配置/聊天记录保留），版本 `1.0.10`；踩到「版本号带 `+` 导致 lomiri-app-launch 拒绝启动」「重装会丢随包 `bin/aichat`」两个坑；gettext 探针证明本机 `i18n` 只查系统 locale 目录、不看 click 包内 `share/locale`** |
| 2026-12-12 | `devlog/2026-12-12.md` | **声轨（musicdl）修四个 bug：①已下载却播不了（根因 `Library.get()` 先命中播放列表那条、无 `path` → 回退到过期远端 URL；`local_path` 改跨桶兜底 + `playlist/add` 支持从下载历史加入并带 `path`）②禁用页面缩放 ③播放失败自动跳下一首（守护进程 `ERROR` 按队列前进 + 前端兜底）④蓝牙断开自动暂停（守护进程轮询 `pactl` sink，`bluez` 消失即暂停）**；包名改为 `com.example.musicdl` 并清掉旧包；**接 MPRIS（守护进程注册 `org.mpris.MediaPlayer2.musicdl`）→ 状态栏显示封面/歌名/三键、耳机与蓝牙线控可控；锁屏不显示（greeter 没有 MPRIS 消费方）**；**修自带笔记闪退（`libevernoteplugin.so` 在 glibc 2.39 懒绑定下 GOT 被写成非法地址，给 `lomiri-notes-app-migrate.py` 注入 `LD_BIND_NOW=1`，见 §0.14）** |
| 2026-12-11 | `devlog/2026-12-11.md` | qtmir 显示配置补丁的三次尝试与回滚；恢复 PIN 解锁（移除 nopasswdlogin）；**声轨（musicdl）已下载去重、改名与移除黑底启动提示（11:45）**；**新增 click 应用「小说阅读器」`com.example.novel`（本地 TXT 阅读，后端用 systemd-run 脱离应用 cgroup，12:50）**；**阅读器改单栏分页 + 左右翻页、加书源导入与在线搜索（15:10，17:50 验收）；翻页动画优化为跟手拖动 + 接缝投影 + 章节淡入（18:00）；导入 tickmao/Novel 384 个 legado 书源并支持单书源搜索、搜索结果流式加载、搜索框下状态行与 20s 超时兜底（18:30）；新增「精准」搜索开关（18:37）；书源链接一键导入（20:50）；搜索改为全部启用书源并发、可随时停止、无总时限，设备书源 1912（21:45）；工具栏加目录按钮、修复倒序与重复目录（12-12 06:20）；正文段落首行缩进（12-12 06:25）；目录一键置顶（12-12 06:28）；修复切书进度丢失（12-12 06:31）；搜索加入后台化/失败不跳转/加载防闪旧书（12-12 06:41）；正文净化规则（12-12 06:59）；书源分页章节自动合并（`第(1/3)页` 抓全后续页，12-12 07:50）；阅读页默认全屏 + 点中间浮动菜单（12-12 19:10）；后台预抓下一章消除末页卡顿（12-12 19:25）；切章加载提示改为超时才显示（12-12 19:40）**；**新增「互传」局域网应用：UT click 应用（`com.example.lanshare`）+ 鸿蒙 ArkTS 工程，UDP 广播发现 / 双向配对 / 文字 / 图片 / 文件（24MB 实测）双端联调通过（19:45）；消息支持长按选择复制** |
| 2026-12-10 | `devlog/2026-12-10.md` | **通话上行麦克风修复（`voice-dmic-ef`→AMIC，真机验证通）；录音全零修复（policy `primary input` 补 Built-In Mic，MAXABS 204→15418）；重启/乱 restart 后通话音频被拆的排障与教训；指纹 biometryd 修复（启动竞态 + AppArmor 崩溃）；运营商名称中文化（CMCC→中国移动，LD_PRELOAD 微补丁 §0.12）；电源键锁屏修复（phablet 在 `nopasswdlogin` 组导致 `CanLock()=false`，§0.13）**；musicdl 顶部空白修复（根因是 Page 额外预留 units.gu(4)=126px）+ 静态缓存 no-cache + 字号/图标放大；界面改为 Suru/Lomiri 设计语言；**播放器加持久化库（播放列表/下载历史/播放记录，点歌自动入列、本地播放、冷启动续播）** |
| 2026-12-09 | `devlog/2026-12-09.md` | musicdl Web 播放器；冷启动自动进桌面固化；屏幕键盘修复；电话呼出与通话音频；ofono binder 修复 |
| 2026-12-08 | `devlog/2026-12-08.md` | 蓝牙修复；录像（进行中）；相机取景；自动旋转；应用列表/click 启动；亮度；振动；WiFi |
| 2026-12-07 | `devlog/2026-12-07.md` | 触摸；音频；WiFi 进展（已回退）；应用启动慢；最新进度 22:00（显示链路/Lomiri 会话）；执行日志 |
| 2026-12-05 | `devlog/2026-12-05.md` | 当前决策（20:47）；执行日志 |
| 2026-12-04 | `devlog/2026-12-04.md` | 执行日志（恢复官方 Android、离线重梳理）；§7 当前实现路线；历史待办（K20–K22 作废记录） |
| 2026-12-03 | `devlog/2026-12-03.md` | 启动架构定论；ramdisk 探针 v4/v5/v5n；执行日志 |

---

## 0. 铁律（不可违反）

1. **每次刷写前必须执行** `fastboot oem nubia_unlock NUBIA_NX627J`
   - 这是本机型解锁 fastboot 分区写保护的必要步骤，不做则刷写会被拒绝。
   - 适用范围：`fastboot flash boot`、`fastboot flash system`、任何 `fastboot flash *` 操作。
   - 该口令由用户提供，属于本机型的强制流程要求。
2. **绝对不要刷写或擦除 `dtbo` 分区。**
   - 本机型的板级硬件描述（.dts overlay）全部在 dtbo 里，`boot.img` 自身不含板级 dtb。
   - 刷错或擦除 dtbo = 直接变砖且无法靠重刷 boot 恢复。
3. **不要重复验证「死路清单」里的方法。** 见 §3。
4. **每完成一步操作，必须在当天日志 `devlog/YYYY-MM-DD.md` 追加一行结果**（做了什么 / 结果 / 产物或报错，格式见 §6）。  
   失败也要记，记清报错关键行，避免下次重复。
5. 涉及手机写入的操作，先确认有回滚依据；当前 EDL 全分区备份**已完整**（`backup/images/`，  
   含 `boot/system/vbmeta/misc/cache/abl/...`），回滚路径见 §4.6、§5。
6. **每个实验的判据必须能唯一解释。** 禁止用「USB 枚举数 = 0 / 屏幕看起来卡住」这类  
   无法区分「EDL / 已关机 / 卡死」的间接现象下结论（教训见 §5.7）。  
   要求：判据必须是**设备侧主动产生、主机侧只能有一种解释**的信号。

---

## 0.1 必知红线（已实现功能冻结清单，2026-12-09 用户要求）

> 用户原话：「已经实现的功能，添加到必知红线，不允许再动了，有更好的方案再讨论。不要改了这个功能，就把其他功能改坏了。改之前必须读取 DEVLOG.md！！！」
>
> 规则：以下功能已真机验证可用，**默认冻结**。任何改动若会触碰它们的实现路径，必须先在本文件写下方案 + 回滚办法，并得到用户明确同意后才可动手。

| 冻结功能 | 实现位置（动之前必须确认） |
| --- | --- |
| 显示：主屏 1080x2340 正常、副屏黑、单屏模式 | 本地编译的 `libqt5mir1server.so.1`（nubia 单屏补丁，备份 `/root/libqt5mir1server.so.1.bak-*`）+ `z20-panel-guard` |
| 双屏触摸、自动旋转、亮度（含自动亮度） | qtmir 补丁 / udev / 面板守护脚本 / `ut-backlight-fix`（repowerd 背光 symlink）/ `z20-brightness-check` |
| 音频：扬声器、耳机、通话下行、**通话上行（AMIC）**、系统音量（软件音量） | `z20-audio-setup`、PA 自检 + 开机 watchdog、`/vendor/etc/mixer_paths_tavil.xml` 的 `voice-dmic-ef`→AMIC 补丁（2026-12-10 验证）、`/etc/systemd/user/pulseaudio.service.d/z20-voice.conf` 的 `hw_volume=false`（2026-12-13，见 §0.15） |
| 蓝牙、振动、WiFi、相机取景 | 见 `devlog/2026-12-08.md` |
| 应用列表与 click 应用启动、屏幕键盘 | Lomiri 会话配置（用户级） |
| 电话呼出/接通（ofono + binder radio HAL） | ofono 配置，见 `devlog/2026-12-09.md` |
| 运营商名称中文化（CMCC/CHINA MOBILE→中国移动，CU/CT 同理） | `/usr/local/lib/libz20-operator-name.so` + `/etc/systemd/system/ofono.service.d/zz-z20-operator-name.conf`（见 §0.12） |
| 电源键锁屏（power key → `PromptLock` → 会话内 greeter；PIN/指纹解锁） | `/etc/group` 中 phablet **不得**在 `nopasswdlogin` 组（否则 `CanLock()=false`，锁屏被静默拒绝，见 §0.13）；不要用 `dm-tool lock` |
| 开机 `/home` = userdata（必须在会话前完成） | `/usr/local/sbin/z20-userdata-setup.sh` + `z20-userdata-setup.service` |
| musicdl click 应用 | 见 `devlog/2026-12-09.md` |

附加约束：
1. 改 A 功能前先确认不会影响 B；改动必须最小、可回滚（先备份并记录备份路径）。
2. 验证优先用 `systemctl restart lightdm`，**不得为验证反复整机重启**；只有黑屏且无会话时才允许重启，且一次为限。
3. 任何回滚/失败方案必须当天写入 `devlog/YYYY-MM-DD.md`，含报错关键行。
4. 若黑屏但会话在：等 1~2 分钟或让用户从底部上滑，不要反复杀会话。

---

## 0.2 开机时序优化方案（2026-12-09 22:10 实测，待用户批准后执行）

**测量数据（本次冷启动 journal）**：

- userspace 起点 12.2s；`lxc-android-config` 23.2s；lightdm 47s；**开机完成（FinishTimestamp）94.4s**
- `systemd-analyze critical-chain graphical.target`：multi-user.target @1min22s，**卡在 `ofono.service`**
  - ofono 是 `Type=dbus` + `BusName=org.ofono`：systemd 要等 phone HAL 在 LXC 容器里注册 D-Bus 名，超时上限 90s
- `systemd-analyze blame` 头部：z20-boot-watchdog 38.5s、ut-sensors-hal-wait 36.4s、bluebinder 31.1s
- 本次 lightdm `NRestarts=0`；`/run/mir_socket` 存在，看门狗未触发重启
- 用户会话侧：`mtp-server-usb-moded-watcher` 每 1 秒重启一次直至 60 次（仅影响 MTP，另案）

**方案 P1（唯一拟改动）**：

- 新增 drop-in `/etc/systemd/system/ofono.service.d/ready-fast.conf`，内容 `[Service]` + `Type=simple`
- 效果：multi-user.target 不再等 `org.ofono`，开机完成预计 94s → 约 25~30s，开机画面提前消失
- 不改 ofono 进程/参数/配置；电话（红线功能）实现路径不变，只是单元就绪语义
- 回滚：删除该 drop-in + `systemctl daemon-reload`（原 unit 文件不动）
- 验证：执行后 **重启一次** 整机，看 `systemd-analyze` 与 `systemctl show -p FinishTimestampMonotonic`

**本轮不做**：

- `z20-boot-watchdog.sh` 的 90s 容器等待与 3×lightdm 重启循环：等 P1 验证后再议
- `mtp-server-usb-moded-watcher` flapping：另案

---

## 0.3 开机强制回到正面屏（2026-12-09 23:20，用户批准）

**问题**：`~/.config/nubia-screen-mode` 持久化。切到 `back` 后一旦重启，系统按 `back` 启动，
界面渲染在背面屏，正面看起来「所有应用都打不开」，必须在正面手动敲命令才能切回。

**方案（最小改动，独立可删）**：新增 oneshot 服务 `/etc/systemd/system/z20-screen-mode-default.service`
- 顺序：`After=z20-userdata-setup.service local-fs.target`、`Before=lightdm.service`
  （必须等 userdata 挂到 `/home` 之后再写，否则会写进 rootfs 的旧 home）
- 动作：把 `/home/phablet/.config/nubia-screen-mode` 写成 `front`，属主 phablet
- 效果：任何断电/重启后必定正面屏 + 正面触摸可用；要用背屏仍可手动切换，切完一直有效直到下次重启
- **不动** qtmir 库、驱动、面板守护、`nubia-screen-apply` 本身

**回滚**：`systemctl disable --now z20-screen-mode-default && rm /etc/systemd/system/z20-screen-mode-default.service && systemctl daemon-reload`

**验证**：重启一次，检查 mode 文件=front、panel0 背光>0、panel1=0、守护抓 second_touch、应用可打开。

### 0.3.1 2026-12-10 补丁：开机默认同时重置 GSettings（修「重启后前屏全黑」）

**现象**：重启后前屏全黑、背屏亮（panel0 背光 0 / panel1 736），串口 shell 正常、lightdm 与所有服务 active。

**取证**：
- `~/.config/nubia-screen-mode` = `back`，但 `z20-screen-mode-default.service` 日志显示开机已成功写入 `front`。
- `gsettings get com.nubia.screen mode` = `'back'`；`/usr/local/sbin/nubia-screen-sync` 启动时读 mode 文件与 GSettings，
  **两者不一致时以 GSettings 为准**（`"$APPLY" "$gmode"`），于是开机把系统切回背屏 → 前屏黑。
  §0.3 只重置了 mode 文件，没重置 GSettings，所以该「开机强制正面屏」被 sync 守护绕过了。

**方案（最小改动，仍不碰 qtmir/apply/guard/sync 逻辑）**：
- 新增 `/usr/local/sbin/z20-screen-mode-boot`：写 mode 文件=front + `su phablet -c "XDG_RUNTIME_DIR=/run/user/32011 dbus-run-session -- gsettings set com.nubia.screen mode 'front'"`
- `z20-screen-mode-default.service` 的 `ExecStart` 改为调用该脚本（顺序/依赖不变：userdata 之后、lightdm 之前）
- 效果：mode 文件与 GSettings 在会话启动前就一致为 front；sync 启动后只会 `--lights-only front`，不再切背屏
- **不动** `nubia-screen-sync`、`nubia-screen-apply`、`nubia-panel-guard`、qtmir 库、驱动

**回滚**：
```bash
cp -a /root/z20-screen-mode-default.service.bak-20261210 /etc/systemd/system/z20-screen-mode-default.service
rm /usr/local/sbin/z20-screen-mode-boot
systemctl daemon-reload && systemctl start z20-screen-mode-default
```

**验证（待整机重启验收）**：重启后前屏亮、panel0>0、panel1=0、`gsettings get com.nubia.screen mode`=`'front'`、应用可打开。

---

## 0.4 通话上行麦克风修复（2026-12-09 23:58 打补丁；2026-12-10 真机验证通过 ✅）

**现象**：通话下行（听筒）正常，上行完全无声；`parecord` 录音 14~20 秒全为 `rms=0 max=0`。

**取证**：
- 容器 logcat：`usecase(31: fm-virtual-record)`、`start_input_stream: pcm_prepare returned -1`、
  `cannot open device '/dev/snd/pcmC0D1c'`、`snd_device(190: voice-dmic-ef)`
- `/vendor/etc/mixer_paths_tavil.xml` 对照：
  - `voice-dmic-ef` → `dmic-endfire`（数字麦 DMIC）
  - `handset-mic` → `ADC MUX7=AMIC`、`AMIC MUX7=ADC1`、`DEC7`、`CDC_IF TX7 MUX=DEC7`、`AIF1_CAP Mixer SLIM TX7`
- 结论：本机手持麦克风是**模拟麦（AMIC/ADC7）**，但语音上行路径选了 DMIC → 采不到任何声音。

**方案（单一改动）**：备份 `/vendor/etc/mixer_paths_tavil.xml` 后，把 `voice-dmic-ef` 的路径体
从 `<path name="dmic-endfire" />` 换成与 `handset-mic` 一致的 AMIC 控制序列（DEC7 链路不变）。

- **不动**：`voice-handset`（下行）、`voice-call`、扬声器、耳机、PA 配置、qtmir、显示
- **回滚**：`cp /home/phablet/mixer_paths_tavil.xml.bak-mic /vendor/etc/mixer_paths_tavil.xml` + 重启一次
- **验证**：重启后打一次电话，对方能听到声音；`logcat` 里应出现 `snd_device(190: voice-dmic-ef)` 且不再有 `pcm_prepare returned -1`
- 副作用范围：所有走 `voice-dmic-ef` 的语音上行（含免提通话）都会改用 AMIC；本机只有 AMIC 麦，属正确行为

**2026-12-10 真机验证结论（已通过）**：

- 用户实拨真人通话确认：**对方能听到本机说话（上行通），本机也能听到对方（下行通）**。
- 直拨 10086 的 logcat 取证（健康路径）：`adev_set_mode: mode 2` → 同时 `enable_snd_device(28: voice-handset)` + `enable_snd_device(190: voice-dmic-ef)` + `Apply path: voicemmode1-call handset` → `is_call_active:1 in_call:1, mode:2` **稳定约 15s**，挂断后才 `mode 0`。
- 补丁 md5 `9ceced6f84e7dd2fa9f65dda035364`；原始备份 `/home/phablet/mixer_paths_tavil.xml.bak-mic` md5 `0909f1b94bc4b0c2a5db9fda527d8b76`。

**★ 重要教训（勿重蹈）**：为验证本次补丁反复 `restart` telepathy / mission-control / pulseaudio，会把容器音频策略与通话栈搞乱——
表现为「通话 State=active 但音频 HAL 约 1s 后 `adev_set_mode: mode 0` 把听筒/上行设备拆掉、路由在 handset/speaker/standby 间乱跳」，听起来就是「听筒也没声音」。
**正确处理：不要零碎重启这些服务来“修”通话；做一次干净整机重启即可恢复**（本次即如此恢复）。日常验证单个改动优先 `systemctl restart lightdm`，但**不要在同一问题上来回 restart telephony/PA**。

---

## 0.5 根分区空间（2026-12-10 事故固化，必读）

**根分区只有 4.8G（`/dev/sda8`），写满会让图形会话彻底起不来**：lomiri 在 `QtCompositor::start` 后要起 Xwayland，
需要写 `/tmp/.X*-lock`，磁盘满 → `Mir fatal error: Cannot create X11 lockfile!` → `lomiri-full-greeter.service`
ABRT → `ubuntu-touch-session-unencrypted.target` 依赖失败 → lightdm 回退到 greeter（表现为「每次开机都停在时钟/锁屏界面」，
`loginctl list-sessions` 里没有 phablet 会话）。

- 已固化：`/etc/systemd/journald.conf` 里 `SystemMaxUse=64M` + `SystemKeepFree=256M`（备份 `/root/journald.conf.bak-20261210`）。
  改前 journald 默认吃 10%（≈480M）把根盘占满。
- **★ 2026-12-10 14:35 补充：只改 journald.conf 无效**——`/usr/lib/systemd/journald.conf.d/50-ubuntu-touch.conf` 与
  `/etc/systemd/journald.conf.d/lxc-android-config.conf` 都写了 `SystemMaxUse=500M`，按 drop-in 后覆盖先的规则把 64M 顶掉
  （当时 journal 长到 288M）。已新增最高优先级的 `/etc/systemd/journald.conf.d/zz-z20-cap.conf`
  （`SystemMaxUse=64M` + `SystemKeepFree=256M`），`systemd-analyze cat-config systemd/journald.conf` 末尾应为 64M。
  生效后 journal 回落到 56M、根分区可用 267M→498M。
  回滚：`rm /etc/systemd/journald.conf.d/zz-z20-cap.conf && systemctl restart systemd-journald`。
  以后凡调 journald 参数，**必须检查 drop-in 是否还有更高优先级的值**。
- 排查口诀：**先 `df -h /`，再怀疑 Mir/会话配置**。
- 大块占用参考：`/var/lib/lxc` 已涨到 ≈1.8G、`/var/lib/apt` 现 ≈116K（`lists` 已清，`apt update` 会重拉）、journal 上限 64M、`/var/log` ≈58M。
- `/home` 在 userdata（≈99G），往 `/home` 写东西不占根分区。

---

## 0.6 开机时钟（2026-12-10 14:55，RTC 硬件只读）

**事实**：`/sys/class/rtc/rtc0/name` = `qcom,qpnp-rtc`，可读不可写。
写 RTC 用 ioctl `RTC_SET_TIME` 直接返回 `EINVAL`：驱动 `qpnp-rtc.c` 只有在 DT 有
`qcom,qpnp-rtc-write` 时才用 `qpnp_rtc_rw_ops`（含 `.set_time`），本机 DT 没这个属性 → 注册的是
只读 `qpnp_rtc_ro_ops`，无 `.set_time`，内核 `rtc_set_time()` 直接 `-EINVAL`（无 dmesg 报错，别被误导）。
DT 在 dtbo/boot dtb 里，**不动**（红线）。`hwclock` 也没有安装。

**间接后果**：开机内核按 RTC=1970 起算，`systemd-timesyncd` 要等到联网 NTP 才纠正（本机实测开机 ~30s 后），
离线开机时间就一直是 1970。`SaveIntervalSec` 实测无效（clock 文件 0 字节）。

**软件兜底（已实现）**：
- `/usr/local/sbin/z20-clock-save`：把当前 epoch 写 `/var/lib/z20/last-clock`（tmp+mv）
- `/usr/local/sbin/z20-clock-restore`：`sysinit.target` 阶段（`After=local-fs.target`、`Before=systemd-timesyncd.service`）
  读该文件，仅当"当前时间 < 保存时间"时 `date -s @saved`（**只前进不回退**）
- `z20-clock-save.timer`：`OnCalendar=*:0/10` 每 10 分钟刷新保存值
- 实测：把保存值设为 now+120 → restore 后 `date` 正好 +120s；40s 后 timesyncd 又把时钟拉回正确（无累积偏差）
- **冷启动验收（2026-12-10 14:55，一次）**：重启后 `z20-clock-restore.service` = `active (exited)`，其激活时刻即保存值
  14:51:53（说明时钟已被抬到上次保存值），随后 timesyncd 校正到实际 14:56；`journalctl --list-boots` 当前 boot 起点
  不再出现 1970；`systemctl --failed` = **0 个**、journal 56M、根盘 500M 可用、会话 `c1 active`、lomiri 在跑。

**回滚**：
```bash
systemctl disable --now z20-clock-restore.service z20-clock-save.timer
rm -f /etc/systemd/system/z20-clock-restore.service /etc/systemd/system/z20-clock-save.{service,timer} \
      /usr/local/sbin/z20-clock-restore /usr/local/sbin/z20-clock-save /var/lib/z20/last-clock
systemctl daemon-reload
```
**注意**：`timedatectl` 的 `RTC time` 一行仍会显示 1970，这是硬件真实值，不代表修复失败；要看 `Local time`。

---

## 0.7 录音全零修复（2026-12-10 15:05，仅输入路由）

**现象**：`parecord --device=source.primary_input` 录 4s，255360 样本全为 `MAXABS=0`；
容器 logcat：`usecase(31: fm-virtual-record)`、`snd_device(219: capture-fm)`、`pcm_prepare returned -1`。

**根因**：PA 的 `source.primary_input` 端口 = `mixPort name="primary input"` 的 route sources。
`/vendor/etc/audio/audio_policy_configuration.xml` 里该 route 原为
`Wired Headset Mic,BT SCO Headset Mic,FM Tuner,USB Device In,USB Headset In,Telephony Rx` —— **没有 Built-In Mic**
（内置麦只出现在 `voip_tx`/`record_24`/`mmap_no_irq_in` 的 route）。于是端口表里没有 `input-builtin_mic`，
PA 按优先级 200 默认选 `input-fm_tuner`，HAL 走 FM 虚拟录音路径，采不到声音。

**方案（单一改动，仅输入路由；不动 mixer_paths、PA 模块、输出路由、voice_rx/voice_tx）**：
- 备份 `/vendor/etc/audio/audio_policy_configuration.xml` → `/home/phablet/audio_policy_configuration.xml.bak-z20record`
  （原始 md5 `9724fddf55fbb1cafe4e2f0c35f6fad1`，补丁后 `97b241c770a8d9d5e8f8aec5fb995a0e`）
- `mount -o remount,rw /vendor` 后把 `sink="primary input"` 的 sources 改为
  `Built-In Mic,Built-In Back Mic,Wired Headset Mic,BT SCO Headset Mic,FM Tuner,USB Device In,USB Headset In,Telephony Rx`，
  再 `sync` + `mount -o remount,ro /vendor`
- 重启 PA（不重启 lightdm）：`su phablet -c 'XDG_RUNTIME_DIR=/run/user/32011 systemctl --user restart pulseaudio.service'`

**验证（2026-12-10 15:05）**：端口出现 `input-builtin_mic`/`input-back_mic`（priority 200, available），
Active Port 自动为 `input-builtin_mic`；静音环境 6s `MAXABS=204`（底噪>0）；边播 1kHz 音边录 4s
`MAXABS=15418`；logcat 为 `usecase(23: audio-record)` + `enable_snd_device(130: handset-mic)` +
`Apply path: handset-mic` + `Apply path: audio-record`，不再有 `capture-fm`/`pcm_prepare -1`；
同次播放 `usecase(1: low-latency-playback)` 正常。

**回滚**：
```bash
mount -o remount,rw /vendor
cp /home/phablet/audio_policy_configuration.xml.bak-z20record /vendor/etc/audio/audio_policy_configuration.xml
sync; mount -o remount,ro /vendor
su phablet -c 'XDG_RUNTIME_DIR=/run/user/32011 systemctl --user restart pulseaudio.service'
```
**注意**：`audio_policy_configuration.xml` 与 `mixer_paths_tavil.xml` 是两个层面——前者决定 PA 暴露哪些端口、
后者决定 HAL 实际打开哪条 codec 通路。排障时先看端口/route，再看 mixer。

---

## 0.8 屏幕亮度链路（2026-12-10 修复，含自动亮度）

**链路**：Lomiri QML → ayatana-indicator-power → repowerd `setUserBrightness(int 0-255)`
→ `/sys/class/backlight/panel0-backlight/brightness`（repowerd 按 max=4080 缩放）。

**关键事实**：
- `/sys/class/backlight` 被 `ut-backlight-fix.service` 用 tmpfs（`ut-nobacklight`）整目录遮蔽，
  真实节点 bind 到 `/run/nubia/backlight/panel0|panel1` 供 nubia 脚本使用。
- **若 tmpfs 里没有 `panel0-backlight` 入口，repowerd 找不到背光节点 → 亮度滑块彻底失效**
  （`setUserBrightness` 返回成功但不写值，`/run/nubia/backlight/panel0/brightness` 保持不变）。
  修复：tmpfs 内 `ln -sfn /run/nubia/backlight/panel0 /sys/class/backlight/panel0-backlight`
  （只放主屏一个，panel1/WLED 仍对 repowerd 隐藏）。
- 自动亮度：repowerd 的 `AndroidAutobrightnessAlgorithm` 依赖
  `/usr/share/repowerd/device-configs/config-default.xml` 的 `config_autoBrightnessLevels` 与
  `config_autoBrightnessLcdBacklightValues`；两者为空时 `userAutobrightnessEnable` 无效（日志
  "Autobrightness not supported - Missing values"）。已补 9 levels / 10 values 并把
  `config_automatic_brightness_available` 置 true；sensorfwd 的 `alssensor`/`hidlalsadaptor` 本机可用。
- 面板被 repowerd 熄灭时 `dpms=Off`、brightness=0 属正常；此时写背光会报 I/O error，先按电源键点亮再测。
- `z20-brightness-check.service` 开机自检：symlink 缺失则重建；活动面板 dpms=On 且 brightness=0 时写 736。
- **自动亮度不会跨 repowerd 重启保持**：`com.lomiri.touch.system auto-brightness` 只是 UI 侧 gsettings，
  系统重启后必须重新执行 `userAutobrightnessEnable true`，否则光感无订阅（`/sys/class/light/light/enable=0`，
  `/dev/input/event3` 无事件），表现为「开关是开的但亮度不随光变」。
  `z20-brightness-check` 第 4 步已按 gsettings 自动同步；单独重启 repowerd 后也要
  `systemctl restart z20-brightness-check`（或手动调一次 D-Bus）才能恢复。

**脚本副本**（重刷后可直接 scp 回去）：权威版本在
`ubuntu-touch-port/z20-device-scripts/usr/local/sbin/`（`nubia-screen-apply`、`nubia-panel-guard`、
`nubia-screen-sync`、`z20-brightness-check`、`z20-screen-mode-boot`），2026-12-12 已与设备逐字节核对一致。
注意 `nubia-screen-apply` / `nubia-panel-guard` 必须带 `/run/nubia/backlight` 优先的回退逻辑
（`/sys/class/backlight` 被 `ut-backlight-fix` 遮蔽、panel1 节点不可见，写旧路径会导致背屏不亮）。
`ubuntu-touch-port/patches/nubia-screen-switch/` 是历史草稿目录；其中带 nubiaMode 逻辑的
`ShellScreen.qml` 已移入 `legacy/` 且从未部署（当前架构靠 qtmir 补丁单屏化），
**禁止用它覆盖 `/usr/share/lomiri/ShellScreen.qml`**（设备上为原版）。

**切换过渡（2026-12-12 优化，勿回退）**：`nubia-screen-apply`（md5 `bd43e26d…`）在切换时
① 先用 `pkill -TERM/-KILL 'lomiri --mode=full-greeter'` 结束旧会话——否则旧 shell 释放显示要 ~42 s，
新会话一直等，正面切换实测曾达 58.6 s；② 后台每 40 ms 把两块面板背光压 0，覆盖整个
`systemctl restart lightdm` 阻塞期与首帧窗口（主进程阻塞时无法自己压制）；③ 等目标输出 enabled 后
再等首帧（front 6 s / back 4 s）才点亮，避免「亮黑屏/启动动画闪一下」；
④ 结束后 `reset-failed 'session-*.scope'` 清掉旧会话的 failed 噪音；
⑤ 切换前记录运行中的 click/deb 应用（排除切换 App 与 `NoDisplay=true` 的系统组件），点亮后自动
`lomiri-app-launch` 重新拉起（click appid 格式 `pkg_app_ver`，`current` 软链先解析成版本号）。
这是会话重启下的折中：**原窗口和状态无法保留**，只能做到「应用自动回来」。
实测 front 12–17 s、back 12 s，全程稳定黑屏、无中间闪烁；切换 App 文案已改为「屏幕将短暂熄灭」。
注意 `--lights-only` 路径不杀 shell、不重启会话。

**排查口诀**：先看 `cat /run/nubia/backlight/panel0/brightness` 与 `card0-DSI-1/dpms`，
再看 `/sys/class/backlight/` 是否有 `panel0-backlight`，最后才怀疑 repowerd/QML。

---

## 0.9 click 应用安装约束（2026-12-10 事故固化，必读）

**事故**：recorder click 包在 `/tmp` 构建安装，重启后 `/tmp` 清空 → click 注册丢失但
`/usr/share/applications/*.desktop` 残留（"有图标、`click list` 里没有"）→ **所有 click 应用**
（计算器/设置/拨号器）点开后进程正常、QML 已加载，但 qtmir 不创建窗口，应用侧报
`mir_buffer_release: use of MirBuffer when mir_buffer_is_valid() is false`。

- **铁律**：click 包只能在持久路径（`/home`、`/opt`）构建后 `click install`，**禁止从 `/tmp` 安装**。
- **判据**：`click list` 与 `/usr/share/applications/*.desktop` 必须一致；发现"有图标无包"立即清理：
  `rm -f /usr/share/applications/<pkg>*.desktop; rm -rf /opt/click.ubuntu.com/<pkg>*`，再重启。
- **排查顺序**：应用打不开先查这一条，**不要先怀疑 qtmir 库或显示配置**（2026-12-10 已因此误判多轮）。
- **黑屏判据**：`mirscreencast` 抓帧在 lomiri 侧常得到空 buffer，**不能作为黑屏判据**；
  只能靠用户看屏 + `onWindowAdded` / `mir_buffer_is_valid` 日志。
- **禁止改 `rild.service` 的 ExecStart**：`wait-and-detect-rild` 负责生成 `/run/ril_ofono_env`
  （`OFONO_RIL_DEVICE` / `OFONO_RIL_NUM_SIM_SLOTS` / `OFONO_RIL_LEGACY_CAP_SWITCH`），
  改成 `/bin/true` 会让 `ofono` 开机 failed、电话「无网络」（2026-12-10 19:39 已踩并回滚）。
- **`EnvironmentFile` 是累加列表**：drop-in 里加 `EnvironmentFile=-/x` 只是追加可选项，
  无法覆盖 `lxc-android-config.conf` 里的必选项；必选项缺失仍会导致 `ofono` 启动失败。
- 电话相关改动后必须验证：`systemctl is-active ofono` = active 且
  `NetworkRegistration Status = registered`。

## 0.10 屏幕显示「外接显示器」界面（2026-12-10 固化，必读）

**现象**：重启或会话重启后，屏幕显示
`Your device is now connected to an external display. Use this screen as a touch pad to interact with the pointer.`
（外接显示器触摸板提示），而不是锁屏/桌面。

**根因**：qtmir 单屏补丁的 `applyNubiaScreenConfiguration` 调用点在
**createScreensController（会话启动时执行一次）**。若该时机未触发（会话启动时序异常、
上次会话非正常退出等），补丁不执行 → Mir 把 DSI-1/DSI-2 都当外接屏 → Lomiri 进外接显示器模式。

**判据（唯一可靠，先看日志再动手）**：
```bash
journalctl -b -o cat | grep -i nubia
```
正常必须出现：
```
Nubia screen mode: "front" front panel: 1 back panel: 2
Nubia output 1 type 7 used true width 1080 scale 2.625
Nubia output 2 type 10 used false width 720 scale 1
Nubia display configuration applied at session start
```
**完全没有 Nubia 输出 → 补丁未执行，不是库损坏。**

**修复（只需一条）**：
```bash
systemctl restart lightdm    # 等约 40 秒后复查上面的日志
```

**红线约束**：
- **禁止**把此现象误判为 qtmir 库损坏而替换库（2026-12-10 曾因此反复换库、误判多轮）。
- 正常库 md5 = `7224dbbb1a739a41dd578065c00d539d`（含 nubia 补丁），
  备份 `/root/libqt5mir1server.so.1.bak-20261210-preidem`。
- `nubia-screen-sync.service` 必须保持 **enabled**。
- 前置检查：`/sys/class/drm/card0-DSI-1/status` 与 `card0-DSI-2/status` 都应为 `connected`。

## 0.11 电话应用卡「正在初始化」标准修复（2026-12-10 固化，必读）

**现象**：电话应用能打开，但一直显示「正在初始化」、无法拨号。

**根因**：`telepathy-mission-control` 早于 ofono 连接管理器启动，账户被判「no manager」。

**修复（唯一，历史已验证两次）**：
```bash
systemctl restart lightdm
```

**禁止事项（2026-12-10 曾因此绕远路）**：
- 不要 `pkill telepathy-ofono` / 重启 `mission-control` / 重启 `pulseaudio`（会搅乱音频栈，见 §0.4）。
- **不要删除 `ril_1` 账户**：第二卡槽账户无卡时也正常存在，不是故障。
- **`ConnectionStatus=0` 是正常表现**（电话走 `lomiri-telephony-service` 直连 ofono），
  不得作为判断依据，更不要据此重启 telephony 服务。
- 不要为此改 `rild.service` 或 `ofono` 的任何 drop-in（见 §0.9）。

**验证**：restart lightdm 后重新打开电话，应进入拨号键盘（信号正常）。

**适用范围扩展（2026-12-10 20:20，已实测）**：任何导致 `ofono` 重启的改动（应用补丁、改配置等）之后，
会话侧电话应用仍绑在旧 ofono 实例/旧合成器上（可表现为拨号、接听无响应，日志见 "nonexistent window"），
**同样执行 `systemctl restart lightdm`** 再验电话；不要零碎重启 telephony/PA。

## 0.12 运营商名称中文化（2026-12-10 用户批准方案 A：LD_PRELOAD 微补丁）

**目标**：所有界面与 D-Bus 查询中运营商显示国内名称：
`CMCC`/`CHINA MOBILE`→中国移动；`CU`/`CUCC`/`CHINA UNICOM`/`CHN-UNICOM`→中国联通；
`CT`/`CTCC`/`CHINA TELECOM`/`CHN-CT`→中国电信。

**为什么不重编 ofono**：本机 `ofono-sailfish` 是 UBports sailfish 分支（1.29+git12，含 binder 插件等
私有补丁），精确源码与构建参数不可复现；替换 ofonod 有改坏电话（红线）的风险，故采用方案 A。

**实现（只改名称字符串，不改 ofonod 本体/rild/现有 drop-in）**：
- `/usr/local/lib/libz20-operator-name.so`：钩住 libdbus 的 `dbus_message_iter_append_basic`，
  当 ofono 追加的字符串命中映射表时替换为中文名。
  源码：`ubuntu-touch-port/z20-device-scripts/src/z20-operator-name.c`（VM ut24 原生 aarch64 编译，`-O2 -s`）
- 新增独立 drop-in `/etc/systemd/system/ofono.service.d/zz-z20-operator-name.conf`：
  ```ini
  [Service]
  Environment=LD_PRELOAD=/usr/local/lib/libz20-operator-name.so
  ```
  纯追加环境变量，不触碰 `lxc-android-config.conf`（`/run/ril_ofono_env`）与 `z20-binder.conf`（ExecStart）。

**验证**：
- `systemctl is-active ofono` = active；`NetworkRegistration Status = registered`
- `dbus-send --system --print-reply --dest=org.ofono /ril_0 org.ofono.NetworkRegistration.GetProperties` → `Name` = 中国移动
- `SimManager.ServiceProviderName` = 中国移动；电话应用可打开可拨号（若卡「正在初始化」按 §0.11 处理）

**部署记录（2026-12-10 20:16，已验收）**：
- 设备文件：`/usr/local/lib/libz20-operator-name.so`（md5 `5f366dacaa5755b2b35d3f9788930b30`，
  sha256 `563bfa79e96ad1b7282989884f7d686ae91ad900cb6e2ffdb9f7ed5eae8ba229`）+ 上述 drop-in；
  文件均在 rootfs（`/etc`、`/usr/local/lib`），重启自动生效，无需其他开机脚本
- 已确认：`Name`=中国移动、`GetOperators` 列表=中国移动、`ServiceProviderName`=中国移动、`Status=registered`
- 部署后按 §0.11 执行过一次 `systemctl restart lightdm`（重绑会话侧电话栈），用户确认**拨号/接听均恢复正常**
- 仓库留档：源码/so/drop-in 同步在 `ubuntu-touch-port/z20-device-scripts/{src,usr/local/lib,etc/systemd/system/ofono.service.d}/`

**回滚**：
```bash
rm /etc/systemd/system/ofono.service.d/zz-z20-operator-name.conf
systemctl daemon-reload && systemctl restart ofono
# 彻底清理（可选）：rm /usr/local/lib/libz20-operator-name.so
```

**禁止**：为改名重编/替换 ofonod；改 rild.service 或 ofono 现有 drop-in（见 §0.9/§0.11）。

## 0.13 电源键锁屏（2026-12-10 修复并真机验收）

**现象**：按电源键只熄屏/亮屏，亮屏后仍是桌面，无锁屏界面。

**链路（已逐段实测）**：
1. 电源键 → repowerd 熄屏并发出 `com.canonical.Unity.Screen.DisplayPowerStateChange(0/1, 2)`（系统总线）
2. Lomiri `Powerd` QML 插件（`plugins/Powerd`，`SM_BUSNAME=systemBus`）收到后 `status=Off`
3. `/usr/share/lomiri/Shell.qml` 的 `powerConnection.onStatusChanged`（`Powerd.status === Powerd.Off`）
   → `DBusLomiriSessionService.PromptLock()`
4. `PromptLock()` 内先判 **`CanLock()`**：`UserName()` 在 `nopasswdlogin` 组则直接返回 false（不发 `LockRequested`）
5. `LockRequested` → `/usr/share/lomiri/Greeter/Greeter.qml` 的 `onLockRequested` → `root.forceShow()`
   → **会话内 greeter 锁屏**（不是 lightdm 独立 greeter 会话，无黑屏问题）

**根因**：phablet 历史上（2026-12-07 为免密码登录）被加入 `nopasswdlogin` 组；
`DBusLomiriSessionService::CanLock()` 对 `nopasswdlogin` 组成员恒返回 false → `PromptLock()` 静默无动作。

**取证**：
- `gdbus call --session --dest com.lomiri.Shell --object-path /com/lomiri/Shell/Session --method com.lomiri.Shell.Session.CanLock` → 修前 `(false,)`，修后 `(true,)`
- 用 uinput 注入短按电源键（`tools/z20-powerkey-test.py`）：修前只 `dpms=Off`，无任何锁屏信号；修后会话总线出现
  `member=LockRequested`（path `/com/lomiri/Shell/Session`），屏幕出现锁屏，用户用 6 位 PIN/指纹解锁成功
- 两轮锁屏/解锁复测均正常；第 1 轮解锁后曾出现一次 shell 主线程阻塞（用户反馈卡住，`com.lomiri.Shell` D-Bus 无响应，
  日志无崩溃/`mir_buffer_is_valid`），疑似指纹多次失败+PIN 混合认证路径的旧问题，`systemctl restart lightdm` 即恢复；
  第 2 轮同路径复测无复现。若再次遇到，按此恢复即可。

**修复（唯一改动，持久化在 rootfs `/etc/group`）**：
```bash
gpasswd -d phablet nopasswdlogin
```
- 不动 qtmir / repowerd / greeter / lightdm / 指纹相关服务
- 开机自动登录不受影响：`/etc/pam.d/lightdm-autologin` 是 `pam_permit.so`，不检查该组
- 解锁走 `/etc/pam.d/lightdm` → `common-auth`（`pam_extrausers/pam_unix nullok`），用原 6 位 PIN 或指纹
- 备份：`/root/group.bak-20261210-nopasswdlogin`

**回滚**：
```bash
gpasswd -a phablet nopasswdlogin   # 立即恢复旧行为（无需重启；CanLock 每次 getgrnam 实时判断）
```

**禁止**：
- 不要用 `dm-tool lock` / `loginctl lock-session` 验证锁屏：本机 lightdm 独立 greeter 会话黑屏（旧结论，见 `devlog/2026-12-10.md` 07:2x）。
- 不要把 phablet 重新加回 `nopasswdlogin`（会再次导致电源键无法锁屏）。
- 调 `SecurityPrivacy`（PIN 长度等）时注意 `EnableFingerprintIdentification=true`，改登录凭据前先确认用户知道 PIN。

## 0.14 自带笔记（notes.ubports）打开闪退（2026-12-12 修复并验证）

**现象**：桌面打开「笔记」立即闪退；`journalctl` 显示 `status=11/SEGV`，没有任何 QML 报错。

**根因**：包内私有插件
`/usr/share/click/preinstalled/notes.ubports/1.0.2/lib/aarch64-linux-gnu/Evernote/libevernoteplugin.so`
是 20.04（GCC 9.4）产物，在 24.04 glibc 2.39 的 AArch64 **PLT 懒绑定**下，所有
`JUMP_SLOT` GOT 项被写成非法地址 `0x500014fad8201474`；插件静态初始化第一次调用
`__cxa_atexit@plt` 即跳到未映射地址崩溃。与 Qt、显示平台、AppArmor/SELinux 均无关
（`QT_QPA_PLATFORM=offscreen` 同样崩；`ctypes.CDLL(RTLD_NOW)` 正常、`RTLD_LAZY` 必崩）。

**修复（仅影响该应用）**：在 click 包 Exec 首跳
`/usr/share/click/preinstalled/notes.ubports/1.0.2/lomiri-notes-app-migrate.py` 的
`os.execvp` 前注入：

```python
os.environ["LD_BIND_NOW"] = "1"
```

**验证**：`offscreen` 与 `ubuntumirclient` 两种平台、走 `.desktop` 同款 Exec 链均完整启动
（NotesStore 加载 / NotesPage 渲染 / PushClient 初始化），无 SEGV。详见 `devlog/2026-12-12.md`。

**注意**：
- 未采用 `systemctl --user set-environment LD_BIND_NOW=1` 的全局方案（会影响所有 click 应用），
  只给笔记单应用注入。
- click 包升级/重装会覆盖 `lomiri-notes-app-migrate.py`，升级后需重打本补丁。
- 同一插件也被 `push-helper` 与 Evernote 账户插件加载；若后续出现推送/添加 Evernote 账户崩溃，
  优先怀疑同一根因，按相同思路对该入口注入 `LD_BIND_NOW=1`。

## 0.15 系统音量 0 仍出声（2026-12-13 修复并真机验证）

**现象**：系统音量调到 0，音乐播放器仍满音量出声。

**根因**：msmnile QCOM Audio HAL 对 PCM 输出的 `out_set_volume` 只打印/返回 0，
不写任何 mixer 控件（`RX* Digital Volume` 恒 84=0dB）。`droid-sink` 的硬件音量 probe
只看返回值，误判支持 → PA 走 `Using hardware volume control`，音量只改内部状态，
输出始终 0dB，音量 0 无效。

**修复**：`/etc/systemd/user/pulseaudio.service.d/z20-voice.conf` 改为
`Environment="PULSE_MODULES_DROID_EXTRA_CARD_ARGS=realcall=true hw_volume=false"`，
重启 PA 后日志出现 `Forcing software volume control with sink.primary_output`，
sink Flags 变为 `HARDWARE DECIBEL_VOLUME LATENCY`（无 `HW_VOLUME_CTRL`）。

**验证**：播放铃声中录 `sink.primary_output.monitor` 3s，音量 100% → `MAXABS=32768`，
音量 0% → `MAXABS=0`（完全静音）。

**注意**：
- 不要再把 `hw_volume=false` 去掉，否则回到「音量 0 仍出声」。
- 改后系统音量是 PA 软件音量；蓝牙 A2DP 走独立 bluez sink，通话不走 PA，均不受影响。
- PA 重启会断开正在播放应用的音频连接，重开应用即可。
- 回滚：恢复 `/root/z20-voice.conf.bak-z20vol` 后重启 PA。

## 1. 目标与定位

- 目标机型：**nubia Z20 / NX627J**，非主力机，允许反复实验。
- 目标：在 UBports 的 **standalone kernel** 流程下产出可启动的 `halium-boot.img` + rootfs 包。
- 明确接受的不完美：副屏（5.1"）大概率不亮、相机/双指纹功能受限、无 OTA、无官方 Installer 支持。

---

## 2. 已确认事实（勿重复探测）

### 2.1 设备

| 项          | 值                                                    |
| ---------- | ---------------------------------------------------- |
| 型号 / 代号    | NX627J / nx627j                                      |
| 品牌         | nubia（中兴）                                            |
| SoC        | 骁龙 855 Plus（SM8150）                                  |
| 系统         | Android 11，安全补丁 2022-02                              |
| 内存 / 存储    | 8 GB / 128 GB                                        |
| 内核         | 4.14.180-perf（下游高通）                                  |
| Bootloader | **已解锁**（`verifiedbootstate=orange`、`flash.locked=0`） |
| adb serial | `ABCDEF01`                                           |
| root       | **无**（user build，`adb root` 不可用）                     |
| 屏幕         | `DSI-1` + `DSI-2`（双屏）                                |

### 2.2 分区（`fastboot getvar` 实测）

静态分区、A-only、无 `super`：

| 分区     | 大小                                |
| ------ | --------------------------------- |
| boot   | 96 MiB（`0x6000000` = 100663296 B） |
| dtbo   | 24 MiB                            |
| vendor | 960 MiB                           |
| system | 5 GiB（`0x140000000`）              |

### 2.3 原厂 boot.img 结构（已解析，结论重要）

来源：`exTHmUI-bak/device-nx627j` 分支 `android-9.0` 的 `boot.img`（100663296 B，等于 boot 分区大小，是真实分区 dump）。

- header **v1**，`dtb_size = 0`、`recovery_dtbo_size = 0` → **没有独立 dtb 段**
- 内核 blob = 未压缩 `Image`（37179424 B）+ **尾部追加的 SoC 级 dtb 表**（3814349 B）
  - dtb 表含 8 个 sm8150/sa8155 变体（按 `qcom,msm-id` 区分）+ 1 个 173 B 结尾项
  - 这些是 **SoC 级** dtb，不是努比亚板级 dtb
- 板级 overlay 在 **dtbo 分区**，由 bootloader 自行叠加
- 因此：**不需要内核里有板级 .dts，也不需要往内核里塞板级 dtb**

> ⚠️ **以上是 Android 9 的布局，不能当 Android 11 的依据（已被 EDL 实测推翻）**。  
> 真机现状见下一节，`deviceinfo` 已按真机改写。

### 2.4 真机 Android 11 boot 布局（EDL 实测，权威）

来源：`backup/images/lun4/boot.bin`（EDL 从本机直接 dump，96 MiB）：

| 字段             | 值                                                   |
| -------------- | --------------------------------------------------- |
| header_version | **2**（不是 v1）                                        |
| kernel         | 37,285,904 B，addr `0x8000`                          |
| ramdisk        | **9,504,193 B**（Android 9 那份是 0，此前判断"无 ramdisk"是错的） |
| second         | 0，addr `0x0`                                        |
| tags_addr      | `0x100`，page 4096                                   |
| recovery_dtbo  | 3,610,035 B @ 46,800,896                            |
| **dtb 段**      | **4,208,970 B，16 个 FDT 条目**，dtb_addr `0x1f00000`    |
| os_version     | `0x16000162`（= 11.0.0 / 2022-02，与 deviceinfo 生成值一致） |

- 真机 dtb 已抽出：`firmware/nx627j-dtb-a11.bin`（4.2 MB，16 条），并放到 `build-tools/` 供 mkbootimg 使用
- 真机 `recovery_dtbo` 也抽出：`firmware/nx627j-recovery-dtbo-a11.bin`
- **dtbo 分区实测 24 MiB**：`backup/images/lun4/dtbo.bin`（25,165,824 B）。  
  早期从 shaw99 / mxy218 拿到的 3.6 MB "prebuilt dtbo" 既不是本机 dtbo 分区，  
  md5 也和真机 recovery_dtbo 不同 —— 那批文件不可用。
- 结论：`deviceinfo` 用 **header v2 + `deviceinfo_bootimg_prebuilt_dtb="nx627j-dtb-a11.bin"`**，  
  内核用未压缩 `Image`，dtb 由 mkbootimg 写入独立段（不再往内核尾部追加）

### 2.5 ★★★ 启动架构（2026-12-03 20:10 二次修正 —— boot ramdisk 确实【不】执行，回到 system-as-root）

> ⚠️ **2026-12-03 20:10 最终定论（三代探针实测）**：本节 18:25 的「ramdisk 会执行」结论  
> **是错的**，已被 3 代探针的决定性实验推翻。真相：**本机是 system-as-root，  
> boot 分区的 ramdisk 从头到尾不执行**，系统从 `system` 分区根的 `/init` 启动。  
> 下面 18:25 那段保留作过程记录，**不要引用其结论**。新证据见 §2.6。

### 2.6 ⚠️【2026-12-03 20:20 已降级为「存疑/大概率错误」，勿再据此决策】boot ramdisk 不执行（三代探针）

> ⚠️ **本节结论已被本轮（20:20）推翻，降级为存疑**。  
> 三代探针判据有致命漏洞（探针设备节点 `/nd/sda3` 早期不存在、`reboot()` 需  
> `cap_sys_boot`，两条都能静默失败），"照常进 Android" 无法唯一推出「ramdisk 不执行」。  
> 且此结论与 **内核默认行为**（cmdline 无 `skip_initramfs`/`root=` → 内核必然执行 ramdisk `/init`）  
> 及 **Halium 官方机制**（docs.halium.org/Distribution.html：initrd 必须执行并 switch_root）直接冲突。  
> 最新、最完整的启动链分析见 **`ubuntu-touch-port/BOOT-CHAIN.md`**。下方内容保留作过程记录。

**背景**：§7.1 按「ramdisk 会执行」的旧假设做自验证探针 v4，连续 3 代全部失败，  
最终物证反证了该假设本身。

**实验链（每步都先确认 boot 刷写生效、镜像结构正确）**：

| 版本  | 探针形态                                                                                 | 结果                      |
| --- | ------------------------------------------------------------------------------------ | ----------------------- |
| v4  | glibc 静态 ELF `/init`，裸写 cache + 写 misc BCB + `reboot()`                              | 设备正常进 Android，cache 无标记 |
| v5  | **freestanding 纯 syscall ELF**（2192 B，零 libc），排除 glibc 2.39/4.14 兼容问题                | 同上，正常进 Android          |
| v5n | v5 + ramdisk 用 `gzip -n` 重打包（gzip 头 `1f8b0800 00000000 0203` 与原厂逐字节一致），排除 FNAME 解析问题 | 同上，正常进 Android          |

**每个探针都逐项验证过（排除镜像/刷写问题）**：

- boot 刷写生效：EDL 读回确认 ramdisk 段从 9.5 MB 换成 5.4 MB，kernel/cmdline/加载地址  
  与原厂逐字段一致；ramdisk 段文件偏移同为 `0x2391000`；`/init` 在 cpio 中精确名为  
  `init`、0755、是目标 ELF
- misc 先清零 BCB（基线干净），探针若执行写 `bootonce-bootloader` 应使设备自己进 fastboot
- 判据取自 §0.6：设备侧主动、主机侧唯一解释

**决定性反证（debugfs 读原厂 `backup/images/lun0/system.bin`）**：

```
/ (system 分区根) 含：
  /init -> /system/bin/init   (符号链接, selinux label = u:object_r:init_exec:s0)
  /debug_ramdisk/  (存在,空)
```

→ system 分区自带可执行的 `/init`（init_exec label），这是 **Android 10+ system-as-root  
的标准布局**。bootloader 直接挂载 system 为根并执行其 `/init`，**boot ramdisk 被忽略**。

**为什么 §2.5 的 18:25「推翻」是错的**：

- 18:25 的证据「根是 `dm-0/vroot`，只能由 ramdisk 第一段 init 建立」——**推论不成立**。  
  system-as-root 下 dm-0 可由 ABL bootloader 建立，或由 system 根 `/init` 在第一阶段自己  
  建立（`init` 先 `OnEarlyInit` 再 `MountFstab`，vroot 就是它起的），无需 boot ramdisk。
- `/proc/1/cmdline = /system/bin/init second_stage` 也与 system-as-root 完全兼容  
  （system 的 `/init` 自己 fork 出 second_stage）。
- 三代探针 + debugfs 物证的证据等级远高于 mountinfo 的间接推断。

**对移植的含义（方向性修正，见 §7）**：

- ❌ **Halium initramfs / boot ramdisk 路线本机不通**，不要再往 boot ramdisk 放 init/探针
- ✅ **必须走 system-as-root**：UT rootfs 放进 `system` 分区，根目录放可执行的 `/init`  
  （或链接到 systemd/UT 的 init），由 bootloader 直接启动
- ⚠️ dm-verity 仍是门槛：`veritymode=enforcing`，需 `--disable-verity --disable-verification
  flash vbmeta`，或让 UT `/init` 自己挂裸 system
- 早期 §6「极简 system 探针被 dm-verity 拦死」的记录现在有了正确解释：不是方向错，是  
  **没先关 verity**。关 verity 后 system-as-root 路线应可走通。

---

### 2.5 ★★★ 启动架构（2026-12-03 18:25 修正 —— 本节的旧结论是错的，已再被 §2.6 推翻）

> **旧结论（已作废）**：「本机完全忽略 boot ramdisk，是纯 system-as-root，UT rootfs 必须在  
> system 分区自己启动」。该结论在 2026-12-03 18:20 被实测推翻，原因见下「旧结论为什么错」。

**正确结论：本机走的是标准 Android 10+ system-as-root（SAR type-2）流程，boot 分区里的  
ramdisk 是真正被执行的第一段 init。** 也就是 Halium / Ubuntu Touch 的常规路线在本机成立。

实测证据（Android 11 运行态采集，`backup/bootchain/`）：

| 观测                                | 值                                 | 含义                                 |
| --------------------------------- | --------------------------------- | ---------------------------------- |
| `/proc/self/mountinfo` 第一行        | `252:0 / / ro ... ext4 /dev/root` | 根是 **device-mapper 设备**，不是裸分区      |
| `/dev/block/mapper/vroot`         | `-> /dev/block/dm-0`              | 根设备名 = `vroot`（verity root）        |
| `/dev/block/mapper/vendor-verity` | `-> /dev/block/dm-1`              | vendor 也走 dm-verity                |
| `/proc/1/cmdline`                 | `/system/bin/init second_stage`   | PID 1 已是第二阶段 init                  |
| `ro.boot.veritymode`              | `enforcing`                       | 系统分区走 dm-verity                    |
| `ro.boot.verifiedbootstate`       | `orange`                          | bootloader 已解锁，校验失败只告警             |
| `ro.boot.vbmeta.device_state`     | `unlocked`                        | 同上                                 |
| `ro.boot.systemisroot`            | `0`                               | 注意：这是 nubia 私有语义，**不代表不用 ramdisk** |

**dm-0(`vroot`) 只能由 ramdisk 里的第一段 init 建立并挂载**，没有第二种可能 →  
**ramdisk 确实被执行**。这条证据比任何间接行为推断都硬。

#### 旧结论为什么错（三条都得作废，别再引用）

1. 「原厂 ramdisk 的 `/init` 是断链」——**错**。ramdisk 里 `/init -> /system/bin/init`，而  
   `/system/bin/init` 就在 ramdisk 里（1,076,328 B 的真实 ELF，另带 `linker64` 和整套  
   `lib64`）。原厂 ramdisk 是「recovery + 第一段 init」合体，470 个条目。
2. 「hang-test 证明 ramdisk 不执行」——该实验**不可信**。`firmware/out/nx627j-hangtest.img`  
   结构本身合法，但当时对「刷写是否真的生效 / 设备是否真的重启」缺乏可靠判据：  
   设备在 EDL(9008) 状态下 `ioreg` 一样显示 0 个 USB 设备，无法区分「在 EDL」「已关机」  
   「卡住」三种情况，因此当时「25 秒照常进 Android」的观察不能作为反证。
3. 「recovery 也不用 ramdisk」——**错**。本机有独立 `recovery` 分区（`sde32`）和  
   `recovery2`（`sde33`），recovery 用自己的 ramdisk，与 boot ramdisk 无关，不能据此推断。

#### 正确的分区/设备映射（Android 运行态实测，权威）

| 分区       | 设备节点               |   | 分区        | 设备节点               |
| -------- | ------------------ | - | --------- | ------------------ |
| boot     | `/dev/block/sde11` |   | system    | `/dev/block/sda8`  |
| dtbo     | `/dev/block/sde17` |   | vm-system | `/dev/block/sda9`  |
| vbmeta   | `/dev/block/sde16` |   | vendor    | `/dev/block/sda12` |
| recovery | `/dev/block/sde32` |   | userdata  | `/dev/block/sda13` |
| misc     | `/dev/block/sda3`  |   | cache     | `/dev/block/sda7`  |

- `sd` 主设备号 8：`sda7`=8:7、`sda8`=8:8、`sda3`=8:3；`sde11`=8:75（`sde` 起点 8:64）
- 内核 `4.14.180-perf+`（nubia 自编，clang 10.0.6），`dtb_idx=11` `dtbo_idx=19`
- boot.img 自带 cmdline 里**没有 `root=`**（333 B，与 `firmware/stock-cmdline.txt` 逐字节相同）  
  → `root=` 由 ABL 追加，指向 system，再由第一段 init 换成 `dm-0(vroot)`

#### 对移植的含义

- ✅ **Halium initramfs 路线成立**，无需让 UT rootfs 自己当 system-as-root
- ⚠️ **dm-verity 是硬门槛**：`veritymode=enforcing`，根是 `vroot`。把我们自己做的 system  
  镜像塞进去时，vbmeta 里的 hashtree 描述符对不上 → 第一段 init 挂载失败 → 重启循环  
  → 需要 `fastboot --disable-verity --disable-verification flash vbmeta` 或让 initramfs 自己挂裸分区
- 内核无 console（`CONFIG_VT` / GENI 串口都没开）→ **唯一日志出口仍是「写分区再用 EDL 读回」**

---

## 3. 死路清单（DO NOT RETRY）

已实测失败，重试只会浪费时间。括号内是失败原因。

### 3.1 网络 / 下载

| 方法                                      | 结论                                                                           |
| --------------------------------------- | ---------------------------------------------------------------------------- |
| 努比亚官方固件 `romdownload.nubia.com`         | 域名 **NXDOMAIN**（已停用）。`firmware/NX627J-update-V3.21.zip` 只有 108 B，是失败响应，不是有效包 |
| `ui.nubia.cn` 固件页                       | 不可达                                                                          |
| Google Drive / AndroidFileHost          | 被当前网络代理拦截                                                                    |
| `android.googlesource.com` 直连           | 返回 502（代理拦截）。**改用清华 AOSP 镜像 + git insteadOf 重写（已配好，见 §4）**                   |
| 各类第三方固件站（romgz / romzj / filehosting 等） | 只有网盘链接或无直链，无可直取的 V3.21 包                                                     |

### 3.2 环境

| 方法                           | 结论                                                                                                |
| ---------------------------- | ------------------------------------------------------------------------------------------------- |
| `brew install lima`          | Homebrew 解包沙箱被系统拒绝；`HOMEBREW_NO_SANDBOX=1`、`--build-from-source`、无沙箱执行均失败。**改用官方二进制解压到 `tools/`** |
| Ubuntu 22.04 虚拟机             | 预编译 clang（Azkali arm64 包）要求 **GLIBC ≥ 2.36**，22.04 只有 2.35，无法运行。**用 24.04（glibc 2.39）**           |
| arm64 主机跑 x86_64 AOSP 工具链    | 不再需要。当前流程工具链对 arm64 宿主有原生支持                                                                       |
| AOSP / Halium 全树 `repo sync` | **不需要**（standalone kernel 流程只要内核源码 + deviceinfo）。曾同步 4.6 GB 后删除，不要重来                              |

### 3.3 内核编译

| 方法                                             | 结论                                                                              |
| ---------------------------------------------- | ------------------------------------------------------------------------------- |
| 源码放在 `/mnt/ut-port`（macOS 共享目录）                | **必失败**。APFS 大小写不敏感，`xt_TCPMSS.c` 与 `xt_tcpmss.c` 合并丢失。**必须放虚拟机原生磁盘**           |
| `halium.config` 用 `# CONFIG_X is not set` 注释写法 | `merge_config.sh` 不认注释形式，配置不生效。**必须写 `CONFIG_X=n`**                             |
| 只改 `$HOME/kernel-nx627j`                       | 构建实际用的是 `$HOME/utwork/downloads/kernel-nx627j` 副本。**必须同步到构建副本，或直接改 defconfig**  |
| GNU ld 链接内核                                    | `___ksymtab` 绝对重定位报错。**必须 `export LD=ld.lld`**                                  |
| `CONFIG_MODVERSIONS=y`                         | 生成 `__crc_*` 绝对符号，lld/bfd 均报 relocation 错误。**必须关闭**                             |
| `CONFIG_DEBUG_INFO=y`                          | clang-11（arm64 宿主）在 DwarfDebug 阶段崩溃。**必须关闭**                                    |
| 缺 `aarch64-linux-android-*` binutils           | 脚本按此名调用。**符号链接到 `aarch64-linux-gnu-*` 解决**                                      |
| `vdso-offsets.h` 为空后重编                         | 空文件被 make 缓存，`signal.c` 报 `vdso_offset_sigtramp` 未定义。**需手动删除该文件及 vdso.so* 后重编** |
| 让自建内核加载原厂 `vendor` 的 33 个 `.ko`            | **不可行，双重阻断，不用再试**。① 33 个模块 vermagic 全为 `4.14.180-perf+ SMP preempt mod_unload modversions aarch64`，带 `modversions` 令牌；本机自建内核因 lld/bfd 无法处理 `__crc_*` 绝对重定位必须 `MODVERSIONS=n`（见上一行），vermagic 天然不同。② 即使强开 `MODVERSIONS`，按 `__versions` 逐条比对候选 `Module.symvers`：2874 条中 1190 一致、**1615 不一致**、69 符号缺失，出入最少的模块也有 2 条不符。数据见 §6「原厂 A11 内核配置提取与模块 ABI 定案」。 |

### 3.4 从公开源码找板级 dtb（方向本身错误）


| 尝试 | 结论 |
|---|---|
| `gesangtome/android_kernel_nubia_sm8150`（4.14.117） | 无努比亚 dts 目录，只有 dtsi 片段，无 `/dts-v1/` 根文件 |
| `ztemt/NX627J_P_kernel`（4.14.83） | 有 `arch/arm64/boot/dts/nubia/NX627J/` 但**全是 .dtsi 片段**，无根 dts（厂商发布时删除） |
| `anrui2032/NX627J_P_kernel`、`nubia-development/...-common` | 同上，只有片段 |
| 设备树 `patch/dts_eagle` | 是音频补丁，不是板级 dts |
| `shaw99/TWRP_device_tree_NX627J` 的 `prebuilt/dtb.img`、`dtbo.img` | **通用 qcom 板**（MTP / ADP-STAR），model 与 board-id 不匹配本机，不可用 |
| `mxy218/android_device_nubia_nx627j` 的 `prebuilt/dtbo.img` | 与上面 shaw99 的文件字节一致（md5 相同），同属通用 qcom dtbo，**不可用** |

> 结论：**这条路不需要再走**。dtb 方案已定：编译出 `Image` → 追加 `firmware/nx627j-dtbtable.bin` → `Image.gz-dtb`，见 `make-Image-dtb.sh`。

### 3.5 设备侧取数据

| 方法 | 结论 |
|---|---|
| `adb root` | 不可用（user build） |
| 读 `/proc/device-tree`、`/sys/firmware/fdt` | SELinux 拒绝 |
| 非 root 读 `/dev/block/bootdevice/by-name/boot` | 权限拒绝 |
| 非 root `adb pull /vendor` | **整目录 pull 会失败**（含不可读项），需按清单逐文件拉取；vendor 二进制提取尚未完成 |
| `fastboot fetch <分区> <文件>` | **不支持**：`Device does not support fetch command`。2019 年的 bootloader 没有该命令，不要在 fastboot 里找备份出路 |
| `fastboot oem edl` / `fastboot oem enter-edl` / `fastboot reboot edl` | 主机侧直接报 `usage: unknown command`。此路封死 |
| ~~EDL 需要 OEM 签名 loader，公开 loader 用不了~~ | **判断错误，已推翻**。`adb reboot edl` 可进 9008，bkerler Loaders 库自动匹配后 Firehose 完全可用，见 §4.6 |

### 3.6 启动方式（2026-12-03 18:25 修订）

| 方法 | 结论 |
|---|---|
| 往 boot 里放 Halium initramfs / 探针 init | ❌ **不成立，本机 boot ramdisk 从不执行**（§2.6 三代探针实测 + debugfs 物证）。本机是 system-as-root，system 根 `/init -> /system/bin/init`。18:25 曾误判为「成立」，20:10 已推翻。**不要再往 boot ramdisk 放任何 init/探针** |
| 改 boot cmdline（`systempart=`/`datapart=`） | 有效且必要：Halium initramfs 靠它定位 system / userdata |
| 在 system 分区根目录放 `/init` 想绕过 ramdisk | ❌ 无效方向：根是 `dm-0(vroot)`，dm-verity `enforcing`，自制 ext4 与 vbmeta 的 hashtree 描述符对不上 → 第一段 init 挂载失败 → 重启循环 |
| 直接 `fastboot flash system` 自制镜像后指望能启动 | ❌ 必须先 `fastboot --disable-verity --disable-verification flash vbmeta`，否则 dm-verity 拦死 |
| 进 recovery 让内核改用 ramdisk | 与 boot ramdisk 无关：本机有独立 `recovery`/`recovery2` 分区（`sde32`/`sde33`） |
| 用 `debug` cmdline 让 init 走 `set -x` | 可行方向（ramdisk 确实执行），但要先有可用日志出口 |
| 读 `/sys/fs/pstore` 拿 panic 现场 | 运行时 `ro.debuggable=0`，`adb root` 报 `adbd cannot run as root in production builds` |
| `adb bugreport` 找 pstore | dumpstate 不采集 pstore，报告里没有 panic 日志 |
| 原厂内核开 fbcon / 串口 | **不可能**：`CONFIG_VT` 未开、`CONFIG_SERIAL_MSM_GENI_CONSOLE` 未开，编译期就定死了 |
| Sahara 900e 取 RAM dump | 设备只回 `END_OF_IMAGE status=0x400`，拒绝读内存 |

### 3.7 板测报信通道（2026-12-05 21:20 修订，血账）

判据只认「设备主动枚举 + 主机读到字符串」。以下为已实测的通道结论，**不要再试错**：

| 通道 | 结论 |
|---|---|
| configfs **NCM**（`functions/ncm.usb0`） | ❌ **本机从未枚举成功**。§6 第 748–756 条：225 秒窗口内无 NCM 标识、无对应网口；删掉绑前 MAC 写入、改内核默认地址后仍不枚举。厂商 `u_ether_configfs.h` 的边界没解决，此路封死 |
| configfs **ACM**（`functions/acm.usb0`） | ❌ **编译期就没有**：本机内核 `CONFIG_USB_CONFIGFS_ACM=n`、`CONFIG_USB_F_ACM` 未设。写了也建不出功能 |
| configfs **RNDIS**（`functions/rndis.usb0`，`0525:a4a2`） | ✅ **已走通且是默认基线**：多次在 **16–17 秒**内被主机读到产品名/序列号（§6 第 744/752/754 条）。改 tag 后需 unbind→重写 strings→rebind，因为描述符字符串只在 bind 时锁存 |
| **FunctionFS**（`ffs.utprobe`，`0525:a4a3`） | ✅ 走通但是重路径：需用户态守护进程写描述符，且 **macOS 需人工批准该配件**才注册（§6 第 770/774 条）。只做报信不值得 |
| 串口 console | ❌ 不可用：`CONFIG_SERIAL_MSM_GENI_CONSOLE` 未开、`CONFIG_SERIAL_QCOM_GENI` 不存在，`/dev/console` 走 VT，而屏幕未初始化时不可见 |

**两次“卡 logo + 零 USB”的归因（不要误判成内核没启动）**：

| 候选 boot SHA-256 | 沉默原因 | 是否说明内核失败 |
|---|---|---|
| `fd3f9ff3…`（21:15 刷入） | 报信脚本用 NCM，通道本身不可用 | 否 |
| `7497461f…`（21:10 前后刷入） | 该版 `/init` 压根没有 USB 报信代码，只写 console | 否 |

**结论**：报信通道一律用 RNDIS；任何“无回报”的板测结论，必须先确认当版 `/init` 真的调用了 RNDIS 绑定，否则不能拿来推断内核。

---

## 4. 有效路径（已走通的配置）

### 4.1 目录结构

```
/home/user/Downloads/Z20/
├── DEVLOG.md                      # 本文件
├── .workbuddy/memory/             # 工作日志
└── ubuntu-touch-port/
    ├── tools/bin/limactl          # Lima 官方二进制（brew 不可用时的替代）
    ├── ut-build-2404.yaml         # ut24 虚拟机定义（当前使用）
    ├── build-tools/               # UBports halium-generic-adaptation-build-tools，halium-11 分支
    ├── deviceinfo-nx627j          # 设备配置（数值已实测核对）
    ├── make-Image-dtb.sh          # Image + 原厂 SoC dtb 表 → Image.gz-dtb
    ├── device_nubia_nx627j/       # LineageOS 17.1 设备树（参考用）
    ├── kernel-nx627j/             # macOS 侧副本（不参与构建，仅留档）
    ├── kernel-ztemt/              # 官方 Android 9 内核源码（参考 dtsi 用）
    ├── ref_oneplus7_halium10/     # 同 SoC 参考实现
    └── firmware/
        ├── nx627j-boot-stock.img  # 原厂 boot 分区 dump（96 MiB，关键依据）
        ├── nx627j-Image-stock.bin # 原厂未压缩 Image
        ├── nx627j-dtbtable.bin    # 原厂 SoC dtb 表（3.6 MB）★ 拼接必需
        └── dtbs/dtb0*.dtb         # 拆出的各个 SoC dtb
```

### 4.2 虚拟机

```bash
cd /home/user/Downloads/Z20/ubuntu-touch-port
tools/bin/limactl start ut24          # Ubuntu 24.04，5 核 / 12 GB / 120 GB
tools/bin/limactl shell ut24
```

- 工作区挂载点：`/mnt/ut-port`
- 已启用 8 GB swap（编译 clang 大文件时需要）
- git 镜像重写已配置（对 `ut24` 全局生效）：
  ```
  git config --global url."https://mirrors.tuna.tsinghua.edu.cn/git/AOSP/".insteadOf "https://android.googlesource.com/"
  ```
- binutils 符号链接已建：`/usr/local/bin/aarch64-linux-android-*` → `/usr/bin/aarch64-linux-gnu-*`

### 4.3 内核源码（必须在虚拟机原生磁盘）

```
$HOME/kernel-nx627j              # 源仓库：gesangtome/android_kernel_nubia_sm8150, 分支 lineage-17.1
$HOME/utwork/downloads/kernel-nx627j   # 构建实际使用的副本（改配置必须同步到这里）
```

`halium.config` 与 `sm8150-perf_defconfig` 已做以下修改（两处都已生效并验证）：

```
CONFIG_DEVTMPFS=y  CONFIG_FHANDLE=y  CONFIG_SYSVIPC=y
CONFIG_IPC_NS=y    CONFIG_NET_NS=y   CONFIG_PID_NS=y
CONFIG_USER_NS=y   CONFIG_UTS_NS=y   CONFIG_VT=y
CONFIG_DEBUG_INFO=n      # clang-11 DwarfDebug 崩溃
CONFIG_MODVERSIONS=n     # __crc_* 绝对符号导致 lld relocation 报错
```

验证方式（`.config` 结果应为 `# CONFIG_MODVERSIONS is not set`、`CONFIG_VT=y`）：

```bash
grep -E "MODVERSIONS|^CONFIG_DEBUG_INFO|CONFIG_VT=" $HOME/utwork/downloads/KERNEL_OBJ/.config
```

### 4.4 构建命令

```bash
export LD=ld.lld
cd /mnt/ut-port/build-tools
cp /mnt/ut-port/deviceinfo-nx627j ./deviceinfo-nx627j
ln -sf deviceinfo-nx627j deviceinfo
./build.sh -d nx627j -b $HOME/utwork > /tmp/full.log 2>&1
```

- `-b` 必须指向**原生磁盘**目录，不能用 `/mnt/ut-port`
- 出 `Image` 后拼接 dtb（否则 bootloader 找不到硬件）：
  ```bash
  /mnt/ut-port/make-Image-dtb.sh $HOME/utwork/downloads/KERNEL_OBJ /mnt/ut-port/firmware/nx627j-dtbtable.bin
  ```

### 4.5 刷写流程（尚未执行过，首次刷写前必读）

```bash
# 1. 回滚依据确认：必须已有 backup/images/ 下的 EDL 全分区备份（见 §4.6）
# 2. 进 bootloader
adb reboot bootloader
fastboot devices

# 3. 【强制】解锁分区写保护 —— 每次刷写前都要执行
fastboot oem nubia_unlock NUBIA_NX627J

# 4. 只刷 boot，绝不碰 dtbo
fastboot flash boot halium-boot.img

# 5. 重启
fastboot reboot
```

### 4.6 EDL（9008）备份与救砖 ★ 已实测可用

**这推翻了早期"EDL 不可用"的判断**：用 bkerler 的 loader 库自动匹配后，Sahara/Firehose 全部打通，能读 GPT、能按分区 dump。

进 EDL：

```bash
adb reboot edl          # 实测有效，无需 root
# 校验：ioreg -p IOUSB -l -w 0 | grep "USB Product Name"
#   应出现 QUSB_BULK_CID:xxxx_SN:xxxxxxxx，VID 0x05C6 / PID 0x9008
```

工具位置（已就位，无需重装）：

```
ubuntu-touch-port/tools/edl-code/            # bkerler/edl 源码
ubuntu-touch-port/tools/edl-code/Loaders/    # 878 个 loader，edl 按设备自动匹配
```

- Python 3.13 兼容补丁已打在 `edlclient/Library/Connection/seriallib.py`（补 `from types import ModuleType`）
- 装包不要用 `pip install edlclient`（PyPI 无此包），也不要 `git clone`（代理报 Empty reply），**用 codeload tar.gz**

备份（`backup-edl.sh` 已封装）：

```bash
bash backup-edl.sh
# 产物：backup/images/lun0..lun5/  按分区命名的 .img
# 日志：backup/dump.log
# 分区表：backup/gpt-all.txt
```

实测容量（总 128 GB 盘）：

| LUN | 容量 | 内容 |
|---|---|---|
| 0 | 117.8 G | system 5G / vendor 960M / cache / metadata / persist / userdata 111.3G |
| 1 | 8 M | xbl, xbl_config |
| 2 | 8 M | xblbak, xbl_configbak |
| 3 | 128 M | cdt, ddr, ALIGN_TO_128K_1 |
| 4 | 1.1 G | **boot 96M / dtbo 24M / recovery 96M / modem 180M / abl / tz / hyp / vbmeta 等全部关键分区** |
| 5 | 128 M | modemst1/2, fsg, fsc |

**除 userdata 外合计 7.6 GB**，备份时用 `--skip=userdata`。

救砖路径（也走 EDL，无需 fastboot 写保护解锁）：

```bash
cd tools/edl-code
python3 edl.py w <分区名> <镜像文件> --lun=<N>      # 单分区写回
python3 edl.py wl <目录> --lun=<N>                  # 整 LUN 批量写回
```

> 注意：EDL 写入**不经过** `fastboot oem nubia_unlock`，但**同样绝不能写 dtbo**，
> 除非用的就是备份出来的那份 `dtbo.bin`。

---

## 4.7 设备连接方式（2026-12-10 固化，不要再从头探测）

### SSH（首选，root 免密，已实测）

主机密钥 `~/.ssh/id_z20`，**root@ 免密**；phablet 用户不接受该密钥（publickey 拒绝）。

```bash
# 一次性命令
ssh -i ~/.ssh/id_z20 -o StrictHostKeyChecking=no root@192.0.2.10 'id; systemctl status lightdm --no-pager'

# 交互 shell
ssh -i ~/.ssh/id_z20 root@192.0.2.10

# 以 phablet 身份执行（会话/图形相关命令）
ssh -i ~/.ssh/id_z20 root@192.0.2.10 "su phablet -c 'XDG_RUNTIME_DIR=/run/user/32011 <cmd>'"
```

- 设备 IP 是 WiFi DHCP（网段 `192.0.2.0/24`，2026-12-10 为 `192.0.2.10`），**IP 变化时用串口查**：
  `ip -4 -o addr show wlan0`
- sshd 监听 `0.0.0.0:22`，systemd 单元名为 `ssh.service`（在跑则无需动）
- 主机侧连通性判据：`ping -c1 192.0.2.10` 与 `nc -z 192.0.2.10 22`

### 串口（备用；SSH 不通、开机早期、内核日志）

- 设备节点 `/dev/cu.usbmodem*`（**编号会变，必须 glob**），`115200 8N1`，直接 root shell（无登录提示）
- 本仓库已固化工具：
  ```bash
  cd /home/user/Downloads/Z20/ubuntu-touch-port
  ./tools/edl-venv/bin/python tools/z20-serial.py 'cmd1; cmd2' [--wait 5]
  ```
  （venv 自带 pyserial；端口自动取 `/dev/cu.usbmodem*` 中最后一个）
- 串口输出会混入内核/系统日志与命令回显，用 `echo START1` / `echo START2` 之类标记分段

---

## 5. 未解决 / 有风险

1. **回滚依据：已完整 ✅**（§4.6）
   - 手机无 root、fastboot 不能读分区，但 **EDL 可以**，已实测读通 GPT 并完成全分区 dump。
   - 关键纠偏：`firmware/nx627j-boot-stock.img` 是 **Android 9** 的 dump，不能用它当 Android 11 的回滚依据。
   - 已落盘 `backup/images/lun0..lun5`，含 Android 11 的 `boot / system / vm-system / vbmeta /
     misc / cache / dtbo / abl / xbl / ...` 全部分区 → 回滚能力完整，
     Android 11 完整固件包（V3.21，3.1 GB，所有直连已失败）**不再是必需项**。
2. **vendor 二进制未提取**：`adb pull /vendor` 整目录失败，需按 `proprietary-files.txt` 清单逐文件拉取。
3. **rootfs / system.img 已构建 ✅**：`firmware/out/nx627j-system-ota.img`（3.2 GB sparse）+ `nx627j-boot-ota.img`（96 MB），已可直接刷写。
4. **副屏**：Lomiri 无成熟多屏方案，预期不亮，暂不作为 bring-up 目标。
5. 旧虚拟机 `ut-build`（Ubuntu 22.04）已废弃，可删除释放磁盘。
6. **日志通道仍未打通（最高优先级障碍）**
   - 内核无 console：`CONFIG_VT` / `SERIAL_MSM_GENI_CONSOLE` 都是 `not set`，串口未外部引出，屏幕无 fbcon。
   - Sahara memory-debug 取 RAM dump：设备只回 `END_OF_IMAGE status=0x400`，不给读，此路封死。
   - `pstore`：运行时 `ro.debuggable=0`，`adb root` 被拒，不可读（§3.6）。
   - 目前**原理上唯一成立**的出口是「**裸写块设备 → EDL `rs` 读回**」：不走文件系统、
     不依赖任何 mount 成功，因而不受 initramfs 早期失败影响。但**尚未有一次实验真正跑通**
   - 已具备的条件：`cache`(`sda7`/`8:7`，256 MiB，524288 扇区) 无文件系统也能安全写头部；
     `misc`(`sda3`/`8:3`) 可写 BCB；两者备份齐全（`lun0/cache.bin`、`lun0/misc.bin`）
7. **★ 判据失效的教训（2026-12-03 18:25 得出，代价很大）**
   - 旧判据「`ioreg` 里 USB 设备数 = 0」**完全无效**：EDL(9008)、已关机、内核卡死
     三种状态都显示 0，无法区分。
   - 后果：把「探针已执行但设备停在 EDL」误判为「探针没执行」，据此写出「ramdisk 从不执行」
     的错误结论（旧 §2.5），并连带否掉了本来正确的 Halium initramfs 路线，浪费多轮刷写。
   - 今后判据必须是**设备侧主动动作**。首选方案：探针往 `misc` 写 BCB `bootonce-bootloader`，
     让设备**自己重启进 fastboot** —— 进/不进是二值结果，且主机侧只能有一种解释。

---

## 6. 执行日志（已按日期拆分）

按日期归档在 `devlog/`，只读需要的日期：

| 日期 | 文件 |
| --- | --- |
| 2026-12-09 | `devlog/2026-12-09.md` |
| 2026-12-08 | `devlog/2026-12-08.md` |
| 2026-12-07 | `devlog/2026-12-07.md` |
| 2026-12-05 | `devlog/2026-12-05.md` |
| 2026-12-04 | `devlog/2026-12-04.md` |
| 2026-12-03 | `devlog/2026-12-03.md` |

> 记录格式：`操作 | 结果`。新记录**追加在当天日期文件末尾**，不要覆盖历史。
> 旧文中「§6 某时间/第 N 条」的引用，按日期到对应文件查找。

---

## 7. 当前实现路线（2026-12-04 重梳理，历史）

已移入 `devlog/2026-12-04.md`，仅作历史参考；当前状态见本文件顶部「当前状态」。
