/* NX627J system-as-root 探针 v6 — freestanding，零 libc，纯 raw syscall（aarch64）
 * 放在 system 分区根 /init，由 bootloader 直接执行（system-as-root）。
 * 关键改进（相对 v5）：设备节点尝试【两条路径】——system-as-root 下内核已把
 *   devtmpfs 挂到 /dev，节点是 /dev/block/sda3(sda7)；同时也自建 /nd 兜底。
 * 执行路径：裸写 cache 标记（辅证） → 写 misc BCB bootonce-bootloader（主判据）
 *   → reboot。判据：设备【自己重启进 fastboot】（§0.6 二值唯一）。
 */
typedef long i64;

static i64 svc(i64 n, i64 a0, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5) {
    register i64 x8 __asm__("x8") = n;
    register i64 x0 __asm__("x0") = a0;
    register i64 x1 __asm__("x1") = a1;
    register i64 x2 __asm__("x2") = a2;
    register i64 x3 __asm__("x3") = a3;
    register i64 x4 __asm__("x4") = a4;
    register i64 x5 __asm__("x5") = a5;
    __asm__ volatile("svc #0" : "+r"(x0)
                     : "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5)
                     : "memory");
    return x0;
}

#define AT_FDCWD    (-100L)
#define SYS_mkdirat 34
#define SYS_mount   40
#define SYS_openat  56
#define SYS_pwrite64 68
#define SYS_close   57
#define SYS_fsync   76
#define SYS_reboot  142
#define SYS_exit    93
#define O_WRONLY    1

static const char s_nd[]    = "/nd";
static const char s_fs[]    = "devtmpfs";
/* misc = 8:3, cache = 8:7；两条候选路径 */
static const char s_misc1[] = "/dev/block/sda3";
static const char s_misc2[] = "/nd/sda3";
static const char s_cache1[] = "/dev/block/sda7";
static const char s_cache2[] = "/nd/sda7";
static const char s_msg[]   = "NX627JB6 system /init executed\n";
static const char s_bcb[32] = "bootonce-bootloader";

/* 往一个路径写；返回 fd>=0 表示成功 */
static i64 try_write(const char *path, const char *buf, i64 len) {
    i64 f = svc(SYS_openat, AT_FDCWD, (i64)path, O_WRONLY, 0, 0, 0);
    if (f >= 0) {
        svc(SYS_pwrite64, f, (i64)buf, len, 0, 0, 0);
        svc(SYS_fsync, f, 0, 0, 0, 0, 0);
        svc(SYS_close, f, 0, 0, 0, 0, 0);
    }
    return f;
}

void _start(void) {
    /* 兜底：若 /dev 未挂 devtmpfs，自建 /nd */
    svc(SYS_mkdirat, AT_FDCWD, (i64)s_nd, 0755, 0, 0, 0);
    svc(SYS_mount, (i64)s_fs, (i64)s_nd, (i64)s_fs, 0, (i64)"", 0);

    /* 辅证：cache 写标记（两条路径都试） */
    try_write(s_cache1, s_msg, sizeof(s_msg) - 1);
    try_write(s_cache2, s_msg, sizeof(s_msg) - 1);

    /* 主判据：misc 写 BCB（两条路径都试，任一成功即可让 ABL 进 fastboot） */
    try_write(s_misc1, s_bcb, 32);
    try_write(s_misc2, s_bcb, 32);

    /* reboot(RB_AUTOBOOT) */
    svc(SYS_reboot, 0xfee1deadL, 0x28121969L, 0x01234567L, 0, 0, 0);
    svc(SYS_exit, 0, 0, 0, 0, 0, 0);
    for (;;) { }
}
