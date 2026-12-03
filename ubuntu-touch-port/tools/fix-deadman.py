#!/usr/bin/env python3
# 兜底线程：60s 时落盘一次然后退出，不 panic、不挂死（避免成功启动被冻结）
P = "/home/user.guest/utwork/downloads/kernel-nx627j/init/main.c"
s = open(P).read()
old = '''	msleep(60000);
	nxk_dump("M9 deadman-60s");
	for (;;)
		msleep(1000);
	return 0;'''
new = '''	msleep(60000);
	nxk_dump("M9 deadman-60s");
	return 0;'''
n = s.count(old)
s = s.replace(old, new)
open(P, "w").write(s)
print("deadman patched:", n)
print("含 panic(", s.count('panic("NXDBG'))
