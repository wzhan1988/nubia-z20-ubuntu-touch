// NX627J initramfs 自验证探针 v4（静态链接，不依赖 shell / busybox / ld.so）
// 作为 boot ramdisk 的 /init 运行。
//
// 判据链条（§0.6：设备侧主动、主机侧唯一解释）：
//   1) 挂载 devtmpfs/sysfs/proc
//   2) 裸写 cache(8:7, 256MiB) 开头留下日志
//   3) 往 misc(8:3, 1MiB) 的 BCB command 写 "bootonce-bootloader"
//   4) sync + reboot(RB_AUTOBOOT)
//   判据：设备【自己】重启进 fastboot（fastboot devices 可见）。
//   原厂 boot 已被本探针替换；若探针未执行，设备只会正常进 Android。
//   辅证：cache 日志里的 NX627JB4 标记（进 fastboot 后先恢复原厂 boot，
//         再 adb reboot edl 用 EDL rs 读回）。
#define _GNU_SOURCE
#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <dirent.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/reboot.h>

#define MAGIC "NX627JB4"
#define CACHE_SECTORS 524288L   // 256 MiB / 512B
#define MISC_SECTORS    2048L   // 1 MiB / 512B

static char buf[65536];
static int blen;
static int logfd = -1;

static void put(const char *s) {
    int n = strlen(s);
    if (blen + n < (int)sizeof(buf) - 2) { memcpy(buf + blen, s, n); blen += n; }
}
static void putf(const char *fmt, ...) {
    char t[512];
    va_list ap; va_start(ap, fmt);
    vsnprintf(t, sizeof t, fmt, ap);
    va_end(ap);
    put(t);
}
static void flush_log(void) {
    if (logfd < 0) return;
    pwrite(logfd, buf, blen, 0);
    fsync(logfd);
}
static long rd_long(const char *path) {
    char t[64] = {0};
    int fd = open(path, O_RDONLY);
    if (fd < 0) return -1;
    int n = read(fd, t, sizeof t - 1);
    close(fd);
    if (n <= 0) return -1;
    return strtol(t, NULL, 10);
}
static void rd_str(const char *path, char *out, int cap) {
    out[0] = 0;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return;
    int n = read(fd, out, cap - 1);
    close(fd);
    if (n < 0) n = 0;
    out[n] = 0;
    for (int i = 0; i < n; i++) if (out[i] == '\n') out[i] = ' ';
}
// ue 中 \n 已转成空格；匹配 "KEY=VAL " 或结尾，避免前缀误匹配
static int has_token(const char *ue, const char *keyval) {
    const char *p = strstr(ue, keyval);
    if (!p) return 0;
    char c = p[strlen(keyval)];
    return c == 0 || c == ' ';
}
// 在 sysfs class/block 下按扇区数 + 可选 PARTNAME 精确找分区
static int find_part(const char *sysdir, long sectors, const char *partname,
                     char *devout, int cap, char *nameout, int namecap) {
    DIR *d = opendir(sysdir);
    if (!d) return 0;
    struct dirent *e;
    while ((e = readdir(d))) {
        if (e->d_name[0] == '.') continue;
        char p[600], szp[600], uep[600];
        snprintf(p, sizeof p, "%s/%s/partition", sysdir, e->d_name);
        struct stat st; if (stat(p, &st) != 0) continue;   // 只认分区
        if (sectors > 0) {
            snprintf(szp, sizeof szp, "%s/%s/size", sysdir, e->d_name);
            if (rd_long(szp) != sectors) continue;
        }
        if (partname) {
            snprintf(uep, sizeof uep, "%s/%s/uevent", sysdir, e->d_name);
            char ue[1024]; rd_str(uep, ue, sizeof ue);
            char kv[64]; snprintf(kv, sizeof kv, "PARTNAME=%s", partname);
            if (!has_token(ue, kv)) continue;
        }
        snprintf(devout, cap, "/nd/%s", e->d_name);
        if (nameout) snprintf(nameout, namecap, "%s", e->d_name);
        closedir(d); return 1;
    }
    closedir(d); return 0;
}

