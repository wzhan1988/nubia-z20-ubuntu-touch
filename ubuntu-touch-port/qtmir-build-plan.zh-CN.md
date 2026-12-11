<div align="right">

[English](qtmir-build-plan.md) · **简体中文**

</div>

# qtmir 修复构建方案（Z20 / NX627J）

目标：在构建机上重新编译 `libqt5mir1server.so.1`，同时满足：

1. 应用启动时不再反复下发显示配置（消除 `mir_buffer_is_valid() is false` → 应用窗口卡加载）
2. 开机不黑屏（greeter 必须能正常拿到首帧）
3. 保留 Nubia 单屏补丁（`applyNubiaScreenConfiguration`）

---

## 1. 现状与证据

### 1.1 故障链（日志实证）

```
应用启动 → SessionAuthorizer::set_base_display_configuration_is_allowed
→ DisplayConfigurationPolicy::apply_to 判定配置不一致，重新下发
→ Mir 重建显示/渲染缓冲 → mir_buffer_release: mir_buffer_is_valid() is false ×3
→ 新应用窗口拿不到 buffer（卡加载）；设置窗口在但输入路由断开（触摸无反应）
```

### 1.2 版本与校验

| 项目 | 值 |
|---|---|
| 设备上 qtmir 包 | `qtmir-qt5-mir1 0.7.2+0~20261126142233` |
| 设备库路径 | `/usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1` |
| 当前库 md5 | `7224dbbb1a739a41dd578065c00d539d`（原版 + Nubia 补丁，无幂等保护） |
| 备份 | `/root/libqt5mir1server.so.1.bak-before-idem2`、`.bak-20261210-preidem`、`.bak-2157` |
| idem 试验库 | `b7d3fbc39fdde6e0502c49c464198a3a`（864008 B） |
| idem2 试验库 | `20a9f3ffed9ef1869ec6f102f2fa2c52`（864008 B，三态返回 0/1/2） |

### 1.3 idem2 的 A/B 结果

- 装机后启动设置应用：`mir_buffer_is_valid` 计数 **0**（原版为每应用 3 条）→ 幂等方向正确
- 但开机卡在 ubports 启动画面（黑屏），回滚原版后正常 → **幂等实现本身引入了启动期显示配置未生效**

### 1.4 对黑屏的推测（构建前必须先确认）

idem2 的三态判断很可能在**首次调用**就认为“当前配置已与 Nubia 目标一致”而跳过下发。
但启动时硬件实际仍需一次显式下发（尤其“禁用背屏”这一项），跳过即黑屏。

正确做法：用**显式状态机**而不是“配置内容比较”：

- `kNeverApplied`：首次必定下发
- 下发成功（含 `set_base_configuration` 返回成功）后才置 `kApplied`，再遇到**内容相同**的请求才跳过
- 任何真实差异（含 scale/orientation/panel used）都重新下发

---

## 2. 源码与补丁

### 2.1 源码

- 上游：`https://gitlab.com/ubports/development/core/qtmir`
- 分支/标签：对应 0.7.2（以 `debian/changelog` 中 `0.7.2+0~20261126*` 为准）
- 本地已有补丁：`ubuntu-touch-port/patches/qtmir-nubia-screen-mode.patch`
- 已修改的实现草稿：`ubuntu-touch-port/patches/nubiascreenmode.cpp`
  （含 `Application::alreadyApplied` 守卫；需按 §1.4 改成显式状态机）

### 2.2 需要改动的文件

```
src/modules/Unity/Application/application.cpp        // 幂等状态
src/modules/Unity/Application/application.h
src/platforms/mirserver/nubiascreenmode.cpp          // applyNubiaScreenConfiguration
src/platforms/mirserver/nubiascreenmode.h
src/platforms/mirserver/screenscontroller.cpp        // 启动时调用点
```

### 2.3 修复要点

1. `applyNubiaScreenConfiguration(display, conf)`：
   - 首次调用（状态 `kNeverApplied`）强制下发，成功后置 `kApplied` 并保存已下发配置快照
   - 仅当“请求配置与快照完全一致”且状态为 `kApplied` 时返回“未修改”
   - 面板 `used`、`current_mode`、`scale`、`form_factor` 任一不同 → 重新下发并更新快照
2. 启动路径（`createScreensController`）只调用一次，且必须早于 greeter 首帧
3. 不改变 `SessionAuthorizer` 的既有放行逻辑（避免引入输入路由问题）

---

## 3. 构建环境

任选其一（按落地难度排序）：

