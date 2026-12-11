<div align="right">

**English** · [简体中文](qtmir-build-plan.zh-CN.md)

</div>

# qtmir rebuild plan (Z20 / NX627J)

Goal: rebuild `libqt5mir1server.so.1` on a build machine while satisfying all of the following:

1. app startup no longer pushes the display configuration repeatedly (eliminating
   `mir_buffer_is_valid() is false` → app window stuck on loading)
2. boot does not go black (the greeter must get its first frame)
3. the Nubia single-screen patch (`applyNubiaScreenConfiguration`) is preserved

---

## 1. Current state and evidence

### 1.1 Failure chain (from logs)

```
app starts → SessionAuthorizer::set_base_display_configuration_is_allowed
→ DisplayConfigurationPolicy::apply_to decides the configuration differs and pushes it again
→ Mir rebuilds display/render buffers → mir_buffer_release: mir_buffer_is_valid() is false ×3
→ the new app window never gets a buffer (stuck loading); Settings window exists but input routing is broken (touch does nothing)
```

### 1.2 Versions and checksums

| Item | Value |
|---|---|
| qtmir package on device | `qtmir-qt5-mir1 0.7.2+0~20261126142233` |
| Device library path | `/usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1` |
| Current library md5 | `7224dbbb1a739a41dd578065c00d539d` (stock + Nubia patch, no idempotence guard) |
| Backups | `/root/libqt5mir1server.so.1.bak-before-idem2`, `.bak-20261210-preidem`, `.bak-2157` |
| idem test library | `b7d3fbc39fdde6e0502c49c464198a3a` (864008 B) |
| idem2 test library | `20a9f3ffed9ef1869ec6f102f2fa2c52` (864008 B, three-state return 0/1/2) |

### 1.3 A/B results for idem2

- After installing it, launching the Settings app gives `mir_buffer_is_valid` count **0** (the stock library
  gives 3 lines per app) → the idempotence direction is right
- But boot hangs on the ubports splash (black screen); rolling back to the stock library fixes it → **the
  idempotent implementation itself introduced "display configuration not applied during boot stage"**

### 1.4 Hypothesis for the black screen (must be confirmed before building)

idem2's three-state check probably considers "the current configuration already matches the Nubia target" on
the **first call** and skips the push. But at boot the hardware still needs one explicit push (especially
"disable the rear panel"); skipping it means a black screen.

The right approach is an **explicit state machine** instead of "comparing configuration contents":

- `kNeverApplied`: the first call always pushes
- only after a successful push (including `set_base_configuration` returning success) set `kApplied`; then
  requests with **identical content** may be skipped
- any real difference (including scale/orientation/panel used) pushes again

---

## 2. Sources and patches

### 2.1 Sources

- Upstream: `https://gitlab.com/ubports/development/core/qtmir`
- Branch/tag: the one matching 0.7.2 (per `0.7.2+0~20261126*` in `debian/changelog`)
- Local patch: `ubuntu-touch-port/patches/qtmir-nubia-screen-mode.patch`
- Modified implementation draft: `ubuntu-touch-port/patches/nubiascreenmode.cpp`
  (contains an `Application::alreadyApplied` guard; must be changed to an explicit state machine per §1.4)

### 2.2 Files to change

```
src/modules/Unity/Application/application.cpp        // idempotent state
src/modules/Unity/Application/application.h
src/platforms/mirserver/nubiascreenmode.cpp          // applyNubiaScreenConfiguration
src/platforms/mirserver/nubiascreenmode.h
src/platforms/mirserver/screenscontroller.cpp        // startup call site
```

### 2.3 Fix points

1. `applyNubiaScreenConfiguration(display, conf)`:
   - the first call (state `kNeverApplied`) forces a push, then sets `kApplied` and stores a snapshot of the
     pushed configuration
   - return "unmodified" only when "the requested configuration is exactly the snapshot" and the state is
     `kApplied`
   - any difference in panel `used`, `current_mode`, `scale` or `form_factor` → push again and update the
     snapshot
2. the startup path (`createScreensController`) calls it exactly once, and before the greeter's first frame
3. do not change `SessionAuthorizer`'s existing allow logic (to avoid introducing input routing issues)

---

## 3. Build environment

Pick one (ordered by ease of execution):

### Option A: UBports CI (recommended)

