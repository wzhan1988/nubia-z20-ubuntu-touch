// NX627J initramfs 探针（静态链接，不依赖 shell / busybox / ld.so）
// 作为 boot ramdisk 的 /init 运行。
// 行为：收集信息 → 裸写 cache 分区偏移 0 → 每 5 秒刷新心跳 → 永久挂住。
// 判据：cache 里出现 "NX627JB1" 就说明内核确实执行了 ramdisk 的 /init。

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

// 在 /sys/class/block 下按扇区数找分区
static int find_part(const char *sysdir, long sectors, char *devout, int cap) {
    DIR *d = opendir(sysdir);
    if (!d) return 0;
    struct dirent *e;
    while ((e = readdir(d))) {
        if (e->d_name[0] == '.') continue;
        char p[512], szp[512], uep[512];
        snprintf(p, sizeof p, "%s/%s/partition", sysdir, e->d_name);
        struct stat st;
        if (stat(p, &st) != 0) continue;            // 只认分区
        snprintf(szp, sizeof szp, "%s/%s/size", sysdir, e->d_name);
        long s = rd_long(szp);
        if (s != sectors) continue;
        snprintf(uep, sizeof uep, "%s/%s/uevent", sysdir, e->d_name);
        char ue[512]; rd_str(uep, ue, sizeof ue);
        if (ue[0] && !strstr(ue, "PARTNAME=cache")) {
            // 有 uevent 但名字不是 cache，继续（除非没有 uevent 可读）
        }
        snprintf(devout, cap, "/nd/%s", e->d_name);
        closedir(d);
        return 1;
    }
    closedir(d);
    return 0;
}

int main(int argc, char **argv) {
    (void)argc; (void)argv;

    mkdir("/nd", 0755);
    mkdir("/ns", 0755);
    mkdir("/np", 0755);

    int mr1 = mount("devtmpfs", "/nd", "devtmpfs", 0, "");
    int mr2 = mount("sysfs", "/ns", "sysfs", 0, "");
    int mr3 = mount("proc", "/np", "proc", 0, "");

    char dev[256] = "";
    int found = 0;
    if (mr2 == 0) {
        found = find_part("/ns/class/block", 524288, dev, sizeof dev);   // cache 256MiB
    }
    if (!found) {
        // 退路：直接试固定名字
        const char *cand[] = {"/nd/sda7", "/nd/sdb7", "/nd/sdc7", NULL};
        for (int i = 0; cand[i]; i++) {
            struct stat st;
            if (stat(cand[i], &st) == 0) { snprintf(dev, sizeof dev, "%s", cand[i]); found = 1; break; }
        }
    }
    if (found) logfd = open(dev, O_WRONLY);

    put("###############################################################\n");
    put("# NX627JB1  ramdisk /init EXECUTED (static elf)\n");
    put("###############################################################\n");
    putf("--- mount: devtmpfs=%d sysfs=%d proc=%d\n", mr1, mr2, mr3);
    putf("--- logdev: %s (fd=%d) found=%d\n", dev, logfd, found);

    char cmd[1024];
    rd_str("/np/cmdline", cmd, sizeof cmd);
    putf("--- cmdline: %s\n", cmd);

    put("--- /nd 设备节点:\n");
    DIR *d = opendir("/nd");
    if (d) {
        struct dirent *e; put("    ");
        while ((e = readdir(d))) {
            struct stat st;
            char p[512]; snprintf(p, sizeof p, "/nd/%s", e->d_name);
            if (stat(p, &st) != 0) continue;
            if (!S_ISBLK(st.st_mode)) continue;
            put(e->d_name); put(" ");
        }
        closedir(d); put("\n");
    }

    put("--- 分区容量:\n");
    d = opendir("/ns/class/block");
    if (d) {
        struct dirent *e;
        while ((e = readdir(d))) {
            if (e->d_name[0] == '.') continue;
            char p[512]; snprintf(p, sizeof p, "/ns/class/block/%s/partition", e->d_name);
            struct stat st;
            if (stat(p, &st) != 0) continue;
            char szp[512]; snprintf(szp, sizeof szp, "/ns/class/block/%s/size", e->d_name);
            putf("    %s %ld\n", e->d_name, rd_long(szp));
        }
        closedir(d);
    }

    put("--- 现在开始心跳（每 5 秒一次，共 24 次 = 120 秒）\n");
    flush_log();

    for (int i = 1; i <= 24; i++) {
        char line[128];
        int n = snprintf(line, sizeof line, "hb=%d\n", i);
        // 覆盖心跳区（在日志末尾追加，容量足够）
        if (blen + n < (int)sizeof(buf) - 8) { memcpy(buf + blen, line, n); blen += n; }
        flush_log();
        sleep(5);
    }

    put("--- 心跳完成，仍存活。永久挂住。\n");
    flush_log();
    for (;;) pause();
    return 0;
}