### 方案 A：UBports CI（推荐）

1. Fork `ubports/development/core/qtmir`
2. 新建分支，应用 `qtmir-nubia-screen-mode.patch` + §2.3 修改
3. 推送后 GitLab pipeline 自动产出 `.deb`（arm64）
4. 下载 `qtmir-qt5-mir1_*.deb`，解包取 `libqt5mir1server.so.1`

优点：架构/依赖完全一致；缺点：需要 GitLab 账号与 CI 配额。

### 方案 B：arm64 Ubuntu 24.04（noble）容器/真机

```bash
# 基础依赖（以源码 debian/control 的 Build-Depends 为准，至少包括）
apt-get install -y build-essential cmake pkg-config devscripts \
  qtbase5-dev qtbase5-private-dev qtdeclarative5-dev qtdeclarative5-private-dev \
  libmirserver-dev libmirclient-dev libmircore-dev libmircommon-dev libmirplatform-dev \
  libboost-system-dev libboost-program-options-dev libqt5sensors5-dev \
  liblttng-ust-dev libcap-dev libglib2.0-dev libqtdbusmock1-dev
```

```bash
git clone https://gitlab.com/ubports/development/core/qtmir.git
cd qtmir && git checkout <0.7.2 对应提交>
# 应用补丁（含 §2.3 修改）
patch -p1 < /path/to/qtmir-nubia-screen-mode.patch
dpkg-buildpackage -b -uc -us -j$(nproc)
```

产物：`../qtmir-qt5-mir1_0.7.2+0~*.deb`

注意：在 x86_64 上用 Docker 跑 arm64 需要 `--platform linux/arm64` + binfmt（qemu），编译会较慢但可行。

### 方案 C：交叉编译（不推荐）

需要 aarch64 sysroot + 全部 Qt/Mir 开发包交叉版本，维护成本高。

---

## 4. 安装与验证

### 4.1 安装（设备）

```bash
cp -a /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1 \
      /root/libqt5mir1server.so.1.bak-$(date +%Y%m%d-%H%M)
install -m 644 libqt5mir1server.so.1 /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
md5sum /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
systemctl reboot
```

### 4.2 验收清单

| 项 | 命令/方法 | 通过标准 |
|---|---|---|
| 开机不黑屏 | `mirscreencast -m /run/mir_socket -n 1 -w /tmp/f.png` 后看像素 | 非全黑（max > 0） |
| 启动应用不失效 | `journalctl -b \| grep -c mir_buffer_is_valid` | 启动多个应用后仍为 **0** |
| 应用窗口出现 | 依次打开设置/计算器/相机/文件管理器 | 均能显示且触摸可用 |
| 显示正确 | `mirout` | LVDS enabled/on，DisplayPort disabled/off |
| 无 failed 单元 | `systemctl --failed`、用户级 `--failed` | 均为空 |

### 4.3 回滚

```bash
cp -a /root/libqt5mir1server.so.1.bak-* /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
systemctl reboot
```

---

## 5. 风险与前置检查

1. **黑屏是间歇性历史问题**：原版库也偶发（记录 §18:20–18:30）。验证时至少冷启动 2 次再下结论。
2. 不要在设备上 `restart lightdm` 验证，历史上会破坏会话（`mir_buffer_is_valid` 失效）。
3. 不要从 `/tmp` 安装 click 包（重启即丢注册）。
4. 构建前先确认 `debian/control` 的 Build-Depends 与本机 noble 源一致，避免版本漂移。
5. 产物只替换 `libqt5mir1server.so.1`，不要整包升级 qtmir（避免连带升级 mir 破坏 Nubia 补丁）。

---

## 6. 方案 A 执行步骤（UBports CI）

### 6.1 仓库与分支

```bash
# 1. 在 GitLab Fork：ubports/development/core/qtmir → <你的账号>/qtmir
git clone git@gitlab.com:<你的账号>/qtmir.git
cd qtmir
git checkout -b z20-nubia-screen-mode 0.7.2
```

### 6.2 应用补丁

```bash
# 基础补丁（CMakeLists / displayconfigurationpolicy / screenscontroller）
patch -p1 < /path/to/ubuntu-touch-port/patches/qtmir-nubia-screen-mode.patch
# 覆盖为已修改的实现文件
cp /path/to/ubuntu-touch-port/patches/nubiascreenmode.cpp src/platforms/mirserver/
cp /path/to/ubuntu-touch-port/patches/nubiascreenmode.h  src/platforms/mirserver/
```