1. Fork `ubports/development/core/qtmir`
2. Create a branch, apply `qtmir-nubia-screen-mode.patch` + the §2.3 changes
3. Push; the GitLab pipeline produces a `.deb` (arm64)
4. Download `qtmir-qt5-mir1_*.deb` and extract `libqt5mir1server.so.1`

Pros: architecture and dependencies match exactly; cons: needs a GitLab account and CI quota.

### Option B: arm64 Ubuntu 24.04 (noble) container / device

```bash
# Base dependencies (per Build-Depends in the source debian/control; at least these)
apt-get install -y build-essential cmake pkg-config devscripts \
  qtbase5-dev qtbase5-private-dev qtdeclarative5-dev qtdeclarative5-private-dev \
  libmirserver-dev libmirclient-dev libmircore-dev libmircommon-dev libmirplatform-dev \
  libboost-system-dev libboost-program-options-dev libqt5sensors5-dev \
  liblttng-ust-dev libcap-dev libglib2.0-dev libqtdbusmock1-dev
```

```bash
git clone https://gitlab.com/ubports/development/core/qtmir.git
cd qtmir && git checkout <commit matching 0.7.2>
# apply the patch (including the §2.3 changes)
patch -p1 < /path/to/qtmir-nubia-screen-mode.patch
dpkg-buildpackage -b -uc -us -j$(nproc)
```

Output: `../qtmir-qt5-mir1_0.7.2+0~*.deb`

Note: running arm64 in Docker on x86_64 needs `--platform linux/arm64` + binfmt (qemu); compilation is slower
but feasible.

### Option C: cross-compilation (not recommended)

Requires an aarch64 sysroot plus cross versions of all Qt/Mir development packages; high maintenance cost.

---

## 4. Installation and verification

### 4.1 Install (device)

```bash
cp -a /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1 \
      /root/libqt5mir1server.so.1.bak-$(date +%Y%m%d-%H%M)
install -m 644 libqt5mir1server.so.1 /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
md5sum /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
systemctl reboot
```

### 4.2 Acceptance checklist

| Item | Command/method | Pass criteria |
|---|---|---|
| Boot is not black | `mirscreencast -m /run/mir_socket -n 1 -w /tmp/f.png`, then inspect pixels | Not all black (max > 0) |
| App startup does not break | `journalctl -b \| grep -c mir_buffer_is_valid` | Still **0** after launching several apps |
| App windows appear | Open Settings/Calculator/Camera/File Manager in turn | All show and touch works |
| Correct display | `mirout` | LVDS enabled/on, DisplayPort disabled/off |
| No failed units | `systemctl --failed`, user-level `--failed` | Both empty |

### 4.3 Rollback

```bash
cp -a /root/libqt5mir1server.so.1.bak-* /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
systemctl reboot
```

---

## 5. Risks and pre-checks

1. **A black screen is an intermittent historical problem**: it also happens occasionally with the stock library
   (recorded 18:20–18:30). Cold boot at least twice before drawing a conclusion.
2. Do not validate with `restart lightdm` on the device; historically it breaks the session
   (`mir_buffer_is_valid` fails).
3. Do not install click packages from `/tmp` (the registration is lost on reboot).
4. Before building, confirm that the Build-Depends in `debian/control` match the local noble archive, to avoid
   version drift.
5. Replace only `libqt5mir1server.so.1`, do not upgrade the whole qtmir package (which could pull in a new mir and
   break the Nubia patch).

---

## 6. Executing option A (UBports CI)

### 6.1 Repository and branch

```bash
# 1. Fork on GitLab: ubports/development/core/qtmir → <your account>/qtmir
git clone git@gitlab.com:<your account>/qtmir.git
cd qtmir
git checkout -b z20-nubia-screen-mode 0.7.2
```

### 6.2 Apply the patch

```bash
# Base patch (CMakeLists / displayconfigurationpolicy / screenscontroller)
patch -p1 < /path/to/ubuntu-touch-port/patches/qtmir-nubia-screen-mode.patch
# Overwrite with the modified implementation files
cp /path/to/ubuntu-touch-port/patches/nubiascreenmode.cpp src/platforms/mirserver/
cp /path/to/ubuntu-touch-port/patches/nubiascreenmode.h  src/platforms/mirserver/
```

### 6.3 Key code fix (resolves the black screen)

