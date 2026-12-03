#!/usr/bin/env python3
"""
NX627J K18: 内核态「持久化启动日志」补丁（修正版，在虚拟机内运行）。

先在内核树里 `git checkout init/main.c` 恢复原文件，再跑本脚本。

相对上一版（#16/#17）修正的三个会直接导致「静默卡死且无日志」的 bug：
  1. /dev/kmsg 必须以 O_NONBLOCK 打开。阻塞方式读完已有记录后，devkmsg_read() 会
     wait_event_interruptible() 等新日志；PID1 内核态没有信号可打断 => 永久挂住，
     写盘代码永远执行不到（这正是 #16 的现象）。
  2. sys_mkdir()/sys_mount()/sys_access() 传入的是内核态指针，必须 set_fs(KERNEL_DS)，
     否则 getname()/strndup_user() 直接 EFAULT，devtmpfs 根本挂不上。
  3. UFS 的 sd 设备是异步 probe 的，M3 时刻 /nxmnt/sda7 可能还不存在 => 有限等待。

其它改进：
  - 每次快照写到 cache 分区(sda7) 4MiB 起的独立 512KiB 槽位，多次快照互不覆盖；
    ramdisk 侧日志仍在偏移 0，互不干扰。
  - 写完 vfs_fsync，掉电不丢。
  - 去掉 M3 处的死循环（那是 #17 的 M3-halt 实验补丁）。
"""
import sys

PATH = sys.argv[1] if len(sys.argv) > 1 else \
    "/home/user.guest/utwork/downloads/kernel-nx627j/init/main.c"
s = open(PATH).read()
orig = len(s)

if "NXK_BASE" in s:
    print("already patched (K18)")
    sys.exit(0)
if "nxk_dump" in s or "NXDBG" in s:
    print("FAIL: main.c 仍带有旧补丁，请先 git checkout init/main.c")
    sys.exit(1)


def rep(old, new, count=1):
    global s
    n = s.count(old)
    if n != count:
        print("FAIL: 锚点命中 %d 次（需 %d）: %r" % (n, count, old[:70]))
        sys.exit(1)
    s = s.replace(old, new)


# 1) 头文件与前置声明
for h in ("linux/fs.h", "linux/uaccess.h", "linux/mount.h"):
    inc = "#include <%s>\n" % h
    if inc not in s:
        rep("#include <linux/kmod.h>\n", "#include <linux/kmod.h>\n" + inc, 1)

rep("static char *ramdisk_execute_command;\n",
    "static char *ramdisk_execute_command;\n"
    "void nxk_dump(const char *tag);\n", 1)

CODE = r'''
/* ------------------------------------------------------------------ */
/* NX627J debug: persist the kernel log to the cache partition (sda7). *
 * Independent of userspace, of panic() and of the 900e crash-dump path.*
 * Slots live at 4 MiB..12 MiB of sda7; the ramdisk logger uses offset  *
 * 0, so the two never collide.                                        */
#define NXK_BASE	((loff_t)0x400000)
#define NXK_SLOT	((loff_t)0x80000)
#define NXK_NSLOT	16
#define NXK_BUF		(480 * 1024)

static unsigned int nxk_slot;
static int nxk_mounted;
static DEFINE_MUTEX(nxk_lock);

static void nxk_mount(void)
{
	mm_segment_t oldfs;
	int r;

	if (nxk_mounted)
		return;
	/* The strings are kernel pointers: usercopy needs KERNEL_DS. */
	oldfs = get_fs();
	set_fs(KERNEL_DS);
	sys_mkdir((const char __user *)(void *)"/nxmnt", 0755);
	r = sys_mount((char __user *)(void *)"devtmpfs",
		      (char __user *)(void *)"/nxmnt",
		      (char __user *)(void *)"devtmpfs", 0, NULL);
	set_fs(oldfs);
	if (r == 0)
		nxk_mounted = 1;
	else
		pr_err("NXK: mount devtmpfs on /nxmnt failed: %d\n", r);
}

static int nxk_dev_present(void)
{
	mm_segment_t oldfs;
	long r;

	oldfs = get_fs();
	set_fs(KERNEL_DS);
	r = sys_access((const char __user *)(void *)"/nxmnt/sda7", 0);
	set_fs(oldfs);
	return r == 0;
}

void nxk_dump(const char *tag)
{
	struct file *fk, *fb;
	char *buf;
	char hdr[192];
	loff_t pos, w;
	long n, total = 0;
	int hl, tries;

	mutex_lock(&nxk_lock);
	nxk_mount();
	if (!nxk_mounted || nxk_slot >= NXK_NSLOT)
		goto out;

	/* sda* are probed asynchronously and may not exist yet */
	for (tries = 0; tries < 20 && !nxk_dev_present(); tries++)
		msleep(500);
	if (tries == 20) {
		pr_err("NXK: %s: /nxmnt/sda7 never appeared\n", tag);
		goto out;
	}

	buf = vmalloc(NXK_BUF);
	if (!buf)
		goto out;

	/* O_NONBLOCK is mandatory: see file header comment (item 1). */
	fk = filp_open("/nxmnt/kmsg", O_RDONLY | O_NONBLOCK, 0);
	if (!IS_ERR(fk)) {
		pos = 0;
		while (total < NXK_BUF - 4096) {
			n = kernel_read(fk, buf + total, 4096, &pos);
			if (n <= 0)
				break;
			total += n;
		}
		filp_close(fk, NULL);
	}

	fb = filp_open("/nxmnt/sda7", O_WRONLY | O_DSYNC, 0);
	if (IS_ERR(fb)) {
		pr_err("NXK: %s: open sda7 failed %ld\n", tag, PTR_ERR(fb));
		vfree(buf);
		goto out;
	}
	w = NXK_BASE + nxk_slot * NXK_SLOT;
	hl = snprintf(hdr, sizeof(hdr),
		      "\n===NXK %s slot=%u kmsg=%ld===\n", tag, total);
	kernel_write(fb, hdr, hl, &w);
	if (total > 0)
		kernel_write(fb, buf, total, &w);
	vfs_fsync(fb, 1);
	filp_close(fb, NULL);
	pr_info("NXK: %s: wrote kmsg=%ld bytes to cache slot %u\n",
		tag, total, nxk_slot);
	nxk_slot++;
	vfree(buf);
out:
	mutex_unlock(&nxk_lock);
}

/* Periodic snapshots: if boot never reaches a healthy userspace the last
 * ones still show where it stopped. 10 snapshots, one per minute. */
static int nxdbg_deadman(void *unused)
{
	int i;

	for (i = 0; i < 10; i++) {
		msleep(60000);
		nxk_dump(i == 0 ? "M9 t+60s" : "M9 periodic");
	}
	return 0;
}
/* ------------------------------------------------------------------ */

'''

