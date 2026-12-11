<div align="right">

**English** · [简体中文](BOOT-CHAIN.zh-CN.md)

</div>

# NX627J boot chain analysis (2026-12-03 20:20)

> **Historical analysis — not a basis for the current implementation.** For current decisions see
> [`docs/IMPLEMENTATION.md`](../docs/IMPLEMENTATION.md). The absence of `skip_initramfs` from the boot header
> does not rule out ABL appending it at runtime; the missing `systempart=` affects the path that mounts a
> static system directly, but does not prove that early `/init` did not run. The `text_offset` of the stock
> ARM64 `Image` must be read from offset `0x08` and is `0x80000` in practice, which invalidates the related old
> inferences below.
>
> This document is based on read-only forensics plus the official Halium documentation, with the goal of
> **understanding the boot logic first, then talking about flashing**.
> No partition is written. Every conclusion is tagged with its evidence level: measured / documented / inferred.

---

## 1. Qualcomm SM8150 standard boot chain (documented + measured)

```
PBL (ROM, fixed)
  → XBL (eXtensible Bootloader, LUN1/2)
  → ABL (Android Bootloader = fastboot UI, lun4/abl)
      ① read the boot partition header (v2), verify vbmeta (AVB)
      ② load kernel + ramdisk + dtb + recovery_dtbo into memory
      ③ assemble cmdline = boot header cmdline + ABL additions
      ④ jump to kernel
  → kernel 4.14 decompresses, mounts the ramdisk as rootfs, execs /init (PID 1)
  → /init decides what happens next (see §2 stock vs §3 Halium)
```

**Key point**: the boot header cmdline on this device **does not** contain `root=` / `init=` / `rdinit=` /
`skip_initramfs` (measured: `firmware/stock-cmdline.txt` + boot header offset 64).
→ The kernel therefore follows its default behaviour: **mount the boot ramdisk as rootfs and exec its `/init`**.
→ This matches the official Halium mechanism (docs.halium.org/Distribution.html:
"fastboot starts the kernel and loads the initrd; initrd mounts ... and switch_root").
→ **The earlier conclusion "the boot ramdisk never runs" conflicts with the kernel default behaviour and the
   official Halium mechanism; this round re-tags it as "doubtful / most likely wrong"**, and it is no longer
   used as a decision basis (see the breakdown in §5).

---

## 2. The /init path in stock Android 11 (measured, from the boot.bin ramdisk)

Unpacking the ramdisk section of `backup/images/lun4/boot.bin` (offset `0x2391000`, 9504193 B, gzip):

```
/init  →  /system/bin/init        (symlink)
/system/bin/init                  (1,076,328 B ELF, present in practice)
/system/bin/linker64 + /system/lib64/libc.so   (complete first-stage runtime)
no fstab (first-stage uses androidboot.* from the kernel cmdline)
```

- This is Android 10+ **legacy system-as-root (SAR)**: the ramdisk carries its own first-stage init.
- First-stage init sets up `dm-0(vroot)` mounted at `/` and execs `/system/bin/init second_stage`.
- This matches runtime measurements: `/proc/1/cmdline = /system/bin/init second_stage`,
  root is `252:0 (dm-0)`, and `vendor-verity=dm-1`.
- **Note**: the `00007614 00000000` at the head of `stock-kernel-a11.bin` is not a standard ARM64 Image header
  (expected `text_offset=0x80000`). This is not yet explained and may affect whether the kernel can be loaded
  (see §6).

---

## 3. The Halium / Ubuntu Touch /init path (measured, from halium-boot-ramdisk.img)

Unpacking the ramdisk of `firmware/out/nx627j-boot-ota.img` (5404482 B, gzip, 357 entries):

```
/init                       (5960 B POSIX shell = Debian initramfs-tools script)
scripts/halium              ★ the real rootfs location logic (core)
conf/conf.d/halium          BOOT=halium, MODULES=list
etc/fstab                   (empty)
```

The execution chain of `scripts/halium :: mountroot()` (read line by line from the source):

1. `load_kernel_modules` — load modules from /lib/modules
2. find userdata: `find /dev -name userdata|UDA|DATAFS|USERDATA`,
   **or** `datapart=` from the cmdline
3. mount userdata at `/tmpmnt`
4. find system: **only accepts `systempart=` from the cmdline** (`_syspart`) or rootfs.img under /tmpmnt
5. `mount $_syspart /halium-system`
6. locate the Android image: `/halium-system/var/lib/lxc/android/android-rootfs.img`
7. `mount --move /halium-system ${rootmnt}` → `exec systemd` (normal boot)
8. any failing step → `halium_panic "Couldn't find a system partition."` → hang