The idempotence check in the current `nubiascreenmode.cpp` is **stateless**: if Mir's initial configuration
"looks" like it already matches the target on the first call at boot (the rear panel is already off), it returns 2
and skips the push, but the hardware still needs one explicit push → black first frame.

Make it **stateful** (add to the anonymous namespace in `nubiascreenmode.cpp`):

```cpp
namespace {
bool g_firstApplyDone = false;   // valid only within this process
}
```

In `applyNubiaScreenConfiguration(mg::Display&, controller)`:

```cpp
auto conf = display.configuration();
const int result = applyNubiaScreenConfiguration(*conf, defaultScale());

if (!g_firstApplyDone) {
    // The first call after boot must push explicitly so the greeter's first frame has the right configuration
    if (!conf->valid()) { qWarning() << "..."; return; }
    controller.set_base_configuration(std::move(conf));
    g_firstApplyDone = true;
    qWarning() << "Nubia display configuration applied at session start (first)";
    return;
}

if (result != 1) return;         // afterwards push only when there is a real difference
if (!conf->valid()) { ... }
controller.set_base_configuration(std::move(conf));
```

Key points:
- the first push ignores the return value, so "looks identical" cannot cause a skip
- afterwards the idempotence check still applies (do not push when it returns 2)
- do not treat 2 as boolean true (another possible cause of the idem2 black screen)

### 6.4 Commit and CI

```bash
git add -A && git commit -m "Z20: nubia dual-panel screen mode with stateful idempotent apply"
git push -u origin z20-nubia-screen-mode
```

- Open the fork's **CI/CD → Pipelines**; if it did not start automatically, click **Run pipeline** (branch
  `z20-nubia-screen-mode`)
- UBports qtmir CI produces `qtmir-qt5-mir1_0.7.2+0~<date>*.deb` (arm64)
- Download that deb from the **Artifacts** of the corresponding job

### 6.5 Extract the library and install

Unpacking on macOS:

```bash
ar x qtmir-qt5-mir1_*.deb
tar -xf data.tar.xz ./usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1   # use tar --zstd -xf if it is .zst
md5sum usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
scp -i ~/.ssh/id_z20 usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1 \
    root@192.0.2.10:/root/libqt5mir1server.so.1.new
```

Installing on the device:

```bash
ssh -i ~/.ssh/id_z20 root@192.0.2.10
cp -a /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1 /root/libqt5mir1server.so.1.bak-$(date +%Y%m%d-%H%M)
install -m 644 /root/libqt5mir1server.so.1.new /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
md5sum /usr/lib/aarch64-linux-gnu/libqt5mir1server.so.1
systemctl reboot
```

### 6.6 Acceptance order (mandatory)

1. capture a frame right after boot: `mirscreencast -m /run/mir_socket -n 1 -w /tmp/boot.png`, `max > 0`
2. `journalctl -b | grep -c mir_buffer_is_valid` = 0
3. open Settings/Calculator/Camera/File Manager in turn, re-checking the step 2 count after each one; it must
   stay 0
4. `systemctl --failed` and user-level `--failed` are both empty
5. repeat the cold boot twice (the black screen is intermittent; a single pass does not count)

### 6.7 Handling failures

| Symptom | Diagnosis | Action |
|---|---|---|
| Black screen at boot | The first push still did not happen | Check whether the `g_firstApplyDone` path runs (add qWarning) |
| App startup count > 0 | Idempotence still broken | Print the difference between the configuration `apply_to` received and the snapshot |
| Black screen but count 0 | Display configuration correct but the compositor is black | Capture `mir_buffer_is_valid` and `egl` logs; also check renderer rebuild |
| Nothing starts at all | — | Roll back with `cp -a /root/libqt5mir1server.so.1.bak-* ...` and reboot |

---

## 7. Points to confirm before building

- [ ] After fetching the source, diff `nubiascreenmode.cpp` against `patches/nubiascreenmode.cpp` to determine the
      real caller semantics of the "three-state 0/1/2"
- [ ] Confirm how `apply_to`'s return value is used in the `DisplayConfigurationPolicy` call chain (whether 0/1/2
      is treated as bool)
- [ ] Confirm the ordering between `createScreensController` at boot and the greeter's first frame
- [ ] First produce an **unmodified-logic** 0.7.2 library in CI/container to verify "it builds, it boots, it is not
      black", then add the §2.3 changes and A/B test
