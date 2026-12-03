#!/usr/bin/env python3
"""v4 取证: 基于 v2, 在 first-stage 各节点 echo 到 /dev/kmsg, 末尾主动 exit(2) 触发 900e.
900e memorydump 能读到完整 kmsg(前两轮已验证), 直接看 PID1 跑到哪一步.
"""
import sys
src,dst=sys.argv[1],sys.argv[2]
s=open(src).read(); n=0
def rep(old,new,tag):
    global s,n
    if old not in s: sys.exit("ERROR anchor [%s] not found"%tag)
    s=s.replace(old,new,1); n+=1

# base mounts 后
rep('\tmount -t proc none /proc\n',
    '\tmount -t proc none /proc\n\techo "V4TRACE: base mounts done" >/dev/kmsg 2>/dev/null\n','mounts')
# marker 后
rep('\tchmod 000 /dev/.halium_jumpercable\n',
    '\tchmod 000 /dev/.halium_jumpercable\n\techo "V4TRACE: jumpercable marker done" >/dev/kmsg 2>/dev/null\n','marker')
# mount_userdata / bind mounts + 主动 panic
old='''\tmount_userdata
\tprocess_bind_mounts
fi

# Execute actual init now
exec /sbin/init $@
'''
new='''\techo "V4TRACE: before mount_userdata" >/dev/kmsg 2>/dev/null
\tmount_userdata
\techo "V4TRACE: after mount_userdata rc=$?" >/dev/kmsg 2>/dev/null
\tprocess_bind_mounts
\techo "V4TRACE: after process_bind_mounts rc=$?" >/dev/kmsg 2>/dev/null
\techo "V4TRACE: FORCING PANIC -> 900e" >/dev/kmsg 2>/dev/null
\tsync
\texit 2
fi

# Execute actual init now (DISABLED in v4 forensics)
exec /sbin/init $@
'''
rep(old,new,'tail')
open(dst,"w").write(s)
print("OK anchors=%d bytes %d->%d"%(n,len(open(src).read()),len(s)))
