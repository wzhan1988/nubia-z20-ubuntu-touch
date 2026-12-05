/*
 * Open the vendor HWC2 HAL module and report what it claims to be.
 *
 * This upgrades the prepare step from "the .so file exists" to "the dynamic
 * linker can actually open it and the module header is readable".
 *
 * Build (aarch64, bionic ABI, no libc++ needed):
 *   clang --target=aarch64-linux-android30 -fPIE -O1 -nostdinc \
 *         -isystem <bionic>/include -c ut-hwc-probe.c -o ut-hwc-probe.o
 *   ld.lld -pie --no-undefined --dynamic-linker /system/bin/bootstrap/linker64 \
 *         -e _start crtbegin_dynamic.o ut-hwc-probe.o libc.so libdl.so \
 *         crtend_android.o -o ut-hwc-probe
 *
 * Exit codes: 0 ok, 2 dlopen failed, 3 HMI symbol missing.
 */
#include <dlfcn.h>
#include <stdio.h>

#define TAG_HW_MODULE 0x00100000u

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "/vendor/lib64/hw/hwcomposer.msmnile.so";

    void *h = dlopen(path, RTLD_NOW);
    if (h == 0) {
        printf("ERR dlopen: %s\n", dlerror());
        return 2;
    }

    void *sym = dlsym(h, "HMI");
    if (sym == 0) {
        printf("ERR dlsym: %s\n", dlerror());
        return 3;
    }

    const unsigned char *b = (const unsigned char *)sym;
    unsigned tag = *(const unsigned *)(b + 0);
    unsigned api = *(const unsigned *)(b + 4);
    const char *id = *(const char *const *)(b + 8);
    const char *name = *(const char *const *)(b + 16);

    printf("OK tag=0x%x api=%u.%u id=%s name=%s\n", tag, api >> 16, api & 0xffff,
           id ? id : "?", name ? name : "?");

    if ((tag & 0xffff0000u) != TAG_HW_MODULE) {
        printf("WARN unexpected tag\n");
    }
    return 0;
}
