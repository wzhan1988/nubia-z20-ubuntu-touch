/* Host-side NX627J FunctionFS round-trip. No kernel driver is detached. */
#include <libusb.h>
#include <stdio.h>
#include <string.h>

#ifdef UT_STREAM
#include <openssl/evp.h>
#define STREAM_BYTES (8u * 1024u * 1024u)

static int stream_probe(libusb_device_handle *target, int out, int in, int corrupt)
{
    static unsigned char data[STREAM_BYTES];
    unsigned char expected[32], header[32], reply[33];
    FILE *entropy = fopen("/dev/urandom", "rb");
    size_t size = entropy ? fread(data, 1, sizeof data, entropy) : 0;
    if (entropy) fclose(entropy);
    unsigned int digest_size = 0;
    if (size != sizeof data || !EVP_Digest(data, size, expected, &digest_size, EVP_sha256(), NULL) || digest_size != 32)
        return 1;
    memcpy(header, expected, sizeof header);
    if (corrupt) {
        data[0] ^= 1;
        if (!EVP_Digest(data, size, expected, &digest_size, EVP_sha256(), NULL) || digest_size != 32)
            return 1;
    }
    int n = 0;
    int e = libusb_bulk_transfer(target, out, header, sizeof header, &n, 5000);
    if (e || n != sizeof header) {
        fprintf(stderr, "Stream header OUT: %s (%d bytes)\n", libusb_error_name(e), n);
        return 1;
    }
    for (size_t pos = 0; pos < size; pos += 65536) {
        n = 0;
        e = libusb_bulk_transfer(target, out, data + pos, 65536, &n, 5000);
        if (e || n != 65536) {
            fprintf(stderr, "Stream OUT at %zu: %s (%d bytes)\n", pos, libusb_error_name(e), n);
            return 1;
        }
    }
    n = 0;
    e = libusb_bulk_transfer(target, in, reply, sizeof reply, &n, 10000);
    if (e || n != sizeof reply || reply[0] != corrupt || memcmp(reply + 1, expected, 32)) {
        fprintf(stderr, "Stream device digest/status: %s (%d bytes)\n", libusb_error_name(e), n);
        return 1;
    }
    printf("NX627J-UT-FFS-STREAM-%s bytes=%zu sha256=", corrupt ? "REJECT-OK" : "OK", size);
    for (size_t i = 0; i < sizeof expected; ++i) printf("%02x", expected[i]);
    putchar('\n');
    return 0;
}
#endif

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
#ifdef UT_STREAM
        static const char tag[] = "NX627J-UT-FFS-STREAM";
#else
        static const char tag[] = "NX627J-UT-PID1-FFS";
#endif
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
#ifdef UT_STREAM
    rc = stream_probe(target, out, in, 0);
    if (!rc) rc = stream_probe(target, out, in, 1);
#else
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
#endif
    libusb_release_interface(target, iface);
done:
    if (target) libusb_close(target);
    libusb_exit(ctx);
    return rc;
}
