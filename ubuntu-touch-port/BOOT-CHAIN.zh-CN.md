<div align="right">

[English](BOOT-CHAIN.md) · **简体中文**

</div>

# NX627J 启动链完整分析（2026-12-03 20:20）

> **历史分析，不能作为当前实施依据。** 当前决策见 [`docs/IMPLEMENTATION.zh-CN.md`](../docs/IMPLEMENTATION.zh-CN.md)。boot header 不含 `skip_initramfs` 不能排除 ABL 在运行时追加；缺少 `systempart=` 影响直接挂静态 system 的路径，但不能证明早期 `/init` 已运行。原厂 ARM64 `Image` 的 `text_offset` 应从偏移 `0x08` 读取，实测为 `0x80000`，后文相关旧推断已作废。
>
> 本文基于只读取证 + Halium 官方文档，目的是**先把启动逻辑搞清，再谈刷写**。
> 不刷任何分区。所有结论标注证据等级：实测 / 文档 / 推断。

---

## 1. 高通 SM8150 标准启动链（文档 + 实测）

```
PBL (ROM, 固化)
  → XBL (eXtensible Bootloader, LUN1/2)
  → ABL (Android Bootloader = fastboot 界面, lun4/abl)
      ① 读 boot 分区 header (v2)，校验 vbmeta (AVB)
      ② 把 kernel + ramdisk + dtb + recovery_dtbo 加载进内存
      ③ 拼接 cmdline = boot header cmdline + ABL 追加项
      ④ 跳转 kernel
  → kernel 4.14 解压，挂载 ramdisk 为 rootfs，执行 /init (PID 1)
  → /init 决定后续走向（见 §2 原厂 vs §3 Halium）
```

**关键**：本机 boot header cmdline **没有** `root=` / `init=` / `rdinit=` / `skip_initramfs`
（实测：`firmware/stock-cmdline.txt` + boot header 偏移 64）。
→ 内核按默认行为：**挂载 boot ramdisk 为 rootfs，执行其中的 `/init`**。
→ 这一点与 Halium 官方机制一致（docs.halium.org/Distribution.html：
"fastboot starts the kernel and loads the initrd; initrd mounts ... and switch_root"）。
→ **早期「boot ramdisk 从不执行」的结论与内核默认行为 + Halium 官方机制冲突，
   本轮重新标记为「存疑/大概率错误」**，不再作为决策依据（见 §5 瓦拆解）。

---

## 2. 原厂 Android 11 的 /init 路径（实测，来自 boot.bin ramdisk）

解包 `backup/images/lun4/boot.bin` 的 ramdisk 段（偏移 `0x2391000`，9504193 B，gzip）：

```
/init  →  /system/bin/init        （符号链接）
/system/bin/init                  （1,076,328 B ELF，实测存在）
/system/bin/linker64 + /system/lib64/libc.so   （first-stage 完整运行环境）
无 fstab（first-stage 用内核 cmdline 的 androidboot.* 参数）
```

- 这是 Android 10+ **legacy system-as-root (SAR)**：ramdisk 自带 first-stage init。
- first-stage init 建立 `dm-0(vroot)` 挂到 `/`，`exec /system/bin/init second_stage`。
- 与运行态实测吻合：`/proc/1/cmdline = /system/bin/init second_stage`、
  根是 `252:0 (dm-0)`、`vendor-verity=dm-1`。
- **注意**：`stock-kernel-a11.bin` 头部 `00007614 00000000` 不是标准 ARM64 Image 头
  （应为 `text_offset=0x80000`）。这一点尚未解释，可能影响内核能否加载（见 §6）。

---

## 3. Halium / Ubuntu Touch 的 /init 路径（实测，来自 halium-boot-ramdisk.img）

解包 `firmware/out/nx627j-boot-ota.img` 的 ramdisk（5404482 B，gzip，357 条目）：

```
/init                       （5960 B POSIX shell = Debian initramfs-tools 脚本）
scripts/halium              ★ 真正的 rootfs 定位逻辑（核心）
conf/conf.d/halium          BOOT=halium, MODULES=list
etc/fstab                   （空）
```

`scripts/halium :: mountroot()` 的执行链（逐行读自源码）：

1. `load_kernel_modules` — 从 /lib/modules 加载模块
2. 找 userdata：`find /dev -name userdata|UDA|DATAFS|USERDATA`，
   **或** cmdline 的 `datapart=`
3. 挂 userdata 到 `/tmpmnt`
4. 找 system：**只认 cmdline 的 `systempart=`**（`_syspart`）或 /tmpmnt 下的 rootfs.img
5. `mount $_syspart /halium-system`
6. 找 Android 镜像：`/halium-system/var/lib/lxc/android/android-rootfs.img`
7. `mount --move /halium-system ${rootmnt}` → `exec systemd`（正常启动）
8. 任一步失败 → `halium_panic "Couldn't find a system partition."` → 卡死

