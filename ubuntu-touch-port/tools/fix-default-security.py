#!/usr/bin/env python3
"""修复 halium check-kernel-config 对 CONFIG_DEFAULT_SECURITY 的破坏。

问题（只有真正编译才暴露）：check-kernel-config 的 CONFIGS_EQ 用
`grep "^CONFIG_DEFAULT_SECURITY"` 做前缀匹配，会把所有 choice 成员
（CONFIG_DEFAULT_SECURITY_SELINUX / _SMACK / _TOMOYO / _DAC / _YAMA）
误判为 "lhs 已设置"，再用 sed `s,^CONFIG_DEFAULT_SECURITY.*,...` 把整个
成员行替换成裸的 `CONFIG_DEFAULT_SECURITY="apparmor"` 字符串行。

后果：.config 里出现多行 CONFIG_DEFAULT_SECURITY="apparmor"，但 choice 成员
CONFIG_DEFAULT_SECURITY_APPARMOR=y 不存在。make 时 silentoldconfig 重新解析
choice，无成员被选中 → 弹交互菜单（串口重定向下 abort）或回退 SELinux。

修复（幂等）：
  1. 删除所有 "CONFIG_DEFAULT_SECURITY=<任意>" 行和 "# CONFIG_DEFAULT_SECURITY was ..." 垃圾行。
  2. 在 SECURITY_APPARMOR=y 前提下，显式写 CONFIG_DEFAULT_SECURITY_APPARMOR=y。
  3. 其余 DEFAULT_SECURITY_* 成员明确置 not set。
  之后 make olddefconfig 会稳定得到 CONFIG_DEFAULT_SECURITY="apparmor" 且自洽。

用法: python3 fix-default-security.py <.config>
"""
import sys

if len(sys.argv) != 2:
    sys.exit("usage: fix-default-security.py <.config>")
p = sys.argv[1]
lines = open(p, encoding="utf-8", errors="surrogateescape").read().splitlines()

out = []
seen_apparmor_member = False
for ln in lines:
    stripped = ln.strip()
    # 丢掉被 check 破坏的裸字符串行与 was 垃圾行
    if stripped.startswith("CONFIG_DEFAULT_SECURITY="):
        continue
    if stripped.startswith("# CONFIG_DEFAULT_SECURITY was "):
        continue
    # 丢掉所有 DEFAULT_SECURITY_* choice 成员行，稍后重建
    if stripped.startswith("CONFIG_DEFAULT_SECURITY_") or \
       stripped.startswith("# CONFIG_DEFAULT_SECURITY_"):
        continue
    out.append(ln)

# 重建 choice：AppArmor 为唯一选中成员
out.append("CONFIG_DEFAULT_SECURITY_APPARMOR=y")
for m in ("SELINUX", "SMACK", "TOMOYO", "DAC", "YAMA"):
    out.append("# CONFIG_DEFAULT_SECURITY_%s is not set" % m)

# 关闭以下 CONFIG（改 not set）：
#  - SPECTRA_CAMERA：UT 下相机本就不可用（docs/IMPLEMENTATION.md 已列为接受的不完美），
#    其 OIS 驱动 OisInter.c 用浮点，与内核 -mgeneral-regs-only 冲突。
#  - NETFILTER_XT_TARGET_DSCP / MATCH_DSCP：halium check 强制开启，但官方树
#    Makefile 引用 xt_DSCP.o 而实际文件是 xt_dscp.c（大小写不一致），
#    virtiofs 下 make 报 "No rule to make target xt_DSCP.o"。DSCP 对启动无关。
#  - NETFILTER_XT_TARGET_HL：与 DSCP 完全同构，Makefile 引用 xt_HL.o 而
#    实际文件是 xt_hl.c（大小写不一致），报 "No rule to make target xt_HL.o"。
#    HL（TTL/Hop Limit 改写）对 Ubuntu Touch 启动无关。
#  - FORTIFY_SOURCE：GCC 13 在老内核上的 fortify 静态检查误报
#    "__bad_copy_to: copy destination size is too small"。
DISABLE = (
    "CONFIG_SPECTRA_CAMERA",
    # 前背板级驱动互相提供符号；仅排除与它们冲突的通用版本。
    "CONFIG_TOUCHSCREEN_GOODIX_GTX8",
    # I2C 是必选 choice 的默认项，必须关闭父选项才能避免 olddefconfig 恢复。
    "CONFIG_TOUCHSCREEN_SYNAPTICS_DSX",
    # 去掉依赖已禁用相机 CCI 的测距驱动及 GSI 调试接口（保留 GSI 本体）。
    "CONFIG_INPUT_STMVL53L1",
    "CONFIG_DEBUG_FS",
    "CONFIG_NETFILTER_XT_TARGET_DSCP",
    "CONFIG_NETFILTER_XT_MATCH_DSCP",
    "CONFIG_NETFILTER_XT_TARGET_HL",
    "CONFIG_IP_NF_TARGET_TTL",
    "CONFIG_IP6_NF_TARGET_HL",
    "CONFIG_NETFILTER_XT_MATCH_RATEEST",
    # 当前源码副本只保留了对应的小写 match，不用它替代独立 target。
    "CONFIG_NETFILTER_XT_TARGET_RATEEST",
    "CONFIG_NETFILTER_XT_TARGET_TCPMSS",
    # 官方树 drivers/nubia/touch 下 goodix_touch / goodix_gtx8_back /
    # goodix_gtx8_front 是同一驱动的三个互斥变体拷贝，函数名完全相同。
    # 三个 config 全 y 时 vmlinux 链接报大量 multiple definition。
    # NX627J 是双屏机，保留 front + back 两个真实控制器，禁用通用旧版。
    "CONFIG_TOUCHSCREEN_GOODIX_GTX8",
    "CONFIG_FORTIFY_SOURCE",
)
final = []
for ln in out:
    stripped = ln.strip()
    matched = False
    for c in DISABLE:
        if stripped == c + "=y" or stripped == c + "=m":
            final.append("# %s is not set" % c)
            matched = True
            break
    if not matched:
        final.append(ln)

open(p, "w", encoding="utf-8", errors="surrogateescape").write("\n".join(final) + "\n")
print("fix-default-security: rebuilt choice APPARMOR=y, disabled %d configs, lines %d->%d" %
      (len(DISABLE), len(lines), len(final)))
