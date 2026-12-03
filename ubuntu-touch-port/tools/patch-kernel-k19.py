#!/usr/bin/env python3
"""
NX627J K19: 内核「持久化启动日志」第三版 —— 目标是让盲区自证，不再赌。

相对 K18（#18）的三处改动，都是针对「#18 一行都没写出来」的排查：

  1. 写盘不再依赖 devtmpfs：自己 sys_mknod 造 `/nxblk`(b 8:7) 再 filp_open。
     K18 先 sys_mount("devtmpfs") 再读 /nxmnt/sda7；mount 失败或 sda7 还没
     probe 出来就完全无声。mknod+open 只剩「块设备存在」一个前提，而「能否
     open」正好是我们可以轮询的判据。
  2. 等待判据从 sys_access 改为「open 成功」，M1 预算 120 s（UFS 扫描可能异步
     到 initcalls 结束后才完成），M3 30 s，M9 10 s。
  3. 若到 M3（exec /init 之前）仍一次都没写成功，就 panic("NXK blind")：
     PANIC_TIMEOUT=-1 + FORCE_WDOG_BITE_ON_PANIC=y ⇒ 看门狗在 ~20 s 后咬成
     900e，设备**自己**停在可读状态。于是三种结果互斥且都由设备侧主动产生：
       · 出现 900e        => 内核活到 initcalls 之后，只是写盘通道不通
       · cache 里有 NXK   => 日志通道打通
       · 既无 900e 也无 NXK => 卡在某个 initcall 里

先在内核树里 `git checkout init/main.c`，再跑本脚本。
"""
import sys

PATH = sys.argv[1] if len(sys.argv) > 1 else \
    "/home/user.guest/utwork/downloads/kernel-nx627j/init/main.c"
s = open(PATH).read()
orig = len(s)

if "NXK_BASE" in s:
    print("already patched")
    sys.exit(0)
if "nxk_dump" in s or "NXDBG" in s:
    print("FAIL: main.c 仍带旧补丁，请先 git checkout init/main.c")
    sys.exit(1)


def rep(old, new, count=1):
    global s
    n = s.count(old)
    if n != count:
        print("FAIL: 锚点命中 %d 次（需 %d）: %r" % (n, count, old[:70]))
        sys.exit(1)
    s = s.replace(old, new)


for h in ("linux/fs.h", "linux/uaccess.h", "linux/kdev_t.h", "linux/stat.h", "linux/delay.h"):
    inc = "#include <%s>\n" % h
    if inc not in s:
        rep("#include <linux/kmod.h>\n", "#include <linux/kmod.h>\n" + inc, 1)

rep("static char *ramdisk_execute_command;\n",
    "static char *ramdisk_execute_command;\n"
    "void nxk_dump(const char *tag, unsigned int budget_ms);\n"
    "int nxk_ok(void);\n", 1)

CODE = r'''
/* ------------------------------------------------------------------ */
/* NX627J debug: persist the kernel log to cache (sda7 = 8:7) directly. *
 * No devtmpfs, no udev, no userspace. Slots live at 4 MiB..12 MiB;     *
 * the ramdisk logger uses offset 0, so the two never collide.          */
#define NXK_BASE	((loff_t)0x400000)
#define NXK_SLOT	((loff_t)0x80000)
#define NXK_NSLOT	16
#define NXK_BUF		(480 * 1024)
#define NXK_NODE	"/nxblk"
#define NXK_KMSG	"/nxkmsg"
#define NXK_CACHE_DEV	MKDEV(8, 7)	/* /dev/block/sda7, 实测映射 */
#define NXK_KMSG_DEV	MKDEV(1, 11)	/* /dev/kmsg */

static unsigned int nxk_slot;
static int nxk_wrote;
static DEFINE_MUTEX(nxk_lock);

static long nxk_sys_mknod(void)
{
	mm_segment_t oldfs;
	long r;

	oldfs = get_fs();
	set_fs(KERNEL_DS);
	r = sys_mknod((const char __user *)(void *)NXK_NODE,
		      S_IFBLK | 0600, new_encode_dev(NXK_CACHE_DEV));
	set_fs(oldfs);
	return r;
}

static void nxk_mknod_char(void)
{
	mm_segment_t oldfs;

	oldfs = get_fs();
	set_fs(KERNEL_DS);
	sys_mknod((const char __user *)(void *)NXK_KMSG,
		  S_IFCHR | 0400, new_encode_dev(NXK_KMSG_DEV));
	set_fs(oldfs);
}

/* 轮询「能否打开」——这就是「UFS 的 sda7 是否已就绪」的唯一判据 */
static struct file *nxk_open_cache(unsigned int budget_ms)
{
	struct file *f;
	unsigned int waited = 0;

	nxk_sys_mknod();		/* EEXIST 无害 */
	for (;;) {
		f = filp_open(NXK_NODE, O_WRONLY | O_DSYNC, 0);
		if (!IS_ERR(f))
			return f;
		if (waited >= budget_ms)
			return NULL;
		msleep(500);
		waited += 500;
	}
}

int nxk_ok(void)
{
	return nxk_wrote;
}

void nxk_dump(const char *tag, unsigned int budget_ms)
{
	struct file *fk, *fb;
	char *buf;
	char hdr[192];
	loff_t pos, w;
	long n, total = 0;
	int hl;

	mutex_lock(&nxk_lock);
	if (nxk_slot >= NXK_NSLOT)
		goto out;

	fb = nxk_open_cache(budget_ms);
	if (!fb) {
		pr_err("NXK: %s: cache device not openable within %u ms\n",
		       tag, budget_ms);
		goto out;
	}

	buf = vmalloc(NXK_BUF);
	if (!buf) {
		filp_close(fb, NULL);
		goto out;
	}

	/* /dev/kmsg 是字符设备 1:11。M1 时 devtmpfs 还没挂，/dev/kmsg 不存在，
	 * 所以这里同样自己造节点，才能拿到完整 kmsg 而不是只写一个空头。
	 * O_NONBLOCK 必须有：否则 devkmsg_read() 会无限等待新日志（K18 的教训）。 */
	nxk_mknod_char();
	fk = filp_open(NXK_KMSG, O_RDONLY | O_NONBLOCK, 0);
	if (!IS_ERR(fk)) {
		pos = 0;
		while (total < NXK_BUF - 4096) {
			n = kernel_read(fk, buf + total, 4096, &pos);
			if (n <= 0)
				break;
			total += n;
		}
		filp_close(fk, NULL);
	} else {
		pr_err("NXK: %s: open kmsg failed %ld\n", tag, PTR_ERR(fk));
	}

	w = NXK_BASE + nxk_slot * NXK_SLOT;
	hl = snprintf(hdr, sizeof(hdr),
		      "\n===NXK %s slot=%u kmsg=%ld===\n", tag, total);
	n = kernel_write(fb, hdr, hl, &w);
	if (n == hl && total > 0)
		kernel_write(fb, buf, total, &w);
	vfs_fsync(fb, 1);
	filp_close(fb, NULL);
	if (n == hl) {
		nxk_wrote = 1;
		nxk_slot++;
	}
	pr_info("NXK: %s: hdr=%ld kmsg=%ld slot=%u ok=%d\n",
		tag, n, total, nxk_slot, nxk_wrote);
	vfree(buf);
out:
	mutex_unlock(&nxk_lock);
}

/* 兜底：boot 若始终到不了健康用户态，最后几张快照仍能指出停在哪 */
static int nxdbg_deadman(void *unused)
{
	int i;

	for (i = 0; i < 10; i++) {
		msleep(60000);
		nxk_dump(i == 0 ? "M9 t+60s" : "M9 periodic", 10000);
	}
	return 0;
}
/* ------------------------------------------------------------------ */

'''

