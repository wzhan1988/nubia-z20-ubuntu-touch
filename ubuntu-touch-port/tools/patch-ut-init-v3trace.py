#!/usr/bin/env python3
"""v3 取证: 在 v2 基础上给 /init 加阶段落盘 hook, PID1 每步写到 cache 分区.
rootfs 只读 => shell 变量累积日志 + printf|dd 裸写 cache 起始(256MiB分区按size=524288定位).
"""
import sys
src,dst=sys.argv[1],sys.argv[2]
s=open(src).read(); n=0
def rep(old,new,tag):
    global s,n
    if old not in s: sys.exit("ERROR anchor [%s] not found"%tag)
    s=s.replace(old,new,1); n+=1

# 1) logger 定义 + 找cache + 第一条log, 插在 kmsg guard 之后, echo 之前
anchor1='\tif [ -w /dev/kmsg ]; then\n\t\texec 1>/dev/kmsg 2>&1\n\tfi\n\n\techo "<< Ubuntu Touch first stage init >>"\n'
ins1=('\tif [ -w /dev/kmsg ]; then\n\t\texec 1>/dev/kmsg 2>&1\n\tfi\n\n'
      '\t# === NX627J v3: PID1 stage trace -> cache (ro rootfs: var + raw dd) ===\n'
      '\t_NX_CACHE=""\n\t_NX_BUF=""\n\t_nx_log() {\n'
      '\t\t_NX_BUF="${_NX_BUF}$1\\n"\n'
      '\t\t[ -n "$_NX_CACHE" ] || return 0\n'
      '\t\tprintf \'NX627JLOG1\\n%s\' "$_NX_BUF" 2>/dev/null | dd of="$_NX_CACHE" bs=4096 conv=notrunc 2>/dev/null || true\n'
      '\t\tsync 2>/dev/null || true\n\t}\n'
      '\tfor _b in /sys/class/block/sd* /sys/class/block/mmcblk0p*; do\n'
      '\t\t[ -f "$_b/size" ] || continue\n'
      '\t\t[ "$(cat "$_b/size" 2>/dev/null)" = "524288" ] && { _NX_CACHE="/dev/$(basename "$_b")"; break; }\n'
      '\tdone\n'
      '\t_nx_log "V3TRACE: entered first-stage, cache=$_NX_CACHE"\n\n'
      '\techo "<< Ubuntu Touch first stage init >>"\n')
rep(anchor1,ins1,'logger')

# 2) 关键节点插桩
rep('\techo "<< Ubuntu Touch first stage init >>"\n',
    '\techo "<< Ubuntu Touch first stage init >>"\n\t_nx_log "V3TRACE: after kmsg guard"\n','echo')
rep('\tmount -t proc none /proc\n',
    '\tmount -t proc none /proc\n\t_nx_log "V3TRACE: base mounts done"\n','mounts')
rep('\tchmod 000 /dev/.halium_jumpercable\n',
    '\tchmod 000 /dev/.halium_jumpercable\n\t_nx_log "V3TRACE: jumpercable marker done"\n','marker')
rep('\tmount_userdata\n\tprocess_bind_mounts\nfi\n',
    '\t_nx_log "V3TRACE: before mount_userdata"\n'
    '\tmount_userdata\n\t_nx_log "V3TRACE: after mount_userdata rc=$?"\n'
    '\tprocess_bind_mounts\n\t_nx_log "V3TRACE: after process_bind_mounts rc=$?"\nfi\n','userdata')
rep('\n# Execute actual init now\nexec /sbin/init $@\n',
    '\n# Execute actual init now\n_nx_log "V3TRACE: before exec systemd (out of first-stage block)"\nexec /sbin/init $@\n','exec')

open(dst,"w").write(s)
print("OK anchors=%d bytes %d->%d"%(n,len(open(src).read()),len(s)))
