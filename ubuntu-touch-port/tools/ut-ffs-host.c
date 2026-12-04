/* Host-side NX627J FunctionFS round-trip. No kernel driver is detached. */
#include <libusb.h>
#include <stdio.h>
#include <string.h>

int main(void)
{
    libusb_context *ctx = NULL;
    if (libusb_init(&ctx)) return 1;
    libusb_device **list;
    ssize_t count = libusb_get_device_list(ctx, &list);
    libusb_device_handle *target = NULL;
    int matches = 0, vidpid = 0, rc = 1;
    if (count < 0) {
        fprintf(stderr, "List USB devices: %s\n", libusb_error_name((int)count));
        goto done;
    }
    for (ssize_t i = 0; i < count; ++i) {
        struct libusb_device_descriptor d;
        if (libusb_get_device_descriptor(list[i], &d) || d.idVendor != 0x0525 || d.idProduct != 0xa4a3) continue;
        ++vidpid;
        libusb_device_handle *h;
        int open_error = libusb_open(list[i], &h);
        if (open_error) {
            fprintf(stderr, "Open 0525:a4a3: %s\n", libusb_error_name(open_error));
            continue;
        }
        unsigned char serial[128];
        int n = libusb_get_string_descriptor_ascii(h, d.iSerialNumber, serial, sizeof serial);
        if (n < 0) fprintf(stderr, "Read probe serial: %s\n", libusb_error_name(n));
        static const char tag[] = "NX627J-UT-PID1-FFS";
        if (n == sizeof tag - 1 && !memcmp(serial, tag, sizeof tag - 1)) {
            ++matches;
            if (!target) { target = h; continue; }
        }
        libusb_close(h);
    }
    libusb_free_device_list(list, 1);
    if (matches != 1) {
        fprintf(stderr, "Expected one NX627J FFS device: libusb sees %d matching VID:PID, %d verified serials\n",
                vidpid, matches);
        goto done;
    }
    struct libusb_config_descriptor *cfg;
    int error = libusb_get_active_config_descriptor(libusb_get_device(target), &cfg);
    if (error) { fprintf(stderr, "USB config: %s\n", libusb_error_name(error)); goto done; }
    int iface = -1, in = -1, out = -1;
    if (cfg->bNumInterfaces == 1 && cfg->interface[0].num_altsetting == 1) {
        const struct libusb_interface_descriptor *id = cfg->interface[0].altsetting;
        if (id->bInterfaceClass == LIBUSB_CLASS_VENDOR_SPEC && id->bNumEndpoints == 2) {
            iface = id->bInterfaceNumber;
            for (int i = 0; i < 2; ++i) {
                const struct libusb_endpoint_descriptor *ep = &id->endpoint[i];
                if ((ep->bmAttributes & LIBUSB_TRANSFER_TYPE_MASK) != LIBUSB_TRANSFER_TYPE_BULK) continue;
                if (ep->bEndpointAddress & LIBUSB_ENDPOINT_IN) in = ep->bEndpointAddress;
                else out = ep->bEndpointAddress;
            }
        }
    }
    libusb_free_config_descriptor(cfg);
    if (iface < 0 || in < 0 || out < 0) { fputs("Unexpected USB interface layout\n", stderr); goto done; }
    error = libusb_claim_interface(target, iface);
    if (error) { fprintf(stderr, "Claim USB interface: %s\n", libusb_error_name(error)); goto done; }
    unsigned char challenge[32], reply[32];
    FILE *entropy = fopen("/dev/urandom", "rb");
    int n = entropy ? (int)fread(challenge, 1, sizeof challenge, entropy) : 0;
    if (entropy) fclose(entropy);
    if (n != sizeof challenge) { fputs("Failed to read challenge entropy\n", stderr); goto release; }
    n = 0;
    error = libusb_bulk_transfer(target, out, challenge, sizeof challenge, &n, 3000);
    if (error || n != sizeof challenge) { fprintf(stderr, "Bulk OUT: %s (%d bytes)\n", libusb_error_name(error), n); goto release; }
    n = 0;
    error = libusb_bulk_transfer(target, in, reply, sizeof reply, &n, 3000);
    if (error || n != sizeof reply || memcmp(challenge, reply, sizeof reply)) {
        fprintf(stderr, "Bulk IN verification failed: %s (%d bytes)\n", libusb_error_name(error), n); goto release;
    }
    puts("NX627J-UT-FFS-ROUNDTRIP-OK bytes=32");
    rc = 0;
release:
    libusb_release_interface(target, iface);
done:
    if (target) libusb_close(target);
    libusb_exit(ctx);
    return rc;
}