### 6.3 关键代码修复（解决黑屏）

当前 `nubiascreenmode.cpp` 的幂等判断是**无状态**的：启动首次调用时若 Mir 初始配置“看起来”已符合目标（背屏本来就是 off），会返回 2 跳过下发，但硬件仍需要一次显式下发 → 首帧黑屏。

改为**有状态**（在 `nubiascreenmode.cpp` 匿名命名空间加）：

```cpp
namespace {
bool g_firstApplyDone = false;   // 仅在本进程内有效
}
```

在 `applyNubiaScreenConfiguration(mg::Display&, controller)` 中：

```cpp
auto conf = display.configuration();
const int result = applyNubiaScreenConfiguration(*conf, defaultScale());

if (!g_firstApplyDone) {
    // 启动后第一次必须显式下发，保证 greeter 首帧有正确配置
    if (!conf->valid()) { qWarning() << "..."; return; }
    controller.set_base_configuration(std::move(conf));
    g_firstApplyDone = true;
    qWarning() << "Nubia display configuration applied at session start (first)";
    return;
}

if (result != 1) return;         // 后续仅在确有差异时下发
if (!conf->valid()) { ... }
controller.set_base_configuration(std::move(conf));
```

要点：
- 首次下发不看返回值，避免“看起来一致”导致跳过
- 之后仍走幂等判断（返回 2 时不下发）
- 不把 2 当作 bool true 使用（那是 idem2 黑屏的另一个可能原因）

### 6.4 提交与 CI

```bash
git add -A && git commit -m "Z20: nubia dual-panel screen mode with stateful idempotent apply"
git push -u origin z20-nubia-screen-mode
```

- 打开 fork 的 **CI/CD → Pipelines**；若未自动运行，点 **Run pipeline**（分支选 `z20-nubia-screen-mode`）
- UBports qtmir 的 CI 会产出 `qtmir-qt5-mir1_0.7.2+0~<日期>*.deb`（arm64）
- 在对应 job 的 **Artifacts** 下载该 deb

### 6.5 取库并安装

macOS 解包：

```bash
ar x qtmir-qt5-mir1_*.deb
tar -xf data.tar.xz ./usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1   # 若是 .zst 用 tar --zstd -xf
md5sum usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
scp -i ~/.ssh/id_z20 usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1 \
    root@192.0.2.10:/root/libqt5mir1server.so.1.new
```

设备上安装：

```bash
ssh -i ~/.ssh/id_z20 root@192.0.2.10
cp -a /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1 /root/libqt5mir1server.so.1.bak-$(date +%Y%m%d-%H%M)
install -m 644 /root/libqt5mir1server.so.1.new /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
md5sum /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
systemctl reboot
```

### 6.6 验收顺序（必须按序）

1. 开机后先抓帧：`mirscreencast -m /run/mir_socket -n 1 -w /tmp/boot.png`，`max > 0`
2. `journalctl -b | grep -c mir_buffer_is_valid` = 0
3. 依次打开 设置/计算器/相机/文件管理器，每开一个再查一次第 2 步的计数，始终为 0
4. `systemctl --failed`、用户级 `--failed` 均为空
5. 冷启动重复 2 次（黑屏是间歇性的，单次通过不作数）

### 6.7 失败处理

| 现象 | 判断 | 处理 |
|---|---|---|
| 开机黑屏 | 初次仍未下发 | 检查 `g_firstApplyDone` 路径是否被执行（加 qWarning） |
| 应用启动计数 >0 | 幂等仍失效 | 打印 `apply_to` 收到的配置与快照差异 |
| 黑屏但计数 0 | 显示配置正确但合成器黑 | 抓 `mir_buffer_is_valid` 与 `egl` 日志，另查渲染器重建 |
| 任何无法启动 | — | 回滚 `cp -a /root/libqt5mir1server.so.1.bak-* ...` 后重启 |

---

## 7. 需要补充确认的点（构建前）

- [ ] 拉取源码后，确认 `nubiascreenmode.cpp` 与 `patches/nubiascreenmode.cpp` 的差异，确定“三态 0/1/2”的真实调用方语义
- [ ] 确认 `apply_to` 的返回值在 `DisplayConfigurationPolicy` 调用链中被如何使用（0/1/2 是否被当作 bool）
- [ ] 确认启动时 `createScreensController` 与 greeter 首帧的先后顺序
- [ ] 在 CI/容器中先产出**未改逻辑**的 0.7.2 库，验证“能编译、能启动、不黑屏”，再加 §2.3 修改做 A/B
