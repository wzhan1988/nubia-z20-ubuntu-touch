#!/usr/bin/env python3
# 修正 4.14 树里的 syscall 包装名：ksys_mkdir/ksys_mount -> sys_mkdir/sys_mount
P = "/home/user.guest/utwork/downloads/kernel-nx627j/init/main.c"
s = open(P).read()

old_mk = '\tksys_mkdir("/nxmnt", 0755);'
new_mk = '\tsys_mkdir((const char __user *)(void *)"/nxmnt", 0755);'

old_mt = '\tksys_mount("devtmpfs", "/nxmnt", "devtmpfs", 0, NULL);'
new_mt = ('\tsys_mount((char __user *)(void *)"devtmpfs",\n'
          '\t\t  (char __user *)(void *)"/nxmnt",\n'
          '\t\t  (char __user *)(void *)"devtmpfs", 0, NULL);')

n1 = s.count(old_mk)
n2 = s.count(old_mt)
s = s.replace(old_mk, new_mk).replace(old_mt, new_mt)
open(P, "w").write(s)
print("replaced mkdir=%d mount=%d" % (n1, n2))
print("remaining ksys_:", s.count("ksys_"))