rep("static noinline void __init kernel_init_freeable(void)\n{\n",
    CODE.lstrip("\n") + "static noinline void __init kernel_init_freeable(void)\n{\n", 1)

# 2) 兜底线程在 initcalls 结束后起跑（此前调度器/工作队列尚未完全就绪）
rep("\tdo_basic_setup();\n",
    "\tdo_basic_setup();\n"
    "\n"
    "\t/* NX627J debug: periodic kmsg snapshots to cache */\n"
    "\tkthread_run(nxdbg_deadman, NULL, \"nxdbgwd\");\n"
    "\tnxk_dump(\"M1 after-initcalls\");\n", 1)

# 4) exec 之前打一次，并记录 initramfs 里到底有没有 /init
rep("\tif (sys_access((const char __user *) ramdisk_execute_command, 0) != 0) {\n"
    "\t\tramdisk_execute_command = NULL;\n"
    "\t\tprepare_namespace();\n"
    "\t}\n",
    "\tif (sys_access((const char __user *) ramdisk_execute_command, 0) != 0) {\n"
    "\t\tpr_info(\"NXK: no %s in initramfs -> prepare_namespace()\\n\",\n"
    "\t\t\t ramdisk_execute_command);\n"
    "\t\tramdisk_execute_command = NULL;\n"
    "\t\tprepare_namespace();\n"
    "\t\tnxk_dump(\"M4 after-prepare-namespace\");\n"
    "\t} else {\n"
    "\t\tpr_info(\"NXK: %s present in initramfs\\n\",\n"
    "\t\t\t ramdisk_execute_command);\n"
    "\t}\n"
    "\tnxk_dump(\"M3 pre-init\");\n", 1)

# 5) exec 失败 / 找不到 init
rep("\t\tpr_err(\"Failed to execute %s (error %d)\\n\",\n"
    "\t\t       ramdisk_execute_command, ret);\n",
    "\t\tpr_err(\"Failed to execute %s (error %d)\\n\",\n"
    "\t\t       ramdisk_execute_command, ret);\n"
    "\t\tnxk_dump(\"M5 exec-failed\");\n", 1)

rep("\tpanic(\"No working init found.",
    "\tnxk_dump(\"M6 no-working-init\");\n\tpanic(\"No working init found.", 1)

open(PATH, "w").write(s)
print("patched %s  +%d bytes" % (PATH, len(s) - orig))
for tag in ('"M1 after', '"M3 pre-init', '"M4 after', '"M5 exec', '"M6 no-work', '"M9 '):
    print("  %-14s x%d" % (tag, s.count(tag)))
print("  O_NONBLOCK on kmsg:", "O_RDONLY | O_NONBLOCK" in s)
print("  set_fs(KERNEL_DS)  :", s.count("set_fs(KERNEL_DS)"))
