#include "sysmon.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* ---------------- Growable JSON buffer ---------------- */

void buf_init(Buf *b, size_t cap) {
    b->cap = cap < 1024 ? 1024 : cap;
    b->data = (char *)malloc(b->cap);
    if (!b->data) exit(1);
    b->len = 0;
    b->data[0] = '\0';
}

void buf_free(Buf *b) {
    free(b->data);
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

void buf_reserve(Buf *b, size_t extra) {
    if (extra > SIZE_MAX - 1 || b->len > SIZE_MAX - (extra + 1)) exit(1);
    size_t need = b->len + extra + 1;
    if (need <= b->cap) return;
    size_t ncap = b->cap ? b->cap : 1024;
    while (ncap < need) {
        if (ncap > SIZE_MAX / 2) {
            ncap = need;
            break;
        }
        ncap *= 2;
    }
    char *nd = (char *)realloc(b->data, ncap);
    if (!nd) exit(1);
    b->data = nd;
    b->cap = ncap;
}

void buf_raw(Buf *b, const char *s, size_t n) {
    buf_reserve(b, n);
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
}

void buf_str(Buf *b, const char *s) {
    buf_raw(b, s, strlen(s));
}

void buf_printf(Buf *b, const char *fmt, ...) {
    va_list ap, ap2;
    va_start(ap, fmt);
    va_copy(ap2, ap);
    int need = vsnprintf(NULL, 0, fmt, ap);
    va_end(ap);
    if (need < 0) {
        va_end(ap2);
        return;
    }
    buf_reserve(b, (size_t)need);
    vsnprintf(b->data + b->len, (size_t)need + 1, fmt, ap2);
    va_end(ap2);
    b->len += (size_t)need;
}

void buf_json_str(Buf *b, const char *s) {
    buf_raw(b, "\"", 1);
    if (s) {
        const unsigned char *p = (const unsigned char *)s;
        while (*p) {
            unsigned char c = *p;
            if (c == '"') { buf_raw(b, "\\\"", 2); p++; }
            else if (c == '\\') { buf_raw(b, "\\\\", 2); p++; }
            else if (c == '\b') { buf_raw(b, "\\b", 2); p++; }
            else if (c == '\f') { buf_raw(b, "\\f", 2); p++; }
            else if (c == '\n') { buf_raw(b, "\\n", 2); p++; }
            else if (c == '\r') { buf_raw(b, "\\r", 2); p++; }
            else if (c == '\t') { buf_raw(b, "\\t", 2); p++; }
            else if (c < 0x20 || c == 0x7F) { buf_printf(b, "\\u%04x", (unsigned)c); p++; }
            else if (c < 0x80) { buf_raw(b, (const char *)p, 1); p++; }
            else if (c >= 0xC2 && c <= 0xDF && (p[1] & 0xC0) == 0x80) {
                buf_raw(b, (const char *)p, 2); p += 2;
            } else if (c >= 0xE0 && c <= 0xEF
                       && (p[1] & 0xC0) == 0x80 && (p[2] & 0xC0) == 0x80
                       && !(c == 0xE0 && p[1] < 0xA0)
                       && !(c == 0xED && p[1] >= 0xA0)) {
                buf_raw(b, (const char *)p, 3); p += 3;
            } else if (c >= 0xF0 && c <= 0xF4
                       && (p[1] & 0xC0) == 0x80 && (p[2] & 0xC0) == 0x80 && (p[3] & 0xC0) == 0x80
                       && !(c == 0xF0 && p[1] < 0x90)
                       && !(c == 0xF4 && p[1] >= 0x90)) {
                buf_raw(b, (const char *)p, 4); p += 4;
            } else {
                buf_raw(b, "\\ufffd", 6);
                p++;
            }
        }
    }
    buf_raw(b, "\"", 1);
}

/* ---------------- Small file / string / time helpers ---------------- */

ssize_t read_file_small(const char *path, char *out, size_t max_len) {
    if (!out || max_len == 0) return -1;
    FILE *f = fopen(path, "r");
    if (!f) {
        out[0] = '\0';
        return -1;
    }
    size_t n = fread(out, 1, max_len - 1, f);
    fclose(f);
    out[n] = '\0';
    return (ssize_t)n;
}

void copy_trunc(char *dst, size_t dst_sz, const char *src) {
    if (!dst || dst_sz == 0) return;
    if (!src) { dst[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n >= dst_sz) n = dst_sz - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
}

void trim_inplace(char *s) {
    size_t n = strlen(s);
    while (n > 0 && (s[n - 1] == '\n' || s[n - 1] == '\r' || s[n - 1] == ' ' || s[n - 1] == '\t')) {
        s[--n] = '\0';
    }
    char *p = s;
    while (*p == ' ' || *p == '\t') p++;
    if (p != s) memmove(s, p, strlen(p) + 1);
}

bool read_u64_file(const char *path, uint64_t *val) {
    char buf[128];
    if (read_file_small(path, buf, sizeof(buf)) <= 0) return false;
    char *end = NULL;
    unsigned long long v = strtoull(buf, &end, 10);
    if (end == buf) return false;
    *val = (uint64_t)v;
    return true;
}

bool read_i64_file(const char *path, int64_t *val) {
    char buf[128];
    if (read_file_small(path, buf, sizeof(buf)) <= 0) return false;
    char *end = NULL;
    long long v = strtoll(buf, &end, 10);
    if (end == buf) return false;
    *val = (int64_t)v;
    return true;
}

bool starts_with(const char *s, const char *prefix) {
    return strncmp(s, prefix, strlen(prefix)) == 0;
}

double now_monotonic_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

void clean_cpu_model(const char *raw, char *out, size_t out_sz) {
    size_t j = 0;
    for (size_t i = 0; raw[i] && j + 1 < out_sz; ) {
        if (strncmp(raw + i, "(R)", 3) == 0) { i += 3; continue; }
        if (strncmp(raw + i, "(TM)", 4) == 0) { i += 4; continue; }
        if (strncmp(raw + i, " CPU", 4) == 0) { i += 4; continue; }
        char c = raw[i++];
        if (c == ' ' && (j == 0 || out[j - 1] == ' ')) continue;
        out[j++] = c;
    }
    out[j] = '\0';
    trim_inplace(out);
}
