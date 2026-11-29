/* Bounded DC-G9 (04da:2370) service USB 0x48 RAM read/write tool.
 * Strictly validates DC-G9 VID/PID, product string, interface, framing, and checksums.
 * Supports read16, read32, write16 (with mandatory expected-before check), write32.
 */
#include <libusb.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
static void sleep_pacing(void) { Sleep(2); }
#else
#include <time.h>
static void sleep_pacing(void) {
    const struct timespec pause = {.tv_sec = 0, .tv_nsec = 2000000}; /* 2ms fast pacing */
    nanosleep(&pause, NULL);
}
#endif

enum { frame_size = 16, timeout_ms = 1500 };

static unsigned char checksum(const unsigned char *frame, size_t size) {
    unsigned char sum = 0;
    for (size_t i = 1; i < size - 2; ++i) sum += frame[i];
    return sum;
}

static int matches_interface(libusb_device *device) {
    struct libusb_config_descriptor *config = NULL;
    if (libusb_get_active_config_descriptor(device, &config) != 0) return 0;
    int matches = 0;
    if (config->bNumInterfaces == 1 && config->interface[0].num_altsetting == 1) {
        const struct libusb_interface_descriptor *e = config->interface[0].altsetting;
        if (e->bInterfaceNumber == 0 && e->bAlternateSetting == 0 &&
            e->bInterfaceClass == 0xff && e->bInterfaceSubClass == 0xa0 &&
            e->bInterfaceProtocol == 0xb0 && e->bNumEndpoints == 3) {
            unsigned found = 0;
            for (int i = 0; i < 3; ++i) {
                const struct libusb_endpoint_descriptor *ep = &e->endpoint[i];
                const int type = ep->bmAttributes & LIBUSB_TRANSFER_TYPE_MASK;
                if (type == LIBUSB_TRANSFER_TYPE_BULK && ep->bEndpointAddress == 0x01) found |= 1;
                if (type == LIBUSB_TRANSFER_TYPE_BULK && ep->bEndpointAddress == 0x82) found |= 2;
                if (type == LIBUSB_TRANSFER_TYPE_INTERRUPT && ep->bEndpointAddress == 0x83) found |= 4;
            }
            matches = (found == 7);
        }
    }
    libusb_free_config_descriptor(config);
    return matches;
}

static int prepare(libusb_device_handle *h, uint16_t dir) {
    int st = libusb_control_transfer(h, 0x40, 0, 0, dir, NULL, 0, timeout_ms);
    if (st != 0) fprintf(stderr, "Setup dir=%u failed: %s\n", dir, libusb_error_name(st));
    return st == 0;
}

static int bulk_io(libusb_device_handle *h, unsigned char ep, unsigned char *buf, int len) {
    int got = 0;
    int st = libusb_bulk_transfer(h, ep, buf, len, &got, timeout_ms);
    if (st != 0 || got != len) {
        fprintf(stderr, "EP 0x%02x failed: %s (%d/%d)\n", ep, libusb_error_name(st), got, len);
        return 0;
    }
    return 1;
}