int main(void) {
    mkdir("/nd", 0755); mkdir("/ns", 0755); mkdir("/np", 0755);
    int mr1 = mount("devtmpfs", "/nd", "devtmpfs", 0, "");
    int mr2 = mount("sysfs", "/ns", "sysfs", 0, "");
    int mr3 = mount("proc", "/np", "proc", 0, "");

    char cdev[256]="", mdev[256]="", cname[64]="", mname[64]="";
    int cfound=0, mfound=0;
    if (mr2 == 0) {
        cfound = find_part("/ns/class/block", CACHE_SECTORS, "cache",
                           cdev, sizeof cdev, cname, sizeof cname);
        mfound = find_part("/ns/class/block", MISC_SECTORS, "misc",
                           mdev, sizeof mdev, mname, sizeof mname);
    }
    if (!cfound) { struct stat st;
        const char *c[]={"/nd/sda7","/nd/sdb7",NULL};
        for(int i=0;c[i];i++){ if(stat(c[i],&st)==0){ snprintf(cdev,sizeof cdev,"%s",c[i]); cfound=1; break; } } }
    if (!mfound) { struct stat st;
        const char *c[]={"/nd/sda3","/nd/sdb3",NULL};
        for(int i=0;c[i];i++){ if(stat(c[i],&st)==0){ snprintf(mdev,sizeof mdev,"%s",c[i]); mfound=1; break; } } }
    if (cfound) logfd = open(cdev, O_WRONLY);
    int mfd = mfound ? open(mdev, O_WRONLY) : -1;

    put("###############################################################\n");
    put("# " MAGIC "  ramdisk /init EXECUTED (static ELF, v4)\n");
    put("###############################################################\n");
    putf("--- mount: devtmpfs=%d sysfs=%d proc=%d\n", mr1, mr2, mr3);
    putf("--- cache: %s (%s) fd=%d found=%d\n", cdev, cname, logfd, cfound);
    putf("--- misc : %s (%s) fd=%d found=%d\n", mdev, mname, mfd, mfound);
    char cmd[1024]; rd_str("/np/cmdline", cmd, sizeof cmd);
    putf("--- cmdline: %s\n", cmd);

    put("--- /nd 块设备: ");
    DIR *d = opendir("/nd");
    if (d) { struct dirent *e;
        while ((e = readdir(d))) { struct stat st; char p[600];
            snprintf(p,sizeof p,"/nd/%s",e->d_name);
            if (stat(p,&st)!=0 || !S_ISBLK(st.st_mode)) continue;
            put(e->d_name); put(" "); } closedir(d); }
    put("\n");

    put("--- 分区表(size@512B):\n");
    d = opendir("/ns/class/block");
    if (d) { struct dirent *e;
        while ((e = readdir(d))) { if(e->d_name[0]=='.') continue;
            char p[600]; snprintf(p,sizeof p,"/ns/class/block/%s/partition",e->d_name);
            struct stat st; if(stat(p,&st)!=0) continue;
            char szp[600]; snprintf(szp,sizeof szp,"/ns/class/block/%s/size",e->d_name);
            char uep[600]; snprintf(uep,sizeof uep,"/ns/class/block/%s/uevent",e->d_name);
            char ue[1024]; rd_str(uep,ue,sizeof ue);
            char *pn=strstr(ue,"PARTNAME=");
            putf("    %-8s %10ld %s\n", e->d_name, rd_long(szp), pn?pn:""); }
        closedir(d); }

    put("--- 准备写 BCB 并主动 reboot（判据：设备自己进 fastboot）\n");
    flush_log();

    int bcbok = 0;
    if (mfd >= 0) {
        char bcb[32]; memset(bcb, 0, sizeof bcb);
        strcpy(bcb, "bootonce-bootloader");
        bcbok = (pwrite(mfd, bcb, sizeof bcb, 0) == (ssize_t)sizeof bcb);
        fsync(mfd); close(mfd);
    }
    putf("--- BCB write: %s (fd=%d)\n", bcbok ? "OK" : "FAIL", mfd);
    flush_log();
    sleep(2);
    flush_log();

    put("--- 调用 reboot(RB_AUTOBOOT)\n");
    flush_log();
    sync();
    sleep(1);
    reboot(RB_AUTOBOOT);
    put("--- reboot() 返回了（未生效），永久挂住\n");
    flush_log();
    for (;;) pause();
    return 0;
}
