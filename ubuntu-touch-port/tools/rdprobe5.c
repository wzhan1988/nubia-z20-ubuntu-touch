/* NX627J ramdisk 探针 v5 — freestanding，零 libc，纯 raw syscall（aarch64）
 * 目的：排除 glibc 2.39 静态二进制在 4.14 内核上的兼容性问题。
 * 执行路径最短：mkdir /nd → mount devtmpfs → 裸写 cache 标记 → 写 misc BCB → reboot
 * 判据：设备自己进 fastboot；辅证：cache 里 NX627JB5 标记。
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

#define AT_FDCWD      (-100L)
#define SYS_mkdirat   34
#define SYS_mount     40
#define SYS_openat    56
#define SYS_pwrite64  68
#define SYS_close     57
#define SYS_fsync     76
#define SYS_reboot    142
#define SYS_exit      93
#define O_WRONLY      1

static const char s_nd[]   = "/nd";
static const char s_fs[]   = "devtmpfs";
static const char s_d3[]   = "/nd/sda3";   /* misc  8:3  */
static const char s_d7[]   = "/nd/sda7";   /* cache 8:7  */
static const char s_msg[]  = "NX627JB5 freestanding /init executed\n";
static const char s_bcb[32] = "bootonce-bootloader";

void _start(void) {
    /* /nd 目录 + devtmpfs；即使失败也继续尝试固定节点 */
    svc(SYS_mkdirat, AT_FDCWD, (i64)s_nd, 0755, 0, 0, 0);
    svc(SYS_mount, (i64)s_fs, (i64)s_nd, (i64)s_fs, 0, (i64)"", 0);

    /* 裸写 cache 标记（辅证） */
    i64 f7 = svc(SYS_openat, AT_FDCWD, (i64)s_d7, O_WRONLY, 0, 0, 0);
    if (f7 >= 0) {
        svc(SYS_pwrite64, f7, (i64)s_msg, sizeof(s_msg) - 1, 0, 0, 0);
        svc(SYS_fsync, f7, 0, 0, 0, 0, 0);
        svc(SYS_close, f7, 0, 0, 0, 0, 0);
    }

    /* 写 misc BCB：bootonce-bootloader → ABL 应进 fastboot（主判据） */
    i64 f3 = svc(SYS_openat, AT_FDCWD, (i64)s_d3, O_WRONLY, 0, 0, 0);
    if (f3 >= 0) {
        svc(SYS_pwrite64, f3, (i64)s_bcb, 32, 0, 0, 0);
        svc(SYS_fsync, f3, 0, 0, 0, 0, 0);
        svc(SYS_close, f3, 0, 0, 0, 0, 0);
    }

    /* reboot(RB_AUTOBOOT) with LINUX_REBOOT_MAGIC1/2 */
    svc(SYS_reboot, 0xfee1deadL, 0x28121969L, 0x01234567L, 0, 0, 0);
    svc(SYS_exit, 0, 0, 0, 0, 0, 0);
    for (;;) { }
}