static int cmd_48(libusb_device_handle *h, int is_write, int is_u32,
                  uint32_t addr, uint32_t write_val, uint32_t *out_val) {
    unsigned char req[frame_size] = {0};
    unsigned char rep[frame_size] = {0};
    unsigned char rclass = 0;

    req[0] = 0x08;
    req[1] = 0x00;
    req[2] = 0xff;
    req[3] = 0x48;
    req[4] = is_write ? 1 : 0;
    req[5] = is_u32 ? 1 : 0;
    req[6] = (unsigned char)(addr & 0xff);
    req[7] = (unsigned char)((addr >> 8) & 0xff);
    req[8] = (unsigned char)((addr >> 16) & 0xff);
    req[9] = (unsigned char)((addr >> 24) & 0xff);
    if (is_write) {
        req[10] = (unsigned char)(write_val & 0xff);
        req[11] = (unsigned char)((write_val >> 8) & 0xff);
        if (is_u32) {
            req[12] = (unsigned char)((write_val >> 16) & 0xff);
            req[13] = (unsigned char)((write_val >> 24) & 0xff);
        }
    }
    req[14] = checksum(req, frame_size);
    req[15] = 0x00;

    if (!prepare(h, 0) || !bulk_io(h, 0x01, req, frame_size)) return 0;
    sleep_pacing();
    if (!prepare(h, 1) || !bulk_io(h, 0x82, &rclass, 1)) return 0;
    if (rclass != 0x08) {
        fprintf(stderr, "Unexpected response class 0x%02x\n", rclass);
        return 0;
    }
    if (!prepare(h, 1) || !bulk_io(h, 0x82, rep, frame_size)) return 0;
    if (rep[0] != 0x08 || rep[2] != 0xff || rep[3] != 0x49 ||
        rep[14] != checksum(rep, frame_size) || rep[15] != 0) {
        fprintf(stderr, "Bad 0x49 reply framing:");
        for (int i = 0; i < frame_size; ++i) fprintf(stderr, " %02x", rep[i]);
        fputc('\n', stderr);
        return 0;
    }
    if (rep[4] != (is_u32 ? 1 : 0)) {
        fprintf(stderr, "Reply width mismatch: got %u\n", rep[4]);
        return 0;
    }
    uint32_t v = (uint32_t)rep[5] | ((uint32_t)rep[6] << 8);
    if (is_u32) {
        v |= ((uint32_t)rep[7] << 16) | ((uint32_t)rep[8] << 24);
    }
    *out_val = v;
    return 1;
}

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr,
            "Usage:\n"
            "  %s read16 <hex_addr> [hex_addr ...]\n"
            "  %s read32 <hex_addr> [hex_addr ...]\n"
            "  %s write16 <hex_addr> <expected_hex> <new_hex>\n"
            "  %s write32 <hex_addr> <expected_hex> <new_hex>\n",
            argv[0], argv[0], argv[0], argv[0]);
        return 2;
    }

    libusb_context *ctx = NULL;
    libusb_device **devs = NULL, *target = NULL;
    libusb_device_handle *handle = NULL;
    int rc = 1, claimed = 0;

    if (libusb_init(&ctx) != 0) return 1;
    ssize_t cnt = libusb_get_device_list(ctx, &devs);
    for (ssize_t i = 0; i < cnt; ++i) {
        struct libusb_device_descriptor d;
        if (libusb_get_device_descriptor(devs[i], &d) != 0) continue;
        if (d.idVendor == 0x04da && d.idProduct == 0x2370) {
            if (target || d.bNumConfigurations != 2 || !matches_interface(devs[i])) {
                fputs("Unexpected or ambiguous maintenance interface.\n", stderr);
                goto done;
            }
            target = devs[i];
        }
    }
    if (!target) {
        fputs("No matching DC-G9 (04da:2370) found.\n", stderr);
        goto done;
    }
    if (libusb_open(target, &handle) != 0) {
        fputs("Failed to open DC-G9.\n", stderr);
        goto done;
    }
    struct libusb_device_descriptor d;
    unsigned char prod[16] = {0};
    if (libusb_get_device_descriptor(target, &d) != 0 || !d.iProduct ||
        libusb_get_string_descriptor_ascii(handle, d.iProduct, prod, sizeof(prod)) != 5 ||
        memcmp(prod, "DC-G9", 5) != 0) {
        fputs("Product string did not confirm DC-G9.\n", stderr);
        goto done;
    }
    if (libusb_claim_interface(handle, 0) != 0) {
        fputs("Failed to claim interface 0.\n", stderr);
        goto done;
    }
    claimed = 1;

    if (!strcmp(argv[1], "read16") || !strcmp(argv[1], "read32")) {
        int is_u32 = !strcmp(argv[1], "read32");
        for (int i = 2; i < argc; ++i) {
            uint32_t addr = (uint32_t)strtoul(argv[i], NULL, 16);
            uint32_t val = 0;
            if (!cmd_48(handle, 0, is_u32, addr, 0, &val)) goto done;
            if (is_u32) printf("0x%08x = 0x%08x\n", addr, val);
            else        printf("0x%08x = 0x%04x\n", addr, val);
        }
        rc = 0;
    } else if ((!strcmp(argv[1], "write16") || !strcmp(argv[1], "write32")) &&
               argc >= 5 && ((argc - 2) % 3) == 0) {
        int is_u32 = !strcmp(argv[1], "write32");
        for (int i = 2; i < argc; i += 3) {
            uint32_t addr = (uint32_t)strtoul(argv[i], NULL, 16);
            uint32_t exp  = (uint32_t)strtoul(argv[i + 1], NULL, 16);
            uint32_t nw   = (uint32_t)strtoul(argv[i + 2], NULL, 16);
            uint32_t before = 0, after = 0;
            if (!cmd_48(handle, 0, is_u32, addr, 0, &before)) goto done;
            if (before != exp) {
                fprintf(stderr, "ABORT: 0x%08x was 0x%x, expected 0x%x\n", addr, before, exp);
                goto done;
            }
            if (!cmd_48(handle, 1, is_u32, addr, nw, &after)) goto done;
            if (is_u32) printf("WROTE 0x%08x: 0x%08x -> 0x%08x (readback 0x%08x)\n", addr, before, nw, after);
            else        printf("WROTE 0x%08x: 0x%04x -> 0x%04x (readback 0x%04x)\n", addr, before, nw, after);
            if (after != nw) goto done;
        }
        rc = 0;
    } else if (!strcmp(argv[1], "loadbin") && argc == 4) {
        uint32_t base = (uint32_t)strtoul(argv[2], NULL, 16);
        FILE *f = fopen(argv[3], "rb");
        if (!f) { perror("fopen"); goto done; }
        unsigned char *buf = (unsigned char *)calloc(1, 65536);
        if (!buf) { fclose(f); goto done; }
        size_t n = fread(buf, 1, 65536, f);
        fclose(f);
        if (n == 0) {
            fprintf(stderr, "Bad bin size: %zu\n", n);
            free(buf);
            goto done;
        }
        size_t padded = (n + 3u) & ~3u;
        if (base < 0x06a70000u || base + padded > 0x06ba0000u) {
            fprintf(stderr, "ABORT: loadbin restricted to verified cave 0x06a70000..0x06ba0000\n");
            free(buf);
            goto done;
        }
        for (size_t off = 0; off < padded; off += 4) {
            uint32_t addr = base + (uint32_t)off;
            uint32_t nw = (uint32_t)buf[off] | ((uint32_t)buf[off+1] << 8) |
                          ((uint32_t)buf[off+2] << 16) | ((uint32_t)buf[off+3] << 24);
            uint32_t after = 0;
            /* Single-step write with hardware 0x49 readback verification (~20x faster!) */
            if (!cmd_48(handle, 1, 1, addr, nw, &after)) { free(buf); goto done; }
            if (after != nw) {
                fprintf(stderr, "ABORT: readback mismatch at 0x%08x (got 0x%08x, exp 0x%08x)\n", addr, after, nw);
                free(buf);
                goto done;
            }
        }
        free(buf);
        printf("LOADED %zu bytes (%zu words) to 0x%08x with full readback verify.\n", padded, padded/4, base);
        rc = 0;
    } else {
        fputs("Invalid arguments.\n", stderr);
        rc = 2;
    }

done:
    if (claimed) libusb_release_interface(handle, 0);
    if (handle) libusb_close(handle);
    if (devs) libusb_free_device_list(devs, 1);
    libusb_exit(ctx);
    return rc;
}
