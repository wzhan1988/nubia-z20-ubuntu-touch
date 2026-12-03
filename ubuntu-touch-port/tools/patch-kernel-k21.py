#!/usr/bin/env python3
"""
NX627J: K21 内核 = K19 的 skip_initramfs 旁路 + 「卡点定位」诊断（不写任何块设备）。

依据（#11 的 DDR 日志，tools/edl-code/memory/DDRCS0_0.BIN @0x2ffc0000）：
  [2.819602] EXT4-fs (sda8): mounted filesystem ...
  [2.819612] VFS: Mounted root (ext4 filesystem) readonly on device 8:8.
  之后没有任何 "Freeing unused kernel memory" / "Run /init as init process"，
  但 3~12 秒仍有充电/马达/wakelock 的 delayed work 在跑 ⇒ 内核活着，
  kernel_init 卡在「挂 root 之后、执行 init 之前」。
  [20.256681] msm_watchdog: Watchdog last pet at 0.256239 ⇒ 喂狗的工作项也从 0.256s 起停摆。

本次只做两件事：
  1) 在 kernel_init / prepare_namespace 的每个转折点打 pr_info（NXK A..I、P0..P4），
     日志直接落 printk 环形缓冲（DDR），900e 后从 DDR dump 里读，不碰 cache。
  2) 起一个 kthread，12 秒时若还没走到 init，调用 show_workqueue_state()
     与 show_state_filter(TASK_UNINTERRUPTIBLE)，把「哪个 work 卡住 / 哪些任务不可中断」
     打进同一份日志。

用法: python3 tools/patch-kernel-k21.py <kernel_src_dir>
"""
import re
import subprocess
import sys
import os

SRC = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(
    "~/utwork/downloads/kernel-nx627j")


def run(cmd):
    return subprocess.run(cmd, shell=True, cwd=SRC, capture_output=True, text=True)


def patch(path, edits, must_each=1):
    p = os.path.join(SRC, path)
    s = open(p).read()
    for old, new in edits:
        n = s.count(old)
        if n != must_each:
            raise SystemExit("锚点计数异常 %s: %d (期望 %d)\n---\n%s\n---"
                             % (path, n, must_each, old))
        s = s.replace(old, new)
    open(p, "w").write(s)
    print("已打补丁: %s (%d 处)" % (path, len(edits)))


# 只回滚我们将要改的两个文件；init/initramfs.c 的 skip_initramfs 旁路必须保留
r = run("git checkout init/main.c init/do_mounts.c")
if r.returncode:
    raise SystemExit("git checkout 失败: " + r.stderr)
print("已回滚 init/main.c、init/do_mounts.c")

# 确认 K19 的旁路补丁仍在（否则本轮就变成「跳过 ramdisk」的路径，白跑）
s = open(os.path.join(SRC, "init/initramfs.c")).read()
if "ignoring skip_initramfs" not in s:
    raise SystemExit("init/initramfs.c 的 skip_initramfs 旁路不在，先跑 K19 补丁")
print("确认 init/initramfs.c 旁路存在")

HEAD_CODE = r'''
/* ── NX627J K21 诊断 ─────────────────────────────────────────────── */
static int nxk_reached_init;

static int nxk_watch(void *unused)
{
	msleep(12000);
	if (nxk_reached_init) {
		pr_info("NXK T idle: boot already reached init\n");
		return 0;
	}
	pr_info("NXK T ======== stalled 12s before init ========\n");
	pr_info("NXK T ---- workqueue state (pending work items) ----\n");
	show_workqueue_state();
	pr_info("NXK T ---- uninterruptible tasks ----\n");
	show_state_filter(TASK_UNINTERRUPTIBLE);
	pr_info("NXK T ---- dump end ----\n");
%(panic)s	return 0;
}
/* ────────────────────────────────────────────────────────────────── */
'''

# 第二个参数为 panic 时（K22）：转储结束后立刻 panic，把设备逼进 900e，
# 这样 DDR 里的 printk 环形缓冲才能被 EDM 读出来（#11 已证明 panic → 看门狗 BITE → 900e）。
WANT_PANIC = len(sys.argv) > 2 and sys.argv[2] == "panic"
HEAD_CODE = HEAD_CODE % {"panic":
    ('\tpr_info("NXK T ---- panic for 900e ----\\n");\n'
     '\tpanic("NXK STALL before init");\n') if WANT_PANIC else ""}