**结论：Halium ramdisk 强依赖 `systempart=` 和 `datapart=` 两个 cmdline 参数。**

---

## 4. 卡在 nubia logo 的直接原因（实测，证据链闭合）

| 文件 | 时间 | 内容 |
|---|---|---|
| `build-tools/out/.../partitions/boot.img` | 04:49 | cmdline **无** systempart/datapart |
| `firmware/out/nx627j-boot-ota.img` | 06:40 | cmdline **无** systempart/datapart |
| `deviceinfo-nx627j` | **06:57** | **加入** systempart/datapart |

→ **deviceinfo 在 boot 镜像构建完成后才改的，改完从未重新打包 boot.img。**
→ 刷进手机的是 06:40 那份缺参数的 boot：
   halium init 走到 `mountroot()` 第 4 步找不到 `systempart=` → `halium_panic`
   → 无 console 输出 → **屏幕停在 ABL 的 nubia logo，USB 无枚举**。

这是当前卡 logo 的**最直接、证据最硬的原因**。

---

## 5. 早期结论反复的原因拆解（为什么之前一直错）

历史上「ramdisk 是否执行」被推翻 3 次：不执行(07:40) → 执行(18:25) → 不执行(20:10)。
根因是**每次用的判据都不能唯一解释现象**（违反唯一判据原则）：

| 实验 | 现象 | 当时的结论 | 判据漏洞 |
|---|---|---|---|
| hangtest（ramdisk 放 sleep） | 照常进 Android | "ramdisk 不执行" | 若刷的 boot 未被 ABL 采用，也会照常进 Android，无法区分 |
| dm-0(vroot) 存在 | 根是 dm-0 | "ramdisk 执行" | dm-0 可由 ABL 或 system 根 /init 建立，非 ramdisk 专属 |
| v4/v5 探针（原厂内核 + halium ramdisk 换 /init） | 照常进 Android | "ramdisk 不执行" | 探针的设备节点 `/nd/sda3` 早期不存在 + reboot 需 cap_sys_boot，两条都可能静默失败 |

**共同盲点**：从未验证过「刷入的 boot 是否真的被 ABL 采用」。
- 判据不能用「USB 枚举数」「是否进 Android」这类多解现象。
- 真正唯一的判据必须是设备侧主动、主机侧单解的信号（§0.6），
  且要先排除「boot 是否被采用」这一层。

---

## 6. 仍未解决、影响方案的疑点（诚实列出，不猜）

1. **自编内核 33MB 刷入即 900e crash**：UT boot 用的是自编内核
   （`deviceinfo_kernel_source` = lineage-17.1 内核 4.14.117），
   历史记录首次刷写就出现 `05c6:900e` crash-dump，说明**自编内核本身可能就起不来**，
   与 cmdline 是否缺参数是两个独立问题。
2. **`stock-kernel-a11.bin` 头 `00007614...` 非标准 Image 头**：需确认它的真实起点，
   否则用它打的包也可能内核加载失败。
3. **boot 是否被 ABL 采用**：本轮所有"照常进 Android"现象都需要这一层确认。

---

## 7. 建议的下一步（**需用户点头后才执行，本轮不刷写**）

不建议现在就直接重刷。按证据强度排序，先做零风险的准备，再做最小改动的验证：

**第 0 步（只改文件，不刷机）**：用现有 deviceinfo（已含 systempart/datapart）
**重新构建 boot.img**，产出带正确 cmdline 的新 boot。这是明确的 bug 修复，
无论后续如何都需要做。

**第 1 步（需同意）**：把设备救回可用状态（用户手动进 fastboot / EDL 后），
先**只刷原厂 boot** 确认基线能正常进 Android（排除硬件/分区损坏）。

**第 2 步（需同意）**：区分内核问题。二选一：
- A：用「原厂内核 + 带正确 cmdline 的 halium ramdisk」打包 boot（排除自编内核 crash 变量）
- B：直接用第 0 步重建的自编内核 boot（若自编内核已修好 900e）

**第 3 步（需同意）**：刷 UT system（3.1G sparse）+ 新 boot，观察是否能进 systemd。

**风险与回滚**：每步刷前 `oem nubia_unlock`；backup/images 全分区备份完整，可随时回原厂。

---

## 8. 权威资料

- Halium Distribution / Startup sequence：
  https://docs.halium.org/en/latest/Distribution.html
  （"fastboot starts the kernel and loads the initrd → initrd mounts userdata and
  rootfs.img → starts systemd → rootfs mounts /system,/vendor → starts LXC"）
- Halium Build：https://docs.halium.org/en/latest/porting/build-sources.html
  （systemd 需要的内核配置；fixup-mountpoints 处理 /dev/block/by-name 别名）