rep("static noinline void __init kernel_init_freeable(void)\n{\n",
    CODE.lstrip("\n") + "static noinline void __init kernel_init_freeable(void)\n{\n", 1)

rep("\tdo_basic_setup();\n",
    "\tdo_basic_setup();\n"
    "\n"
    "\t/* NX627J debug: periodic kmsg snapshots to cache */\n"
    "\tkthread_run(nxdbg_deadman, NULL, \"nxdbgwd\");\n"
    "\tnxk_dump(\"M1 after-initcalls\", 120000);\n", 1)

rep("\tif (sys_access((const char __user *) ramdisk_execute_command, 0) != 0) {\n"
    "\t\tramdisk_execute_command = NULL;\n"
    "\t\tprepare_namespace();\n"
    "\t}\n",
    "\tif (sys_access((const char __user *) ramdisk_execute_command, 0) != 0) {\n"
    "\t\tpr_info(\"NXK: no %s in initramfs -> prepare_namespace()\\n\",\n"
    "\t\t\t ramdisk_execute_command);\n"
    "\t\tramdisk_execute_command = NULL;\n"
    "\t\tprepare_namespace();\n"
    "\t\tnxk_dump(\"M4 after-prepare-namespace\", 30000);\n"
    "\t} else {\n"
    "\t\tpr_info(\"NXK: %s present in initramfs\\n\",\n"
    "\t\t\t ramdisk_execute_command);\n"
    "\t}\n"
    "\tnxk_dump(\"M3 pre-init\", 30000);\n"
    "\t/* 一次都没写成功 => 内核活着但全盲；panic 让看门狗把设备咬成 900e，\n"
    "\t * 这样「活着」这件事本身就是设备侧可读的证据（见文件头）。 */\n"
    "\tif (!nxk_ok()) {\n"
    "\t\tpr_emerg(\"NXK: blind at pre-init, panicking for 900e\\n\");\n"
    "\t\tpanic(\"NXK blind: cache not writable, no log channel\");\n"
    "\t}\n", 1)

rep("\t\tpr_err(\"Failed to execute %s (error %d)\\n\",\n"
    "\t\t       ramdisk_execute_command, ret);\n",
    "\t\tpr_err(\"Failed to execute %s (error %d)\\n\",\n"
    "\t\t       ramdisk_execute_command, ret);\n"
    "\t\tnxk_dump(\"M5 exec-failed\", 30000);\n", 1)

rep("\tpanic(\"No working init found.",
    "\tnxk_dump(\"M6 no-working-init\", 30000);\n\tpanic(\"No working init found.", 1)

open(PATH, "w").write(s)
print("patched %s  +%d bytes" % (PATH, len(s) - orig))
for tag in ('"M1 after', '"M3 pre-init', '"M4 after', '"M5 exec', '"M6 no-work', '"M9 '):
    print("  %-14s x%d" % (tag, s.count(tag)))
print("  mknod-based writer:", "sys_mknod" in s)
print("  panic-if-blind    :", "NXK blind" in s)
print("  O_NONBLOCK on kmsg:", "O_RDONLY | O_NONBLOCK" in s)
