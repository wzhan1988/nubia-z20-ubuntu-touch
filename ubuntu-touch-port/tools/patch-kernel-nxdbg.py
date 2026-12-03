#!/usr/bin/env python3
"""
给 NX627J 诊断内核打补丁：把完整 kmsg 从内核态直接写进 cache 分区。

动机（2026-12-04）：
  #12 之后所有版本都卡 logo、无 900e、USB 静默。原因不是内核没跑，而是
  panic() 会 smp_send_stop() 停掉全部 CPU，而本内核没有高通 crash-dump 钩子，
  所以 panic 既不进 900e 也不重启 —— 取证通道彻底断掉。
  改为内核自己在关键点把 /dev/kmsg 写到 sda7，与 panic/900e/用户态全部解耦。

用法（在虚拟机内）：
  python3 /mnt/ut-port/tools/patch-kernel-nxdbg.py
"""
import sys

P = "/home/user.guest/utwork/downloads/kernel-nx627j/init/main.c"
s = open(P).read()
orig_len = len(s)

# 1) 需要的头文件
for h in ("linux/fs.h", "linux/uaccess.h"):
    inc = "#include <%s>" % h
    if inc not in s:
        s = s.replace("#include <linux/kmod.h>\n",
                      "#include <linux/kmod.h>\n" + inc + "\n", 1)

# 2) 前置声明（kernel_init 在实现之前就调用它）
if "void nxk_dump(const char *tag);" not in s:
    a = "static char *ramdisk_execute_command;\n"
    assert s.count(a) == 1, "ramdisk_execute_command decl not found"
    s = s.replace(a, a + "void nxk_dump(const char *tag);\n", 1)

IMPL = r'''/*
 * NX627J debug: dump the whole kernel log to the cache partition from kernel
 * space. Independent of userspace, of any init script, of panic() and of the
 * 900e path. This kernel has no Qualcomm crash-dump hook, so panic() stops all
 * CPUs via smp_send_stop() and leaves the bootloader logo on screen forever.
 */
void nxk_dump(const char *tag)
{
	struct file *fk, *fb;
	mm_segment_t oldfs;
	char *buf;
	char hdr[160];
	loff_t pos, w;
	int n, total = 0, hl;

	ksys_mkdir("/nxmnt", 0755);
	ksys_mount("devtmpfs", "/nxmnt", "devtmpfs", 0, NULL);

	buf = vmalloc(192 * 1024);
	if (!buf)
		return;

	oldfs = get_fs();
	set_fs(KERNEL_DS);

	fk = filp_open("/nxmnt/kmsg", O_RDONLY, 0);
	if (!IS_ERR(fk)) {
		pos = 0;
		while (total < 184 * 1024) {
			n = kernel_read(fk, buf + total, 4096, &pos);
			if (n <= 0)
				break;
			total += n;
		}
		filp_close(fk, NULL);
	}

	fb = filp_open("/nxmnt/sda7", O_WRONLY | O_CREAT, 0);
	if (!IS_ERR(fb)) {
		w = 0;
		hl = snprintf(hdr, sizeof(hdr), "\n===NXK %s kmsg=%d===\n",
			      tag, total);
		kernel_write(fb, hdr, hl, &w);
		if (total > 0)
			kernel_write(fb, buf, total, &w);
		filp_close(fb, NULL);
	}

	set_fs(oldfs);
	vfree(buf);
}

'''

anchor2 = "static noinline void __init kernel_init_freeable(void)\n{\n"
if "void nxk_dump(const char *tag)\n{" not in s:
    assert s.count(anchor2) == 1, "kernel_init_freeable not found once"
    s = s.replace(anchor2, IMPL + anchor2, 1)

# 3) 兜底定时器：先落盘再静默挂起，绝不 panic
old_dm = '''	msleep(60000);
	panic("NXDBG: boot stuck 60s without reaching userspace");
	return 0;'''
new_dm = '''	msleep(60000);
	nxk_dump("M9 deadman-60s");
	for (;;)
		msleep(1000);
	return 0;'''
if old_dm in s:
    s = s.replace(old_dm, new_dm, 1)

# 4) /init 检查点：先落盘
old_ck = '\t\tlong nxr = sys_access((const char __user *) ramdisk_execute_command, 0);'
new_ck = ('\t\tlong nxr;\n\n'
          '\t\tnxk_dump("M3 init-check");\n'
          '\t\tnxr = sys_access((const char __user *) ramdisk_execute_command, 0);')
if old_ck in s:
    s = s.replace(old_ck, new_ck, 1)

# 5) prepare_namespace 返回后再落盘
old_pn = '\t\t\tpr_info("NXDBG: prepare_namespace() returned\\n");'
new_pn = ('\t\t\tpr_info("NXDBG: prepare_namespace() returned\\n");\n'
          '\t\t\tnxk_dump("M4 after-prepare-namespace");')
if old_pn in s:
    s = s.replace(old_pn, new_pn, 1)

# 6) exec 失败时落盘
old_ex = '''		pr_err("Failed to execute %s (error %d)\\n",
		       ramdisk_execute_command, ret);'''
new_ex = old_ex + '\n\t\tnxk_dump("M5 exec-failed");'
if old_ex in s:
    s = s.replace(old_ex, new_ex, 1)

# 7) 最终 "No working init found" 之前落盘
old_p = '\tpanic("No working init found.'
new_p = '\tnxk_dump("M6 no-working-init");\n\tpanic("No working init found.'
if old_p in s:
    s = s.replace(old_p, new_p, 1)

open(P, "w").write(s)
print("patched %s  +%d bytes" % (P, len(s) - orig_len))
for tag in ("nxk_dump(\"M3", "nxk_dump(\"M4", "nxk_dump(\"M5",
            "nxk_dump(\"M6", "nxk_dump(\"M9"):
    print("  %-18s x%d" % (tag, s.count(tag)))
