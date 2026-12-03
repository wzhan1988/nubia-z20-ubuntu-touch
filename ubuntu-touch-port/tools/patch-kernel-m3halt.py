#!/usr/bin/env python3
"""
NX627J 诊断补丁：让内核一到达 M3（kernel_init_freeable 中的 /init 检查点）
就原地挂住，不 exec、不 panic。

目的：制造一个外部可观测的二元判据。
  - M3 到达 => 内核不再推进 => msm 硬件看门狗 20s 后 bark => USB 出现 05c6:900e
  - M3 未到（死在 initcalls / initramfs 解压）=> 看门狗从未被 arm => USB 始终静默

配合极简 ramdisk 使用，可一次性区分：
  A) 内核无法解压任何 initramfs（解压器/内存/config 问题）
  B) 内核能解压，问题出在 5.27MB 的 halium ramdisk 内容
"""
import sys

PATH = "/home/user.guest/utwork/downloads/kernel-nx627j/init/main.c"

MARK = "NX627J M3 halt"

OLD = '''		nxk_dump("M3 init-check");
		nxr = sys_access((const char __user *) ramdisk_execute_command, 0);'''

NEW = '''		nxk_dump("M3 init-check");
		pr_info("NXDBG: M3 reached -- halting PID1, watchdog should bark\\n");
		/* NX627J M3 halt: stop making progress so the hardware watchdog
		 * fires. A 900e on the USB bus therefore proves the kernel got
		 * past initcalls (including initramfs unpacking). */
		for (;;)
			cpu_relax();
		nxr = sys_access((const char __user *) ramdisk_execute_command, 0);'''


def main():
    s = open(PATH).read()
    if MARK in s:
        print("already patched")
        return 0
    n = s.count(OLD)
    if n != 1:
        print("FAIL: anchor count = %d (expected 1)" % n)
        return 1
    s = s.replace(OLD, NEW, 1)
    open(PATH, "w").write(s)
    print("patched ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
