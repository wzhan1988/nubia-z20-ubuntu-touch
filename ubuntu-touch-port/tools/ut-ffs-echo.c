/* NX627J RAM-only USB bulk probe; no shell, storage, or networking. */
#define _DEFAULT_SOURCE
#include <endian.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/usb/functionfs.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#ifdef UT_STREAM
#include <openssl/evp.h>
#ifdef UT_ROOT
#define STREAM_BYTES 921702400u
#define ROOT_SHA "59ac3a7dbc445985f18d79704351952b9a11785384c1e64fee51c0f41765b10b"
#else
#define STREAM_BYTES (8u * 1024u * 1024u)
#endif
#endif

struct endpoints {
    struct usb_interface_descriptor interface;
    struct usb_endpoint_descriptor_no_audio out, in;
} __attribute__((packed));

static struct endpoints endpoints(unsigned int packet)
{
    return (struct endpoints){
        .interface = { .bLength = USB_DT_INTERFACE_SIZE, .bDescriptorType = USB_DT_INTERFACE,
                       .bNumEndpoints = 2, .bInterfaceClass = USB_CLASS_VENDOR_SPEC, .iInterface = 1 },
        .out = { .bLength = USB_DT_ENDPOINT_SIZE, .bDescriptorType = USB_DT_ENDPOINT,
                 .bEndpointAddress = 1, .bmAttributes = USB_ENDPOINT_XFER_BULK, .wMaxPacketSize = htole16(packet) },
        .in = { .bLength = USB_DT_ENDPOINT_SIZE, .bDescriptorType = USB_DT_ENDPOINT,
                .bEndpointAddress = USB_DIR_IN | 2, .bmAttributes = USB_ENDPOINT_XFER_BULK, .wMaxPacketSize = htole16(packet) },
    };
}

static int send_record(int fd, const void *p, size_t size)
{
    ssize_t n;
    do n = write(fd, p, size); while (n < 0 && errno == EINTR);
    return n == (ssize_t)size ? 0 : -1;
}

static int register_ffs(int fd)
{
    struct {
        struct usb_functionfs_descs_head_v2 header;
        __le32 fs_count, hs_count, ss_count;
        struct endpoints fs, hs;
        struct {
            struct usb_interface_descriptor interface;
            struct usb_endpoint_descriptor_no_audio out;
            struct usb_ss_ep_comp_descriptor out_comp;
            struct usb_endpoint_descriptor_no_audio in;
            struct usb_ss_ep_comp_descriptor in_comp;
        } __attribute__((packed)) ss;
    } __attribute__((packed)) desc = {
        .header = { htole32(FUNCTIONFS_DESCRIPTORS_MAGIC_V2), htole32(sizeof desc),
                    htole32(FUNCTIONFS_HAS_FS_DESC | FUNCTIONFS_HAS_HS_DESC | FUNCTIONFS_HAS_SS_DESC) },
        .fs_count = htole32(3), .hs_count = htole32(3), .ss_count = htole32(5),
        .fs = endpoints(64), .hs = endpoints(512),
    };
    struct endpoints ss = endpoints(1024);
    desc.ss.interface = ss.interface;
    desc.ss.out = ss.out;
    desc.ss.in = ss.in;
    desc.ss.out_comp = (struct usb_ss_ep_comp_descriptor){ .bLength = USB_DT_SS_EP_COMP_SIZE,
                                                           .bDescriptorType = USB_DT_SS_ENDPOINT_COMP };
    desc.ss.in_comp = desc.ss.out_comp;
    struct {
        struct usb_functionfs_strings_head header;
        __le16 lang;
        char name[sizeof "NX627J bulk probe"];
    } __attribute__((packed)) strings = {
        .header = { htole32(FUNCTIONFS_STRINGS_MAGIC), htole32(sizeof strings), htole32(1), htole32(1) },
        .lang = htole16(0x0409), .name = "NX627J bulk probe",
    };
    return send_record(fd, &desc, sizeof desc) || send_record(fd, &strings, sizeof strings);
}

static int echo_one(int input, int output)
{
    unsigned char data[32];
    size_t pos = 0;
    while (pos < sizeof data) {
        ssize_t n = read(input, data + pos, sizeof data - pos);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return -1;
        pos += (size_t)n;
    }
    return send_record(output, data, sizeof data);
}

#ifdef UT_STREAM
static int receive_exact(int fd, unsigned char *p, size_t size)
{
    while (size) {
        ssize_t n = read(fd, p, size);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return -1;
        p += n;
        size -= (size_t)n;
    }
    return 0;
}

/* Fixed-size synthetic probe: digest header, 8 MiB payload, then status + digest. */
#ifdef UT_DIAG
static int diagnostic_session(int input, int output, int dir)
{
    static const char *const files[] = {NULL, "ut-diag-runtime", "ut-diag-kernel", "ut-diag-storage", "ut-diag-halium"};
    unsigned char request;
    while (!receive_exact(input, &request, 1)) {
        if (!request) return 0;
        char reply[4096] = {0};
        int fd = request < sizeof files / sizeof files[0] ?
            openat(dir, files[request], O_RDONLY | O_NOFOLLOW | O_NONBLOCK) : -1;
        ssize_t n = fd < 0 ? -1 : read(fd, reply, sizeof reply - 1);
        if (fd >= 0) close(fd);
        if (n <= 0) snprintf(reply, sizeof reply, "ERR unavailable or unknown query\n");
        if (send_record(output, reply, sizeof reply)) return -1;
    }
    return -1;
}
#endif