MAIN_EDITS = [
    # 1) 在 do_basic_setup() 之后：标记 + 起监视线程
    ("\tdo_basic_setup();\n",
     "\tdo_basic_setup();\n"
     '\tpr_info("NXK A after do_basic_setup\\n");\n'
     '\tkthread_run(nxk_watch, NULL, "nxkwatch");\n'),

    # 2) 打开 /dev/console：先记返回值
    ('\tif (sys_open((const char __user *) "/dev/console", O_RDWR, 0) < 0)\n'
     '\t\tpr_err("Warning: unable to open an initial console.\\n");\n',
     '\t{\n'
     '\t\tlong fd = sys_open((const char __user *) "/dev/console", O_RDWR, 0);\n'
     '\t\tpr_info("NXK B console open fd=%ld\\n", fd);\n'
     '\t\tif (fd < 0)\n'
     '\t\t\tpr_err("Warning: unable to open an initial console.\\n");\n'
     '\t}\n'),

    # 3) sys_access 之前 / prepare_namespace 之后
    ("\tif (sys_access((const char __user *) ramdisk_execute_command, 0) != 0) {\n",
     '\tpr_info("NXK C sys_access(%s)\\n", ramdisk_execute_command);\n'
     "\tif (sys_access((const char __user *) ramdisk_execute_command, 0) != 0) {\n"),
    ("\t\tramdisk_execute_command = NULL;\n\t\tprepare_namespace();\n",
     "\t\tramdisk_execute_command = NULL;\n"
     '\t\tpr_info("NXK D entering prepare_namespace\\n");\n'
     "\t\tprepare_namespace();\n"
     '\t\tpr_info("NXK E prepare_namespace returned\\n");\n'),

    # 4) kernel_init_freeable() 返回
    ("\tkernel_init_freeable();\n",
     "\tkernel_init_freeable();\n"
     '\tpr_info("NXK F kernel_init_freeable returned\\n");\n'),

    # 5) async_synchronize_full 的前后、free_initmem 的前后
    ("\tasync_synchronize_full();\n\tftrace_free_init_mem();\n\tfree_initmem();\n",
     '\tpr_info("NXK G before async_synchronize_full\\n");\n'
     "\tasync_synchronize_full();\n"
     '\tpr_info("NXK H async_synchronize_full done\\n");\n'
     "\tftrace_free_init_mem();\n"
     '\tpr_info("NXK I before free_initmem\\n");\n'
     "\tfree_initmem();\n"
     '\tpr_info("NXK J free_initmem done -> will exec init\\n");\n'
     "\tnxk_reached_init = 1;\n"),
]

MOUNT_EDITS = [
    ("void __init prepare_namespace(void)\n{\n\tint is_floppy;\n",
     "void __init prepare_namespace(void)\n{\n\tint is_floppy;\n"
     '\tpr_info("NXK P0 prepare_namespace enter\\n");\n'),
    ("\tmount_root();\n",
     '\tpr_info("NXK P1 mount_root enter\\n");\n'
     "\tmount_root();\n"
     '\tpr_info("NXK P2 mount_root returned\\n");\n'),
    ('out:\n\tdevtmpfs_mount("dev");\n\tsys_mount(".", "/", NULL, MS_MOVE, NULL);\n\tsys_chroot(".");\n}\n',
     'out:\n'
     '\tpr_info("NXK P3 before devtmpfs_mount\\n");\n'
     '\tdevtmpfs_mount("dev");\n'
     '\tpr_info("NXK P4 devtmpfs mounted\\n");\n'
     '\tsys_mount(".", "/", NULL, MS_MOVE, NULL);\n'
     '\tsys_chroot(".");\n'
     '\tpr_info("NXK P5 prepare_namespace exit\\n");\n'
     "}\n"),
]

p = os.path.join(SRC, "init/main.c")
s = open(p).read()
# 头部插入诊断代码（放在 #include 之后的第一处空行前，确保 sched/debug.h、workqueue.h 可见）
anchor = '#include <linux/sched.h>\n'
if anchor not in s:
    raise SystemExit("找不到 #include <linux/sched.h>")
s = s.replace(anchor, anchor + "#include <linux/sched/debug.h>\n#include <linux/workqueue.h>\n"
                             "#include <linux/delay.h>\n", 1)
open(p, "w").write(s)

# 诊断函数插在 kernel_init 定义之前
p = os.path.join(SRC, "init/main.c")
s = open(p).read()
k = "static int __ref kernel_init(void *unused)"
if s.count(k) != 1:
    raise SystemExit("kernel_init 锚点异常")
s = s.replace(k, HEAD_CODE + "\n" + k)
open(p, "w").write(s)
print("已插入 nxk_watch 诊断函数")

patch("init/main.c", MAIN_EDITS)
patch("init/do_mounts.c", MOUNT_EDITS)

# 自检
s = open(os.path.join(SRC, "init/main.c")).read()
need = ["NXK A after do_basic_setup", "NXK B console open", "NXK C sys_access",
        "NXK D entering prepare_namespace", "NXK E prepare_namespace returned",
        "NXK F kernel_init_freeable returned", "NXK G before async_synchronize_full",
        "NXK H async_synchronize_full done", "NXK I before free_initmem",
        "NXK J free_initmem done", "nxk_watch", "show_workqueue_state", "panic(\"NXK STALL before init\")",
        "show_state_filter"]
missing = [n for n in need if n not in s]
d = open(os.path.join(SRC, "init/do_mounts.c")).read()
missing += [n for n in ["NXK P0", "NXK P1", "NXK P2", "NXK P3", "NXK P4", "NXK P5"]
            if n not in d]
if missing:
    raise SystemExit("自检失败，缺少: %s" % missing)
print("自检通过：main.c 13 个标记、do_mounts.c 6 个标记齐备")
