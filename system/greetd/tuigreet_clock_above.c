#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

typedef ssize_t (*write_fn_t)(int, const void *, size_t);
static write_fn_t real_write = NULL;

__attribute__((constructor))
static void init_shim(void) {
    real_write = (write_fn_t)dlsym(RTLD_NEXT, "write");
    /* Prevent child processes (e.g. poweroff/reboot/session) from inheriting LD_PRELOAD */
    unsetenv("LD_PRELOAD");
}

ssize_t write(int fd, const void *buf, size_t count) {
    if (!real_write) {
        real_write = (write_fn_t)dlsym(RTLD_NEXT, "write");
    }
    if (fd != STDOUT_FILENO || count < 6 || !buf) {
        return real_write(fd, buf, count);
    }

    struct winsize ws;
    if (ioctl(fd, TIOCGWINSZ, &ws) != 0 || ws.ws_row < 16) {
        return real_write(fd, buf, count);
    }

    /* Place live clock 2 rows above the centered 7-row login box */
    int target_row = ((int)ws.ws_row - 7) / 2 - 1;
    if (target_row < 2) {
        return real_write(fd, buf, count);
    }

    const unsigned char *in = (const unsigned char *)buf;
    if (!memmem(in, count, "\x1b[1;", 4)) {
        return real_write(fd, buf, count);
    }

    size_t cap = count + 256;
    unsigned char *out = (unsigned char *)malloc(cap);
    if (!out) {
        return real_write(fd, buf, count);
    }

    size_t o = 0, i = 0;
    while (i < count) {
        if (i + 5 < count && in[i] == 0x1b && in[i + 1] == '[' && in[i + 2] == '1' && in[i + 3] == ';') {
            size_t j = i + 4;
            int col = 0;
            while (j < count && in[j] >= '0' && in[j] <= '9') {
                col = col * 10 + (in[j] - '0');
                j++;
            }
            if (j < count && in[j] == 'H' && col > 1) {
                if (o + 32 >= cap) {
                    cap *= 2;
                    unsigned char *tmp = (unsigned char *)realloc(out, cap);
                    if (!tmp) { free(out); return real_write(fd, buf, count); }
                    out = tmp;
                }
                o += (size_t)snprintf((char *)(out + o), 32, "\x1b[%d;%dH", target_row, col);
                i = j + 1;
                continue;
            }
        }
        if (o + 1 >= cap) {
            cap *= 2;
            unsigned char *tmp = (unsigned char *)realloc(out, cap);
            if (!tmp) { free(out); return real_write(fd, buf, count); }
            out = tmp;
        }
        out[o++] = in[i++];
    }

    size_t rem = o;
    const unsigned char *p = out;
    while (rem > 0) {
        ssize_t r = real_write(fd, p, rem);
        if (r <= 0) break;
        p += r;
        rem -= (size_t)r;
    }
    free(out);
    return (ssize_t)count;
}