static int stream_one(int input, int output, int wait_for_boot)
{
#ifndef UT_ROOT
    (void)wait_for_boot;
#endif
    static unsigned char chunk[65536];
    unsigned char expected[32], reply[33];
    if (receive_exact(input, expected, sizeof expected)) return -1;
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    int ok = ctx && EVP_DigestInit_ex(ctx, EVP_sha256(), NULL);
#ifdef UT_ROOT
    char pinned[65] = {0};
    for (size_t i = 0; i < 32; ++i) snprintf(pinned + i * 2, 3, "%02x", expected[i]);
    if (strcmp(pinned, ROOT_SHA)) ok = 0;
    int run_dir = wait_for_boot ? open("/run", O_RDONLY | O_DIRECTORY) : -1;
    if (wait_for_boot && run_dir < 0) ok = 0;
    FILE *sink = ok ? fopen("/run/ut-image/root.squashfs", "wbx") : NULL;
    ok = ok && sink;
#endif
    for (size_t n = 0; ok && n < STREAM_BYTES; n += sizeof chunk) {
        size_t len = STREAM_BYTES - n < sizeof chunk ? STREAM_BYTES - n : sizeof chunk;
        ok = !receive_exact(input, chunk, len) && EVP_DigestUpdate(ctx, chunk, len);
#ifdef UT_ROOT
        if (ok) ok = fwrite(chunk, 1, len, sink) == len;
#endif
    }
#ifdef UT_ROOT
    if (sink && fclose(sink)) ok = 0;
#endif
    unsigned int digest_size = 0;
    if (ok) ok = EVP_DigestFinal_ex(ctx, reply + 1, &digest_size) && digest_size == 32;
    EVP_MD_CTX_free(ctx);
#ifdef UT_ROOT
    if (!ok) {
        if (sink) unlink("/run/ut-image/root.squashfs");
        if (run_dir >= 0) close(run_dir);
        return -1;
    }
#else
    if (!ok) return -1;
#endif
    reply[0] = memcmp(expected, reply + 1, 32) != 0;
    int rc = send_record(output, reply, sizeof reply);
#ifdef UT_ROOT
    if (rc || reply[0] || link("/run/ut-image/root.squashfs", "/run/ut-image/verified")) {
        unlink("/run/ut-image/root.squashfs");
        if (run_dir >= 0) close(run_dir);
        return -1;
    }
    if (!wait_for_boot) return 0;
    static const char marker[] = "NX627J-UT-FULL-ROOT-OK\n";
    for (unsigned i = 0; i < 180; ++i) {
        char result[sizeof marker] = {0};
        int fd = openat(run_dir, "ut-root-result", O_RDONLY | O_NOFOLLOW);
        FILE *f = fd >= 0 ? fdopen(fd, "r") : NULL;
        if (fd >= 0 && !f) close(fd);
        if (f) {
            size_t got = fread(result, 1, sizeof result, f);
            fclose(f);
            if (got == sizeof marker - 1 && !memcmp(result, marker, got)) {
                int result = send_record(output, marker, got);
#ifdef UT_DIAG
                if (!result) result = diagnostic_session(input, output, run_dir);
#endif
                close(run_dir);
                return result;
            }
        }
        sleep(1);
    }
    close(run_dir);
    return -1;
#else
    return rc;
#endif
}
#endif

int main(int argc, char **argv)
{
#ifdef UT_DIAG
    if (argc == 3 && !strcmp(argv[1], "--diag-test")) {
        int dir = open(argv[2], O_RDONLY | O_DIRECTORY);
        if (dir < 0) return 1;
        int rc = diagnostic_session(0, 1, dir);
        close(dir);
        return rc != 0;
    }
#endif
    if (argc == 2 && !strcmp(argv[1], "--pipe-test")) return echo_one(0, 1) != 0;
#ifdef UT_STREAM
    if (argc == 2 && !strcmp(argv[1], "--stream-test")) return stream_one(0, 1, 0) != 0;
#endif
    if (argc == 2 && !strcmp(argv[1], "--descriptor-test")) return register_ffs(1);
    if (argc != 1) return 2;
    int control = open("/dev/ut-ffs/ep0", O_RDWR);
    if (control < 0 || register_ffs(control)) { perror("FFS descriptors"); return 1; }
    int out = open("/dev/ut-ffs/ep1", O_RDONLY);
    int in = open("/dev/ut-ffs/ep2", O_WRONLY);
    if (out < 0 || in < 0) { perror("FFS endpoints"); return 1; }
    if (close(open("/run/ut-ffs-ready", O_WRONLY | O_CREAT | O_EXCL, 0600))) {
        perror("FFS readiness"); return 1;
    }
    for (;;) {
        struct usb_functionfs_event event;
        ssize_t n = read(control, &event, sizeof event);
        if (n < 0 && errno == EINTR) continue;
        if (n != sizeof event) { perror("FFS control"); return 1; }
        if (event.type == FUNCTIONFS_ENABLE) {
#ifdef UT_STREAM
            while (!stream_one(out, in, 1)) { }
#else
            if (echo_one(out, in)) perror("FFS echo");
            else fputs("NX627J-UT-FFS-ECHO-OK\n", stderr);
#endif
        } else if (event.type == FUNCTIONFS_SETUP) {
            /* Stall requests the probe doesn't implement. */
            char byte = 0;
            ssize_t result = (event.u.setup.bRequestType & USB_DIR_IN) ?
                read(control, &byte, 0) : write(control, &byte, 0);
            if (result < 0 && errno != EL2HLT) perror("FFS setup stall");
        }
    }
}
