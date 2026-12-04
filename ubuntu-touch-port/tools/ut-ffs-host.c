/* Host-side NX627J FunctionFS round-trip. No kernel driver is detached. */
#include <libusb.h>
#include <stdio.h>
#include <string.h>

#ifdef UT_STREAM
#include <openssl/evp.h>
#define STREAM_BYTES (8u * 1024u * 1024u)

#ifdef UT_ROOT
static int root_probe(libusb_device_handle *dev, int out, int in, FILE *file)
{
    static const char sha[] = "59ac3a7dbc445985f18d79704351952b9a11785384c1e64fee51c0f41765b10b";
    static const char marker[] = "NX627J-UT-FULL-ROOT-OK\n";
    unsigned char buf[65536], expected[32], actual[32], reply[64];
    for (size_t i = 0; i < 32; ++i) {
        unsigned value;
        if (sscanf(sha + i * 2, "%2x", &value) != 1) return 1;
        expected[i] = (unsigned char)value;
    }
    EVP_MD_CTX *md = EVP_MD_CTX_new();
    if (!md) return 1;
    size_t size = 0, n;
    unsigned int digest_size = 0;
    int ok = EVP_DigestInit_ex(md, EVP_sha256(), NULL);
    while (ok && (n = fread(buf, 1, sizeof buf, file))) {
        size += n;
        ok = size <= 921702400u && EVP_DigestUpdate(md, buf, n);
    }
    ok = ok && !ferror(file) && size == 921702400u && EVP_DigestFinal_ex(md, actual, &digest_size)
        && digest_size == 32 && !memcmp(actual, expected, 32) && !fseek(file, 0, SEEK_SET);
    EVP_MD_CTX_free(md);
    if (!ok) { fputs("Pinned root image verification failed\n", stderr); return 1; }
    int transferred = 0;
    int e = libusb_bulk_transfer(dev, out, expected, sizeof expected, &transferred, 5000);
    if (e || transferred != 32) { fprintf(stderr, "Root header OUT: %s\n", libusb_error_name(e)); return 1; }
    for (size_t pos = 0; pos < size; pos += n) {
        n = fread(buf, 1, sizeof buf, file);
        if (!n || n > size - pos) return 1;
        e = libusb_bulk_transfer(dev, out, buf, (int)n, &transferred, 5000);
        if (e || transferred != (int)n) { fprintf(stderr, "Root OUT at %zu: %s\n", pos, libusb_error_name(e)); return 1; }
    }
    e = libusb_bulk_transfer(dev, in, reply, sizeof reply, &transferred, 30000);
    if (e || transferred != 33 || reply[0] || memcmp(reply + 1, expected, 32)) {
        fprintf(stderr, "Device root digest not verified: %s\n", libusb_error_name(e)); return 1;
    }
    printf("NX627J-UT-ROOT-RECEIVED bytes=%zu sha256=%s\n", size, sha);
    fflush(stdout);
    e = libusb_bulk_transfer(dev, in, reply, sizeof reply, &transferred, 180000);
    if (e || transferred != (int)sizeof marker - 1 || memcmp(reply, marker, sizeof marker - 1)) {
        fprintf(stderr, "Full root acceptance not received: %s\n", libusb_error_name(e)); return 1;
    }
    fputs(marker, stdout);
#ifdef UT_DIAG
    static const char *const names[] = {"quit", "runtime", "kernel", "storage", "halium"};
    char line[64];
    for (;;) {
        fputs("ut-diag [runtime/kernel/storage/halium/quit]> ", stdout);
        fflush(stdout);
        unsigned char query = 0;
        if (fgets(line, sizeof line, stdin)) {
            if (!strchr(line, '\n') && !feof(stdin)) {
                int ch;
                while ((ch = getchar()) != '\n' && ch != EOF) { }
                fputs("Unknown query\n", stderr);
                continue;
            }
            line[strcspn(line, "\r\n")] = 0;
            for (; query < sizeof names / sizeof names[0]; ++query)
                if (!strcmp(line, names[query])) break;
            if (query == sizeof names / sizeof names[0]) { fputs("Unknown query\n", stderr); continue; }
        }
        e = libusb_bulk_transfer(dev, out, &query, 1, &transferred, 5000);
        if (e || transferred != 1) { fprintf(stderr, "Diagnostic OUT: %s\n", libusb_error_name(e)); return 1; }
        if (!query) return 0;
        unsigned char snapshot[4096];
        e = libusb_bulk_transfer(dev, in, snapshot, sizeof snapshot, &transferred, 5000);
        if (e || transferred != sizeof snapshot || snapshot[sizeof snapshot - 1]) {
            fprintf(stderr, "Diagnostic IN: %s (%d bytes)\n", libusb_error_name(e), transferred);
            return 1;
        }
        fputs((char *)snapshot, stdout);
    }
#endif
    return 0;
}
#else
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
#endif

int main(int argc, char **argv)
{
#ifdef UT_ROOT
    if (argc != 2) { fprintf(stderr, "Usage: %s ROOT.squashfs\n", argv[0]); return 2; }
#else
    (void)argv;
    if (argc != 1) return 2;
#endif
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
#if defined(UT_ROOT)
        static const char tag[] = "NX627J-UT-FFS-ROOT";
#elif defined(UT_STREAM)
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
#if defined(UT_ROOT)
    FILE *image = fopen(argv[1], "rb");
    if (image) {
        rc = root_probe(target, out, in, image);
        fclose(image);
    } else perror("Open pinned root image");
#elif defined(UT_STREAM)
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
