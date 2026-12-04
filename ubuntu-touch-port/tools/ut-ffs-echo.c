/* NX627J RAM-only USB bulk probe; no shell, storage, or networking. */
#define _DEFAULT_SOURCE
#include <endian.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/usb/functionfs.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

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

int main(int argc, char **argv)
{
    if (argc == 2 && !strcmp(argv[1], "--pipe-test")) return echo_one(0, 1) != 0;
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
            if (echo_one(out, in)) perror("FFS echo");
            else fputs("NX627J-UT-FFS-ECHO-OK\n", stderr);
        } else if (event.type == FUNCTIONFS_SETUP) {
            /* Stall requests the probe doesn't implement. */
            char byte = 0;
            ssize_t result = (event.u.setup.bRequestType & USB_DIR_IN) ?
                read(control, &byte, 0) : write(control, &byte, 0);
            if (result < 0 && errno != EL2HLT) perror("FFS setup stall");
        }
    }
}