**Conclusion: the Halium ramdisk depends hard on the two cmdline parameters `systempart=` and `datapart=`.**

---

## 4. Direct cause of hanging on the nubia logo (measured, evidence chain closed)

| File | Time | Contents |
|---|---|---|
| `build-tools/out/.../partitions/boot.img` | 04:49 | cmdline has **no** systempart/datapart |
| `firmware/out/nx627j-boot-ota.img` | 06:40 | cmdline has **no** systempart/datapart |
| `deviceinfo-nx627j` | **06:57** | systempart/datapart **added** |

→ **deviceinfo was changed after the boot image had been built, and boot.img was never repackaged afterwards.**
→ The image flashed to the phone was the 06:40 one without the parameters:
   halium init reached step 4 of `mountroot()` without finding `systempart=` → `halium_panic`
   → no console output → **the screen stays on ABL's nubia logo and USB does not enumerate**.

This is the **most direct cause with the hardest evidence** for the logo hang.

---

## 5. Why earlier conclusions kept flipping

Historically, "does the ramdisk run" was overturned 3 times: does not run (07:40) → runs (18:25) → does not run
(20:10). The root cause is that **the criterion used each time could not uniquely explain the observation**
(violating the unique-criterion principle):

| Experiment | Observation | Conclusion at the time | Flaw in the criterion |
|---|---|---|---|
| hangtest (sleep in the ramdisk) | Boots Android as usual | "ramdisk does not run" | If the flashed boot was not adopted by ABL, Android also boots as usual — indistinguishable |
| dm-0(vroot) exists | root is dm-0 | "ramdisk runs" | dm-0 can be created by ABL or by the system-root /init, not ramdisk-specific |
| v4/v5 probes (stock kernel + halium ramdisk with replaced /init) | Boots Android as usual | "ramdisk does not run" | The probe's device node `/nd/sda3` did not exist early on, and reboot needs cap_sys_boot — either could fail silently |

**Shared blind spot**: "was the flashed boot actually adopted by ABL" was never verified.
- Criteria such as "USB enumeration count" or "does it reach Android" have multiple explanations.
- The only truly unique criterion must be a signal actively produced by the device with a single host-side
  interpretation (§0.6), and the "was the boot adopted" layer must be ruled out first.

---

## 6. Open questions affecting the plan (listed honestly, not guessed)

1. **Self-built 33MB kernel crashes with 900e as soon as it is flashed**: the UT boot uses a self-built kernel
   (`deviceinfo_kernel_source` = lineage-17.1 kernel 4.14.117), and the first flash in the history produced a
   `05c6:900e` crash-dump, which means **the self-built kernel itself may not boot at all** — independent of
   whether cmdline parameters are missing.
2. **The `00007614...` head of `stock-kernel-a11.bin` is not a standard Image header**: its real start must be
   confirmed, otherwise images built with it may also fail to load the kernel.
3. **Was the boot adopted by ABL**: every "boots Android as usual" observation in this round needs this layer
   confirmed.

---

## 7. Suggested next steps (**execute only after the user agrees; no flashing in this round**)

Reflashing right away is not recommended. Ordered by evidence strength, do the zero-risk preparation first and
then the smallest possible validation:

**Step 0 (file changes only, no flashing)**: using the existing deviceinfo (already containing
systempart/datapart), **rebuild boot.img** to produce a new boot with the correct cmdline. This is a clear bug
fix that is needed regardless of what follows.

**Step 1 (needs approval)**: bring the device back to a usable state (after the user manually enters
fastboot / EDL), then **flash only the stock boot** to confirm the baseline can boot Android normally (ruling
out hardware/partition damage).

**Step 2 (needs approval)**: separate the kernel variable. Either:
- A: package boot with "stock kernel + halium ramdisk carrying the correct cmdline" (ruling out the self-built
  kernel crash variable)
- B: directly use the self-built kernel boot rebuilt in step 0 (if the self-built kernel has fixed 900e)

**Step 3 (needs approval)**: flash the UT system (3.1G sparse) + the new boot and observe whether it reaches
systemd.

**Risk and rollback**: run `oem nubia_unlock` before every flash; the full-partition backup in
backup/images is complete, so the stock state can be restored at any time.

---

## 8. Authoritative references

- Halium Distribution / Startup sequence:
  https://docs.halium.org/en/latest/Distribution.html
  ("fastboot starts the kernel and loads the initrd → initrd mounts userdata and
  rootfs.img → starts systemd → rootfs mounts /system,/vendor → starts LXC")
- Halium Build: https://docs.halium.org/en/latest/porting/build-sources.html
  (kernel configuration required by systemd; fixup-mountpoints handles /dev/block/by-name aliases)
