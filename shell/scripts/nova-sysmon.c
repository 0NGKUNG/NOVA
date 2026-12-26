#define _GNU_SOURCE
#define _POSIX_C_SOURCE 200809L

#include <arpa/inet.h>
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <inttypes.h>
#include <math.h>
#include <linux/inet_diag.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <linux/sock_diag.h>
#include <linux/tcp.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>

/* ---------------- Growable JSON buffer ---------------- */

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} Buf;

static void buf_init(Buf *b, size_t cap) {
    b->cap = cap < 1024 ? 1024 : cap;
    b->data = (char *)malloc(b->cap);
    if (!b->data) exit(1);
    b->len = 0;
    b->data[0] = '\0';
}

static void buf_free(Buf *b) {
    free(b->data);
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

static void buf_reserve(Buf *b, size_t extra) {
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

static void buf_raw(Buf *b, const char *s, size_t n) {
    buf_reserve(b, n);
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
}

static void buf_str(Buf *b, const char *s) {
    buf_raw(b, s, strlen(s));
}

static void buf_printf(Buf *b, const char *fmt, ...) {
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

static void buf_json_str(Buf *b, const char *s) {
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

/* ---------------- Small file helpers ---------------- */

static ssize_t read_file_small(const char *path, char *out, size_t max_len) {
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

static void copy_trunc(char *dst, size_t dst_sz, const char *src) {
    if (!dst || dst_sz == 0) return;
    if (!src) { dst[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n >= dst_sz) n = dst_sz - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
}

static void trim_inplace(char *s) {
    size_t n = strlen(s);
    while (n > 0 && (s[n - 1] == '\n' || s[n - 1] == '\r' || s[n - 1] == ' ' || s[n - 1] == '\t')) {
        s[--n] = '\0';
    }
    char *p = s;
    while (*p == ' ' || *p == '\t') p++;
    if (p != s) memmove(s, p, strlen(p) + 1);
}

static bool read_u64_file(const char *path, uint64_t *val) {
    char buf[128];
    if (read_file_small(path, buf, sizeof(buf)) <= 0) return false;
    char *end = NULL;
    unsigned long long v = strtoull(buf, &end, 10);
    if (end == buf) return false;
    *val = (uint64_t)v;
    return true;
}

static bool read_i64_file(const char *path, int64_t *val) {
    char buf[128];
    if (read_file_small(path, buf, sizeof(buf)) <= 0) return false;
    char *end = NULL;
    long long v = strtoll(buf, &end, 10);
    if (end == buf) return false;
    *val = (int64_t)v;
    return true;
}

static bool starts_with(const char *s, const char *prefix) {
    return strncmp(s, prefix, strlen(prefix)) == 0;
}

static double now_monotonic_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static void clean_cpu_model(const char *raw, char *out, size_t out_sz) {
    /* Strip (R), (TM), extra spaces, and trailing CPU fluff */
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

/* ---------------- GPU Client Tracking (xe + i915) ---------------- */

#define MAX_ENG 6
/* 0:rcs 1:vcs 2:vecs 3:bcs 4:ccs 5:other */

static int eng_index(const char *name) {
    if (starts_with(name, "rcs")) return 0;
    if (starts_with(name, "vcs")) return 1;
    if (starts_with(name, "vecs")) return 2;
    if (starts_with(name, "bcs")) return 3;
    if (starts_with(name, "ccs")) return 4;
    return 5;
}

typedef struct {
    uint64_t cid;
    bool is_xe;
    uint64_t vram_kb;
    uint64_t i915_ns;
    uint64_t xe_cyc[MAX_ENG];
    uint64_t xe_tot[MAX_ENG];
    uint32_t xe_cap[MAX_ENG];
    double pct;
} GpuClient;

typedef struct {
    GpuClient *items;
    size_t len;
    size_t cap;
} GpuClientVec;

static void gcvec_clear(GpuClientVec *v) {
    v->len = 0;
}

static GpuClient *gcvec_find(GpuClientVec *v, uint64_t cid) {
    for (size_t i = 0; i < v->len; i++) {
        if (v->items[i].cid == cid) return &v->items[i];
    }
    return NULL;
}

static GpuClient *gcvec_get_or_add(GpuClientVec *v, uint64_t cid) {
    GpuClient *f = gcvec_find(v, cid);
    if (f) return f;
    if (v->len == v->cap) {
        size_t ncap = v->cap ? v->cap * 2 : 64;
        v->items = (GpuClient *)realloc(v->items, ncap * sizeof(GpuClient));
        if (!v->items) exit(1);
        v->cap = ncap;
    }
    GpuClient *c = &v->items[v->len++];
    memset(c, 0, sizeof(*c));
    c->cid = cid;
    for (int e = 0; e < MAX_ENG; e++) c->xe_cap[e] = 1;
    return c;
}

/* ---------------- TCP Socket Byte Tracking (NETLINK_SOCK_DIAG) ---------------- */

typedef struct {
    uint32_t inode;
    uint64_t rx_bytes;
    uint64_t tx_bytes;
    double rx_bps;
    double tx_bps;
} SockRec;

typedef struct {
    SockRec *items;
    size_t len;
    size_t cap;
} SockVec;

static void sockvec_clear(SockVec *v) {
    v->len = 0;
}

static void sockvec_push(SockVec *v, uint32_t inode, uint64_t rx, uint64_t tx) {
    if (inode == 0) return;
    if (v->len == v->cap) {
        size_t ncap = v->cap ? v->cap * 2 : 128;
        SockRec *ni = (SockRec *)realloc(v->items, ncap * sizeof(SockRec));
        if (!ni) exit(1);
        v->items = ni;
        v->cap = ncap;
    }
    SockRec *s = &v->items[v->len++];
    s->inode = inode;
    s->rx_bytes = rx;
    s->tx_bytes = tx;
    s->rx_bps = 0.0;
    s->tx_bps = 0.0;
}

static int cmp_sock_inode(const void *a, const void *b) {
    uint32_t ia = ((const SockRec *)a)->inode;
    uint32_t ib = ((const SockRec *)b)->inode;
    return (ia > ib) - (ia < ib);
}

/* ---------------- Process Info ---------------- */

typedef struct {
    int pid;
    int ppid;
    char state;
    char comm[64];
    int threads;
    uint64_t ticks;
    uint64_t starttime;
    uint64_t rss_kb;
    uint64_t rbytes;
    uint64_t wbytes;
    bool has_io;
    double cpu_pct;
    double disk_r_bps;
    double disk_w_bps;
    double net_rx_bps;
    double net_tx_bps;
    double gpu_pct;
    uint64_t vram_kb;
    uint64_t cids[8];
    uint8_t n_cids;
    uint32_t sock_inodes[32];
    uint8_t n_socks;
} ProcRec;

typedef struct {
    int pid;
    uint64_t ticks;
    uint64_t starttime;
    uint64_t rbytes;
    uint64_t wbytes;
    bool has_io;
} PrevProc;

typedef struct {
    int pid;
    double cpu_pct;
    double gpu_pct;
    uint64_t vram_kb;
    double disk_r_bps;
    double disk_w_bps;
    double net_rx_bps;
    double net_tx_bps;
    uint64_t rss_kb;
} CachedProcRate;

/* ---------------- Global Sampler State ---------------- */

static long g_clk_tck = 100;
static long g_page_kb = 4;
static int g_num_cpus = 1;

static bool g_has_prev_sample = false;
static double g_prev_time = 0.0;
static bool g_has_prev_gpu = false;
static double g_prev_gpu_time = 0.0;
static double g_prev_sock_time = 0.0;

static uint64_t g_prev_cpu_tot = 0;
static uint64_t g_prev_cpu_idle = 0;
static uint64_t g_prev_core_tot[256];
static uint64_t g_prev_core_idle[256];
static int g_prev_core_cnt = 0;

static bool g_has_prev_disk = false;
static uint64_t g_prev_disk_r = 0;
static uint64_t g_prev_disk_w = 0;
static uint64_t g_prev_disk_io_ms = 0;

static bool g_has_prev_net = false;
static uint64_t g_prev_net_rx = 0;
static uint64_t g_prev_net_tx = 0;

static PrevProc *g_prev_procs = NULL;
static size_t g_prev_procs_len = 0;

static GpuClientVec g_prev_clients = {0};
static GpuClientVec g_cur_clients = {0};

static int g_nl_fd = -1;
static bool g_has_prev_socks = false;
static SockVec g_prev_socks = {0};
static SockVec g_cur_socks = {0};

static CachedProcRate *g_cached_rates = NULL;
static size_t g_cached_rates_len = 0;

static double g_last_gpu_pct = 0.0;
static uint64_t g_last_gpu_vram_kb = 0;

/* Cached sysfs paths (probed once) */
static char g_gpu_card_dir[128] = "";
static char g_gpu_driver[32] = "";
static char g_gpu_model[128] = "Integrated Graphics";
static char g_gpu_act_path[256] = "";
static char g_gpu_max_path[256] = "";
static char g_gpu_busy_path[256] = "";
static char g_cpu_temp_path[256] = "";
static char g_nvme_temp_path[256] = "";
static char g_bat_dir[128] = "";
static char g_wifi_iface[64] = "";

static int cmp_prev_proc(const void *a, const void *b) {
    int pa = ((const PrevProc *)a)->pid;
    int pb = ((const PrevProc *)b)->pid;
    return (pa > pb) - (pa < pb);
}

static int cmp_proc_pid(const void *a, const void *b) {
    int pa = ((const ProcRec *)a)->pid;
    int pb = ((const ProcRec *)b)->pid;
    return (pa > pb) - (pa < pb);
}

static int cmp_cached_pid(const void *a, const void *b) {
    int pa = ((const CachedProcRate *)a)->pid;
    int pb = ((const CachedProcRate *)b)->pid;
    return (pa > pb) - (pa < pb);
}

static const PrevProc *find_prev_proc(int pid) {
    if (!g_prev_procs || g_prev_procs_len == 0) return NULL;
    PrevProc key;
    key.pid = pid;
    return (const PrevProc *)bsearch(&key, g_prev_procs, g_prev_procs_len, sizeof(PrevProc), cmp_prev_proc);
}

static const CachedProcRate *find_cached_rate(int pid) {
    if (!g_cached_rates || g_cached_rates_len == 0) return NULL;
    CachedProcRate key;
    key.pid = pid;
    return (const CachedProcRate *)bsearch(&key, g_cached_rates, g_cached_rates_len, sizeof(CachedProcRate), cmp_cached_pid);
}

static int cmp_proc_rank(const void *a, const void *b) {
    const ProcRec *pa = (const ProcRec *)a;
    const ProcRec *pb = (const ProcRec *)b;
    double sa = pa->cpu_pct * 4.0 + pa->gpu_pct * 3.0
              + ((pa->disk_r_bps + pa->disk_w_bps) / 1048576.0) * 2.0
              + ((pa->net_rx_bps + pa->net_tx_bps) / 1048576.0) * 3.0;
    double sb = pb->cpu_pct * 4.0 + pb->gpu_pct * 3.0
              + ((pb->disk_r_bps + pb->disk_w_bps) / 1048576.0) * 2.0
              + ((pb->net_rx_bps + pb->net_tx_bps) / 1048576.0) * 3.0;
    if (sb > sa + 0.05) return 1;
    if (sa > sb + 0.05) return -1;
    if (pb->vram_kb != pa->vram_kb) return (pb->vram_kb > pa->vram_kb) ? 1 : -1;
    if (pb->rss_kb != pa->rss_kb) return (pb->rss_kb > pa->rss_kb) ? 1 : -1;
    return (pa->pid > pb->pid) - (pa->pid < pb->pid);
}

static const ProcRec *g_sort_procs_ref = NULL;
static int cmp_child_idx(const void *a, const void *b) {
    const ProcRec *pa = &g_sort_procs_ref[*(const int *)a];
    const ProcRec *pb = &g_sort_procs_ref[*(const int *)b];
    if (pb->cpu_pct > pa->cpu_pct + 0.05) return 1;
    if (pa->cpu_pct > pb->cpu_pct + 0.05) return -1;
    if (pb->gpu_pct > pa->gpu_pct + 0.05) return 1;
    if (pa->gpu_pct > pb->gpu_pct + 0.05) return -1;
    if (pb->rss_kb != pa->rss_kb) return (pb->rss_kb > pa->rss_kb) ? 1 : -1;
    return (pa->pid > pb->pid) - (pa->pid < pb->pid);
}

/* ---------------- One-time Hardware Probe ---------------- */

static void probe_sysfs_paths(void) {
    g_clk_tck = sysconf(_SC_CLK_TCK);
    if (g_clk_tck <= 0) g_clk_tck = 100;
    long ps = sysconf(_SC_PAGESIZE);
    g_page_kb = (ps > 0) ? (ps / 1024) : 4;
    long nc = sysconf(_SC_NPROCESSORS_ONLN);
    g_num_cpus = (nc > 0) ? (int)nc : 1;

    /* Probe DRM card */
    DIR *d = opendir("/sys/class/drm");
    if (d) {
        struct dirent *de;
        char best_card[64] = "";
        while ((de = readdir(d)) != NULL) {
            if (strncmp(de->d_name, "card", 4) != 0) continue;
            bool digits = true;
            for (const char *p = de->d_name + 4; *p; p++) {
                if (!isdigit((unsigned char)*p)) { digits = false; break; }
            }
            if (!digits) continue;
            if (best_card[0] == '\0' || strcmp(de->d_name, best_card) < 0) {
                copy_trunc(best_card, sizeof(best_card), de->d_name);
            }
        }
        closedir(d);
        if (best_card[0]) {
            snprintf(g_gpu_card_dir, sizeof(g_gpu_card_dir), "/sys/class/drm/%s", best_card);
            char path[320], buf[128];

            snprintf(path, sizeof(path), "%s/device/driver", g_gpu_card_dir);
            ssize_t rl = readlink(path, buf, sizeof(buf) - 1);
            if (rl > 0) {
                buf[rl] = '\0';
                char *base = strrchr(buf, '/');
                copy_trunc(g_gpu_driver, sizeof(g_gpu_driver), base ? base + 1 : buf);
            }

            char ven[32] = "", dev[32] = "";
            snprintf(path, sizeof(path), "%s/device/vendor", g_gpu_card_dir);
            if (read_file_small(path, ven, sizeof(ven)) > 0) trim_inplace(ven);
            snprintf(path, sizeof(path), "%s/device/device", g_gpu_card_dir);
            if (read_file_small(path, dev, sizeof(dev)) > 0) trim_inplace(dev);

            if (strcmp(ven, "0x8086") == 0) {
                if (strcmp(dev, "0x7d45") == 0 || strcmp(dev, "0x7d55") == 0 || strcmp(dev, "0x7dd5") == 0) {
                    snprintf(g_gpu_model, sizeof(g_gpu_model), "Intel Meteor Lake Graphics");
                } else {
                    snprintf(g_gpu_model, sizeof(g_gpu_model), "Intel Graphics");
                }
            } else if (strcmp(ven, "0x1002") == 0) {
                snprintf(g_gpu_model, sizeof(g_gpu_model), "AMD Radeon Graphics");
            } else if (strcmp(ven, "0x10de") == 0) {
                snprintf(g_gpu_model, sizeof(g_gpu_model), "NVIDIA GeForce GPU");
            }

            const char *act_cands[] = {
                "device/tile0/gt0/freq0/act_freq",
                "gt/gt0/rps_act_freq_mhz",
                "gt_act_freq_mhz",
                "gt_cur_freq_mhz",
                NULL
            };
            for (int i = 0; act_cands[i]; i++) {
                snprintf(path, sizeof(path), "%s/%s", g_gpu_card_dir, act_cands[i]);
                if (access(path, R_OK) == 0) {
                    copy_trunc(g_gpu_act_path, sizeof(g_gpu_act_path), path);
                    break;
                }
            }
            const char *max_cands[] = {
                "device/tile0/gt0/freq0/max_freq",
                "gt/gt0/rps_max_freq_mhz",
                "gt_max_freq_mhz",
                NULL
            };
            for (int i = 0; max_cands[i]; i++) {
                snprintf(path, sizeof(path), "%s/%s", g_gpu_card_dir, max_cands[i]);
                if (access(path, R_OK) == 0) {
                    copy_trunc(g_gpu_max_path, sizeof(g_gpu_max_path), path);
                    break;
                }
            }
            snprintf(path, sizeof(path), "%s/device/gpu_busy_percent", g_gpu_card_dir);
            if (access(path, R_OK) == 0) {
                copy_trunc(g_gpu_busy_path, sizeof(g_gpu_busy_path), path);
            }
        }
    }

    /* Probe hwmon temps (coretemp & nvme) */
    d = opendir("/sys/class/hwmon");
    if (d) {
        struct dirent *de;
        while ((de = readdir(d)) != NULL) {
            if (de->d_name[0] == '.') continue;
            char name_path[300], name_buf[64], t_path[300];
            snprintf(name_path, sizeof(name_path), "/sys/class/hwmon/%s/name", de->d_name);
            if (read_file_small(name_path, name_buf, sizeof(name_buf)) <= 0) continue;
            trim_inplace(name_buf);
            snprintf(t_path, sizeof(t_path), "/sys/class/hwmon/%s/temp1_input", de->d_name);
            if (access(t_path, R_OK) != 0) continue;
            if (strcmp(name_buf, "coretemp") == 0) {
                copy_trunc(g_cpu_temp_path, sizeof(g_cpu_temp_path), t_path);
            } else if (strcmp(name_buf, "acpitz") == 0 && !g_cpu_temp_path[0]) {
                copy_trunc(g_cpu_temp_path, sizeof(g_cpu_temp_path), t_path);
            } else if (strcmp(name_buf, "nvme") == 0 && !g_nvme_temp_path[0]) {
                copy_trunc(g_nvme_temp_path, sizeof(g_nvme_temp_path), t_path);
            }
        }
        closedir(d);
    }

    /* Probe battery */
    d = opendir("/sys/class/power_supply");
    if (d) {
        struct dirent *de;
        while ((de = readdir(d)) != NULL) {
            if (starts_with(de->d_name, "BAT")) {
                char bp[320];
                snprintf(bp, sizeof(bp), "/sys/class/power_supply/%s", de->d_name);
                copy_trunc(g_bat_dir, sizeof(g_bat_dir), bp);
                break;
            }
        }
        closedir(d);
    }

    /* Probe primary Wi-Fi interface */
    d = opendir("/sys/class/net");
    if (d) {
        struct dirent *de;
        while ((de = readdir(d)) != NULL) {
            if (de->d_name[0] == '.' || strcmp(de->d_name, "lo") == 0) continue;
            char wp[300];
            snprintf(wp, sizeof(wp), "/sys/class/net/%s/wireless", de->d_name);
            struct stat st;
            if (stat(wp, &st) == 0) {
                copy_trunc(g_wifi_iface, sizeof(g_wifi_iface), de->d_name);
                break;
            }
        }
        closedir(d);
    }

    /* Open persistent NETLINK_SOCK_DIAG socket for rootless TCP byte counters */
    g_nl_fd = socket(AF_NETLINK, SOCK_DGRAM | SOCK_CLOEXEC, NETLINK_SOCK_DIAG);
    if (g_nl_fd >= 0) {
        struct timeval tv;
        tv.tv_sec = 0;
        tv.tv_usec = 500000; /* 500ms recv timeout prevents permanent hangs */
        setsockopt(g_nl_fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    }
}

/* ---------------- STATIC Command ---------------- */

static void emit_static(void) {
    Buf b;
    buf_init(&b, 4096);

    char host[128] = "Linux PC";
    if (read_file_small("/sys/devices/virtual/dmi/id/product_name", host, sizeof(host)) > 0) {
        trim_inplace(host);
    }
    char os_name[128] = "Arch Linux";
    {
        FILE *f = fopen("/etc/os-release", "r");
        if (f) {
            char line[256];
            while (fgets(line, sizeof(line), f)) {
                if (starts_with(line, "PRETTY_NAME=")) {
                    char *v = line + 12;
                    trim_inplace(v);
                    size_t ln = strlen(v);
                    if (ln >= 2 && v[0] == '"' && v[ln - 1] == '"') {
                        v[ln - 1] = '\0';
                        v++;
                    }
                    copy_trunc(os_name, sizeof(os_name), v);
                    break;
                }
            }
            fclose(f);
        }
    }
    struct utsname uts;
    const char *kernel = "";
    const char *arch = "";
    const char *hostname = "";
    if (uname(&uts) == 0) {
        kernel = uts.release;
        arch = uts.machine;
        hostname = uts.nodename;
    }

    char bios_ver[64] = "";
    if (read_file_small("/sys/class/dmi/id/bios_version", bios_ver, sizeof(bios_ver)) > 0) {
        trim_inplace(bios_ver);
    }

    char board_name[64] = "";
    if (read_file_small("/sys/class/dmi/id/board_name", board_name, sizeof(board_name)) > 0) {
        trim_inplace(board_name);
    }

    char session_str[128] = "";
    {
        const char *desk = getenv("XDG_CURRENT_DESKTOP");
        const char *stype = getenv("XDG_SESSION_TYPE");
        if (desk && desk[0] && stype && stype[0]) {
            char st_cap[32];
            copy_trunc(st_cap, sizeof(st_cap), stype);
            if (st_cap[0] >= 'a' && st_cap[0] <= 'z') st_cap[0] -= 32;
            snprintf(session_str, sizeof(session_str), "%s (%s)", desk, st_cap);
        } else if (desk && desk[0]) {
            copy_trunc(session_str, sizeof(session_str), desk);
        } else if (stype && stype[0]) {
            copy_trunc(session_str, sizeof(session_str), stype);
        }
    }

    char root_fs[32] = "";
    {
        FILE *f = fopen("/proc/mounts", "r");
        if (f) {
            char dev[256], mnt[256], fstype[64];
            while (fscanf(f, "%255s %255s %63s %*[^\n]\n", dev, mnt, fstype) == 3) {
                if (strcmp(mnt, "/") == 0 && strcmp(fstype, "rootfs") != 0) {
                    copy_trunc(root_fs, sizeof(root_fs), fstype);
                    break;
                }
            }
            fclose(f);
        }
    }

    char display_mode[64] = "";
    int display_hz = 0;
    double display_inch = 0.0;
    {
        DIR *drm = opendir("/sys/class/drm");
        if (drm) {
            struct dirent *de;
            while ((de = readdir(drm)) != NULL) {
                if (!starts_with(de->d_name, "card") || !strchr(de->d_name, '-')) continue;
                char stp[320], stv[32] = "";
                snprintf(stp, sizeof(stp), "/sys/class/drm/%s/status", de->d_name);
                if (read_file_small(stp, stv, sizeof(stv)) <= 0) continue;
                trim_inplace(stv);
                if (strcmp(stv, "connected") != 0) continue;
                char mp[320], mv[128] = "";
                snprintf(mp, sizeof(mp), "/sys/class/drm/%s/modes", de->d_name);
                if (read_file_small(mp, mv, sizeof(mv)) > 0) {
                    char *nl = strchr(mv, '\n');
                    if (nl) *nl = '\0';
                    trim_inplace(mv);
                    if (mv[0]) {
                        copy_trunc(display_mode, sizeof(display_mode), mv);
                        /* Parse EDID for native refresh rate and diagonal size */
                        char ep[320];
                        snprintf(ep, sizeof(ep), "/sys/class/drm/%s/edid", de->d_name);
                        FILE *ef = fopen(ep, "rb");
                        if (ef) {
                            unsigned char edid[128];
                            if (fread(edid, 1, sizeof(edid), ef) == sizeof(edid)) {
                                unsigned int w_cm = edid[21], h_cm = edid[22];
                                if (w_cm > 0 && h_cm > 0) {
                                    display_inch = sqrt((double)(w_cm * w_cm + h_cm * h_cm)) / 2.54;
                                }
                                uint64_t pclk = (uint64_t)(edid[54] | ((unsigned int)edid[55] << 8)) * 10000ULL;
                                unsigned int hact = edid[56] | ((unsigned int)(edid[58] & 0xF0) << 4);
                                unsigned int hblk = edid[57] | ((unsigned int)(edid[58] & 0x0F) << 8);
                                unsigned int vact = edid[59] | ((unsigned int)(edid[61] & 0xF0) << 4);
                                unsigned int vblk = edid[60] | ((unsigned int)(edid[61] & 0x0F) << 8);
                                uint64_t total_px = (uint64_t)(hact + hblk) * (uint64_t)(vact + vblk);
                                if (pclk > 0 && total_px > 0) {
                                    display_hz = (int)((pclk + total_px / 2) / total_px);
                                }
                            }
                            fclose(ef);
                        }
                        if (strstr(de->d_name, "eDP")) break;
                    }
                }
            }
            closedir(drm);
        }
    }

    bool has_touch = false, has_pen = false;
    {
        FILE *f = fopen("/proc/bus/input/devices", "r");
        if (f) {
            char line[512];
            while (fgets(line, sizeof(line), f)) {
                if (starts_with(line, "N: Name=")) {
                    if (strcasestr(line, "Stylus") || strcasestr(line, "Pen") || strcasestr(line, "Wacom")) {
                        has_pen = true;
                        has_touch = true;
                    } else if (strcasestr(line, "Touchscreen") || strcasestr(line, "Touch Screen") || strcasestr(line, "ELAN")) {
                        if (!strcasestr(line, "Touchpad")) has_touch = true;
                    }
                }
            }
            fclose(f);
        }
    }

    char bat_model[64] = "", bat_tech[32] = "";
    double bat_full_wh = 0.0, bat_design_wh = 0.0;
    int bat_health_pct = -1;
    if (g_bat_dir[0]) {
        char p[256];
        snprintf(p, sizeof(p), "%s/model_name", g_bat_dir);
        if (read_file_small(p, bat_model, sizeof(bat_model)) > 0) trim_inplace(bat_model);
        snprintf(p, sizeof(p), "%s/technology", g_bat_dir);
        if (read_file_small(p, bat_tech, sizeof(bat_tech)) > 0) trim_inplace(bat_tech);
        uint64_t efull = 0, edes = 0;
        snprintf(p, sizeof(p), "%s/energy_full", g_bat_dir);
        read_u64_file(p, &efull);
        snprintf(p, sizeof(p), "%s/energy_full_design", g_bat_dir);
        read_u64_file(p, &edes);
        if (efull > 0 && edes > 0) {
            bat_full_wh = (double)efull / 1e6;
            bat_design_wh = (double)edes / 1e6;
            bat_health_pct = (int)((efull * 100ULL + edes / 2) / edes);
            if (bat_health_pct > 100) bat_health_pct = 100;
        }
    }

    char cpu_model[128] = "CPU";
    int cpu_cores = 0;
    {
        FILE *f = fopen("/proc/cpuinfo", "r");
        if (f) {
            char line[512];
            while (fgets(line, sizeof(line), f)) {
                if (starts_with(line, "model name") && strcmp(cpu_model, "CPU") == 0) {
                    char *col = strchr(line, ':');
                    if (col) clean_cpu_model(col + 1, cpu_model, sizeof(cpu_model));
                } else if (starts_with(line, "cpu cores") && cpu_cores == 0) {
                    char *col = strchr(line, ':');
                    if (col) cpu_cores = atoi(col + 1);
                }
            }
            fclose(f);
        }
    }
    if (cpu_cores <= 0) cpu_cores = g_num_cpus;

    double cpu_max_ghz = 0.0;
    uint64_t khz = 0;
    if (read_u64_file("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq", &khz) && khz > 0) {
        cpu_max_ghz = (double)khz / 1e6;
    }

    uint64_t ram_total_kb = 0, zram_total_kb = 0;
    {
        FILE *f = fopen("/proc/meminfo", "r");
        if (f) {
            char line[256];
            while (fgets(line, sizeof(line), f)) {
                if (starts_with(line, "MemTotal:")) {
                    ram_total_kb = strtoull(line + 9, NULL, 10);
                    break;
                }
            }
            fclose(f);
        }
    }
    uint64_t zbytes = 0;
    if (read_u64_file("/sys/block/zram0/disksize", &zbytes)) {
        zram_total_kb = zbytes / 1024;
    }

    double root_total_gb = 0.0, root_used_gb = 0.0;
    int root_use_pct = 0;
    struct statvfs vfs;
    if (statvfs("/", &vfs) == 0 && vfs.f_blocks > 0) {
        uint64_t total_b = (uint64_t)vfs.f_blocks * (uint64_t)vfs.f_frsize;
        uint64_t avail_b = (uint64_t)vfs.f_bavail * (uint64_t)vfs.f_frsize;
        uint64_t free_b = (uint64_t)vfs.f_bfree * (uint64_t)vfs.f_frsize;
        uint64_t used_b = total_b > free_b ? (total_b - free_b) : 0;
        root_total_gb = (double)total_b / (1024.0 * 1024.0 * 1024.0);
        root_used_gb = (double)used_b / (1024.0 * 1024.0 * 1024.0);
        uint64_t denom = used_b + avail_b;
        root_use_pct = denom > 0 ? (int)((used_b * 100ULL + denom / 2) / denom) : 0;
    }

    buf_str(&b, "{\"type\":\"static\",\"hostModel\":");
    buf_json_str(&b, host);
    buf_str(&b, ",\"osName\":");
    buf_json_str(&b, os_name);
    buf_str(&b, ",\"kernel\":");
    buf_json_str(&b, kernel);
    buf_str(&b, ",\"cpuModel\":");
    buf_json_str(&b, cpu_model);
    buf_printf(&b, ",\"cpuCores\":%d,\"cpuThreads\":%d,\"cpuMaxGhz\":%.2f", cpu_cores, g_num_cpus, cpu_max_ghz);
    buf_printf(&b, ",\"ramTotalKb\":%" PRIu64 ",\"zramTotalKb\":%" PRIu64, ram_total_kb, zram_total_kb);
    buf_str(&b, ",\"gpuModel\":");
    buf_json_str(&b, g_gpu_model);
    buf_str(&b, ",\"gpuDriver\":");
    buf_json_str(&b, g_gpu_driver);
    buf_printf(&b, ",\"rootTotalGb\":%.1f,\"rootUsedGb\":%.1f,\"rootUsePct\":%d", root_total_gb, root_used_gb, root_use_pct);
    buf_str(&b, ",\"wifiIface\":");
    buf_json_str(&b, g_wifi_iface);
    buf_str(&b, ",\"arch\":");
    buf_json_str(&b, arch);
    buf_str(&b, ",\"hostname\":");
    buf_json_str(&b, hostname);
    buf_str(&b, ",\"biosVersion\":");
    buf_json_str(&b, bios_ver);
    buf_str(&b, ",\"boardName\":");
    buf_json_str(&b, board_name);
    buf_str(&b, ",\"session\":");
    buf_json_str(&b, session_str);
    buf_str(&b, ",\"rootFs\":");
    buf_json_str(&b, root_fs);
    buf_str(&b, ",\"displayMode\":");
    buf_json_str(&b, display_mode);
    buf_printf(&b, ",\"displayHz\":%d,\"displayInch\":%.1f,\"hasTouch\":%s,\"hasPen\":%s",
               display_hz, display_inch, has_touch ? "true" : "false", has_pen ? "true" : "false");
    buf_str(&b, ",\"batModel\":");
    buf_json_str(&b, bat_model);
    buf_str(&b, ",\"batTech\":");
    buf_json_str(&b, bat_tech);
    buf_printf(&b, ",\"batFullWh\":%.1f,\"batDesignWh\":%.1f,\"batHealthPct\":%d", bat_full_wh, bat_design_wh, bat_health_pct);

    /* Storage devices */
    buf_str(&b, ",\"disks\":[");
    bool first_disk = true;
    DIR *bd = opendir("/sys/block");
    if (bd) {
        struct dirent *de;
        while ((de = readdir(bd)) != NULL) {
            const char *n = de->d_name;
            bool is_nvme = starts_with(n, "nvme") && strchr(n, 'p') == NULL;
            bool is_sd = starts_with(n, "sd") && strlen(n) == 3;
            if (!is_nvme && !is_sd) continue;
            char p[300], model[128] = "";
            uint64_t sectors = 0;
            snprintf(p, sizeof(p), "/sys/block/%s/size", n);
            if (!read_u64_file(p, &sectors) || sectors == 0) continue;
            snprintf(p, sizeof(p), "/sys/block/%s/device/model", n);
            if (read_file_small(p, model, sizeof(model)) > 0) trim_inplace(model);
            if (!model[0]) copy_trunc(model, sizeof(model), n);
            double gb = (double)(sectors * 512ULL) / (1024.0 * 1024.0 * 1024.0);
            if (!first_disk) buf_raw(&b, ",", 1);
            first_disk = false;
            buf_str(&b, "{\"name\":");
            buf_json_str(&b, n);
            buf_str(&b, ",\"model\":");
            buf_json_str(&b, model);
            buf_printf(&b, ",\"sizeGb\":%.1f,\"type\":", gb);
            buf_json_str(&b, is_nvme ? "NVMe" : "SATA");
            buf_raw(&b, "}", 1);
        }
        closedir(bd);
    }
    buf_str(&b, "]}\n");

    fwrite(b.data, 1, b.len, stdout);
    fflush(stdout);
    buf_free(&b);
}

/* ---------------- NETLINK_SOCK_DIAG TCP Dump ---------------- */

/* Standard Linux TCP state numbers (avoids <netinet/tcp.h> vs <linux/tcp.h> conflict) */
enum {
    NOVA_TCP_ESTABLISHED = 1,
    NOVA_TCP_FIN_WAIT1   = 4,
    NOVA_TCP_FIN_WAIT2   = 5,
    NOVA_TCP_CLOSE_WAIT  = 8
};

static void dump_tcp_family(uint8_t family) {
    struct {
        struct nlmsghdr nlh;
        struct inet_diag_req_v2 req;
    } msg;
    memset(&msg, 0, sizeof(msg));
    msg.nlh.nlmsg_len = sizeof(msg);
    msg.nlh.nlmsg_type = SOCK_DIAG_BY_FAMILY;
    msg.nlh.nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP;
    msg.req.sdiag_family = family;
    msg.req.sdiag_protocol = IPPROTO_TCP;
    msg.req.idiag_ext = (uint8_t)(1U << (INET_DIAG_INFO - 1));
    msg.req.idiag_states = (1U << NOVA_TCP_ESTABLISHED) | (1U << NOVA_TCP_CLOSE_WAIT)
                         | (1U << NOVA_TCP_FIN_WAIT1) | (1U << NOVA_TCP_FIN_WAIT2);

    struct sockaddr_nl addr;
    memset(&addr, 0, sizeof(addr));
    addr.nl_family = AF_NETLINK;
    if (sendto(g_nl_fd, &msg, sizeof(msg), 0, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        return;
    }

    char rbuf[16384];
    size_t min_info = offsetof(struct tcp_info, tcpi_bytes_sent) + sizeof(uint64_t);
    int eintr_retries = 0;
    for (;;) {
        ssize_t n = recv(g_nl_fd, rbuf, sizeof(rbuf), 0);
        if (n < 0 && errno == EINTR && eintr_retries++ < 4) continue;
        if (n <= 0) break;
        eintr_retries = 0;
        bool done = false;
        int len = (int)n;
        for (struct nlmsghdr *h = (struct nlmsghdr *)rbuf; NLMSG_OK(h, (unsigned int)len); h = NLMSG_NEXT(h, len)) {
            if (h->nlmsg_type == NLMSG_DONE) { done = true; break; }
            if (h->nlmsg_type == NLMSG_ERROR) { done = true; break; }
            if (h->nlmsg_type != SOCK_DIAG_BY_FAMILY) continue;
            if (h->nlmsg_len < NLMSG_LENGTH(sizeof(struct inet_diag_msg))) continue;

            const struct inet_diag_msg *r = (const struct inet_diag_msg *)NLMSG_DATA(h);
            if (r->idiag_inode == 0) continue;

            /* Skip loopback traffic (127.0.0.0/8 and ::1) */
            if (r->idiag_family == AF_INET) {
                if ((ntohl(r->id.idiag_dst[0]) >> 24) == 127) continue;
            } else if (r->idiag_family == AF_INET6) {
                if (r->id.idiag_dst[0] == 0 && r->id.idiag_dst[1] == 0
                    && r->id.idiag_dst[2] == 0 && ntohl(r->id.idiag_dst[3]) == 1) {
                    continue;
                }
            }

            uint64_t rx = 0, tx = 0;
            bool got_info = false;
            int rlen = (int)h->nlmsg_len - (int)NLMSG_LENGTH(sizeof(struct inet_diag_msg));
            for (const struct rtattr *attr = (const struct rtattr *)(r + 1);
                 RTA_OK(attr, rlen);
                 attr = RTA_NEXT(attr, rlen)) {
                if (attr->rta_type == INET_DIAG_INFO && (size_t)RTA_PAYLOAD(attr) >= min_info) {
                    struct tcp_info ti;
                    memset(&ti, 0, sizeof(ti));
                    size_t copy_len = (size_t)RTA_PAYLOAD(attr);
                    if (copy_len > sizeof(ti)) copy_len = sizeof(ti);
                    memcpy(&ti, RTA_DATA(attr), copy_len);
                    rx = (uint64_t)ti.tcpi_bytes_received;
                    tx = (uint64_t)ti.tcpi_bytes_sent;
                    got_info = true;
                    break;
                }
            }
            if (got_info) {
                sockvec_push(&g_cur_socks, r->idiag_inode, rx, tx);
            }
        }
        if (done) break;
    }
}

static void dump_tcp_sockets(double dt_sec) {
    sockvec_clear(&g_cur_socks);
    if (g_nl_fd < 0) return;
    dump_tcp_family(AF_INET);
    dump_tcp_family(AF_INET6);

    if (g_cur_socks.len == 0) return;
    qsort(g_cur_socks.items, g_cur_socks.len, sizeof(SockRec), cmp_sock_inode);

    /* Deduplicate identical inodes (keep max rx/tx) */
    size_t w = 0;
    for (size_t i = 0; i < g_cur_socks.len; i++) {
        if (w > 0 && g_cur_socks.items[i].inode == g_cur_socks.items[w - 1].inode) {
            if (g_cur_socks.items[i].rx_bytes > g_cur_socks.items[w - 1].rx_bytes)
                g_cur_socks.items[w - 1].rx_bytes = g_cur_socks.items[i].rx_bytes;
            if (g_cur_socks.items[i].tx_bytes > g_cur_socks.items[w - 1].tx_bytes)
                g_cur_socks.items[w - 1].tx_bytes = g_cur_socks.items[i].tx_bytes;
        } else {
            g_cur_socks.items[w++] = g_cur_socks.items[i];
        }
    }
    g_cur_socks.len = w;

    if (!g_has_prev_socks || dt_sec <= 0.0) return;
    const uint64_t max_new_sock = 256ULL * 1024ULL * 1024ULL;
    for (size_t i = 0; i < g_cur_socks.len; i++) {
        SockRec *cs = &g_cur_socks.items[i];
        const SockRec *ps = (g_prev_socks.len > 0)
            ? (const SockRec *)bsearch(cs, g_prev_socks.items, g_prev_socks.len, sizeof(SockRec), cmp_sock_inode)
            : NULL;
        if (ps) {
            cs->rx_bps = (cs->rx_bytes >= ps->rx_bytes) ? ((double)(cs->rx_bytes - ps->rx_bytes) / dt_sec) : 0.0;
            cs->tx_bps = (cs->tx_bytes >= ps->tx_bytes) ? ((double)(cs->tx_bytes - ps->tx_bytes) / dt_sec) : 0.0;
        } else if (cs->rx_bytes + cs->tx_bytes <= max_new_sock) {
            cs->rx_bps = (double)cs->rx_bytes / dt_sec;
            cs->tx_bps = (double)cs->tx_bytes / dt_sec;
        }
    }
}

/* ---------------- fdinfo + socket inode scanner (xe + i915 + TCP) ---------------- */

static void scan_proc_fds(ProcRec *pr, bool scan_gpu, bool scan_net) {
    if (!scan_gpu && !scan_net) return;
    char fddir[64];
    snprintf(fddir, sizeof(fddir), "/proc/%d/fd", pr->pid);
    DIR *d = opendir(fddir);
    if (!d) return;

    struct dirent *de;
    char link_path[320], target[128], info_path[320], txt[4096];
    while ((de = readdir(d)) != NULL) {
        if (de->d_name[0] == '.') continue;
        if (!isdigit((unsigned char)de->d_name[0])) continue;
        int rl_n = snprintf(link_path, sizeof(link_path), "%s/%s", fddir, de->d_name);
        if (rl_n <= 0 || (size_t)rl_n >= sizeof(link_path)) continue;
        ssize_t rl = readlink(link_path, target, sizeof(target) - 1);
        if (rl <= 0) continue;
        target[rl] = '\0';

        if (scan_net && starts_with(target, "socket:[")) {
            uint32_t ino = (uint32_t)strtoul(target + 8, NULL, 10);
            if (ino > 0 && g_cur_socks.len > 0) {
                SockRec key;
                memset(&key, 0, sizeof(key));
                key.inode = ino;
                const SockRec *sr = (const SockRec *)bsearch(&key, g_cur_socks.items, g_cur_socks.len, sizeof(SockRec), cmp_sock_inode);
                if (sr) {
                    bool dup = false;
                    for (uint8_t k = 0; k < pr->n_socks; k++) {
                        if (pr->sock_inodes[k] == ino) { dup = true; break; }
                    }
                    if (!dup && pr->n_socks < 32) {
                        pr->sock_inodes[pr->n_socks++] = ino;
                        pr->net_rx_bps += sr->rx_bps;
                        pr->net_tx_bps += sr->tx_bps;
                    }
                }
            }
            continue;
        }
        if (!scan_gpu || !starts_with(target, "/dev/dri/")) continue;

        int ip_n = snprintf(info_path, sizeof(info_path), "/proc/%d/fdinfo/%s", pr->pid, de->d_name);
        if (ip_n <= 0 || (size_t)ip_n >= sizeof(info_path)) continue;
        if (read_file_small(info_path, txt, sizeof(txt)) <= 0) continue;
        if (!strstr(txt, "drm-driver:")) continue;

        bool is_xe = (strstr(txt, "drm-driver:\txe") != NULL || strstr(txt, "drm-driver: xe") != NULL);
        uint64_t cid = 0;
        bool has_cid = false;
        uint64_t i915_ns = 0;
        uint64_t vram_kb = 0;
        uint64_t xe_cyc[MAX_ENG] = {0};
        uint64_t xe_tot[MAX_ENG] = {0};
        uint32_t xe_cap[MAX_ENG];
        for (int e = 0; e < MAX_ENG; e++) xe_cap[e] = 1;

        char *line = txt;
        while (line && *line) {
            char *nl = strchr(line, '\n');
            if (nl) *nl = '\0';
            if (starts_with(line, "drm-client-id:")) {
                cid = strtoull(line + 14, NULL, 10);
                has_cid = (cid > 0);
            } else if (starts_with(line, "drm-cycles-")) {
                char *col = strchr(line, ':');
                if (col) {
                    int ei = eng_index(line + 11);
                    xe_cyc[ei] += strtoull(col + 1, NULL, 10);
                }
            } else if (starts_with(line, "drm-total-cycles-")) {
                char *col = strchr(line, ':');
                if (col) {
                    int ei = eng_index(line + 17);
                    uint64_t tv = strtoull(col + 1, NULL, 10);
                    if (tv > xe_tot[ei]) xe_tot[ei] = tv;
                }
            } else if (starts_with(line, "drm-engine-capacity-")) {
                char *col = strchr(line, ':');
                if (col) {
                    int ei = eng_index(line + 20);
                    uint32_t cv = (uint32_t)strtoul(col + 1, NULL, 10);
                    if (cv >= 1 && cv <= 16) xe_cap[ei] = cv;
                }
            } else if (starts_with(line, "drm-engine-")) {
                char *col = strchr(line, ':');
                if (col && strstr(col, "ns")) {
                    i915_ns += strtoull(col + 1, NULL, 10);
                }
            } else if (starts_with(line, "drm-resident-")) {
                char *col = strchr(line, ':');
                if (col) {
                    char *end = NULL;
                    uint64_t v = strtoull(col + 1, &end, 10);
                    if (end && v > 0) {
                        while (*end == ' ' || *end == '\t') end++;
                        if (starts_with(end, "MiB")) v *= 1024ULL;
                        else if (starts_with(end, "GiB")) v *= 1048576ULL;
                        else if (*end == 'B' || *end == '\0') v /= 1024ULL;
                        vram_kb += v;
                    }
                }
            }
            line = nl ? (nl + 1) : NULL;
        }
        if (!has_cid) continue;

        GpuClient *gc = gcvec_get_or_add(&g_cur_clients, cid);
        gc->is_xe = is_xe;
        if (vram_kb > gc->vram_kb) gc->vram_kb = vram_kb;
        if (i915_ns > gc->i915_ns) gc->i915_ns = i915_ns;
        for (int e = 0; e < MAX_ENG; e++) {
            if (xe_cyc[e] > gc->xe_cyc[e]) gc->xe_cyc[e] = xe_cyc[e];
            if (xe_tot[e] > gc->xe_tot[e]) gc->xe_tot[e] = xe_tot[e];
            if (xe_cap[e] > gc->xe_cap[e]) gc->xe_cap[e] = xe_cap[e];
        }

        bool dup = false;
        for (uint8_t k = 0; k < pr->n_cids; k++) {
            if (pr->cids[k] == cid) { dup = true; break; }
        }
        if (!dup && pr->n_cids < 8) {
            pr->cids[pr->n_cids++] = cid;
        }
    }
    closedir(d);
}

/* ---------------- SAMPLE Command ---------------- */

static int parse_root_pids(const char *arg, int *out, int max_out) {
    int n = 0;
    const char *p = arg;
    while (*p && n < max_out) {
        while (*p == ' ' || *p == '\t' || *p == ',') p++;
        if (!isdigit((unsigned char)*p)) break;
        char *end = NULL;
        long pid = strtol(p, &end, 10);
        if (end == p) break;
        if (pid > 1) {
            bool dup = false;
            for (int i = 0; i < n; i++) {
                if (out[i] == (int)pid) { dup = true; break; }
            }
            if (!dup) out[n++] = (int)pid;
        }
        p = end;
    }
    return n;
}

/* ---------------- QUICK Command (ultra-light background scalar ticker, < 0.5ms) ---------------- */

static void emit_quick(void) {
    double now = now_monotonic_sec();
    double dt_sec = (g_has_prev_sample && now > g_prev_time) ? (now - g_prev_time) : 1.0;
    if (dt_sec < 0.05) dt_sec = 0.05;
    double dt_ms = dt_sec * 1000.0;

    /* CPU & cores */
    double cpu_pct = 0.0;
    double core_pcts[256];
    int core_cnt = 0;
    {
        FILE *f = fopen("/proc/stat", "r");
        if (f) {
            char line[512];
            while (fgets(line, sizeof(line), f)) {
                if (starts_with(line, "cpu ")) {
                    uint64_t u=0, n=0, s=0, id=0, io=0, irq=0, sirq=0;
                    sscanf(line + 4, "%" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64,
                           &u, &n, &s, &id, &io, &irq, &sirq);
                    uint64_t tot = u + n + s + id + io + irq + sirq;
                    uint64_t idle = id + io;
                    if (g_has_prev_sample && tot > g_prev_cpu_tot) {
                        uint64_t dt = tot - g_prev_cpu_tot;
                        uint64_t di = (idle >= g_prev_cpu_idle) ? (idle - g_prev_cpu_idle) : 0;
                        cpu_pct = (1.0 - (double)di / (double)dt) * 100.0;
                        if (cpu_pct < 0.0) cpu_pct = 0.0;
                        if (cpu_pct > 100.0) cpu_pct = 100.0;
                    }
                    g_prev_cpu_tot = tot;
                    g_prev_cpu_idle = idle;
                } else if (starts_with(line, "cpu") && isdigit((unsigned char)line[3]) && core_cnt < 256) {
                    char *sp = strchr(line, ' ');
                    if (!sp) continue;
                    uint64_t u=0, n=0, s=0, id=0, io=0, irq=0, sirq=0;
                    sscanf(sp, "%" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64,
                           &u, &n, &s, &id, &io, &irq, &sirq);
                    uint64_t tot = u + n + s + id + io + irq + sirq;
                    uint64_t idle = id + io;
                    double cp = 0.0;
                    if (g_has_prev_sample && core_cnt < g_prev_core_cnt && tot > g_prev_core_tot[core_cnt]) {
                        uint64_t dt = tot - g_prev_core_tot[core_cnt];
                        uint64_t di = (idle >= g_prev_core_idle[core_cnt]) ? (idle - g_prev_core_idle[core_cnt]) : 0;
                        cp = (1.0 - (double)di / (double)dt) * 100.0;
                        if (cp < 0.0) cp = 0.0;
                        if (cp > 100.0) cp = 100.0;
                    }
                    core_pcts[core_cnt] = cp;
                    g_prev_core_tot[core_cnt] = tot;
                    g_prev_core_idle[core_cnt] = idle;
                    core_cnt++;
                }
            }
            fclose(f);
        }
    }
    g_prev_core_cnt = core_cnt;

    /* Mean CPU GHz */
    double cpu_ghz = 0.0;
    {
        double sum_khz = 0.0;
        int cnt = 0;
        for (int i = 0; i < g_num_cpus; i++) {
            char p[128];
            uint64_t khz = 0;
            snprintf(p, sizeof(p), "/sys/devices/system/cpu/cpu%d/cpufreq/scaling_cur_freq", i);
            if (read_u64_file(p, &khz) && khz > 0) { sum_khz += (double)khz; cnt++; }
        }
        if (cnt > 0) cpu_ghz = (sum_khz / (double)cnt) / 1e6;
    }

    /* Memory & uptime */
    uint64_t mem_tot=0, mem_av=0, buffers=0, cached=0, sw_tot=0, sw_free=0;
    {
        FILE *f = fopen("/proc/meminfo", "r");
        if (f) {
            char line[256];
            while (fgets(line, sizeof(line), f)) {
                if (starts_with(line, "MemTotal:")) mem_tot = strtoull(line + 9, NULL, 10);
                else if (starts_with(line, "MemAvailable:")) mem_av = strtoull(line + 13, NULL, 10);
                else if (starts_with(line, "Buffers:")) buffers = strtoull(line + 8, NULL, 10);
                else if (starts_with(line, "Cached:")) cached = strtoull(line + 7, NULL, 10);
                else if (starts_with(line, "SwapTotal:")) sw_tot = strtoull(line + 10, NULL, 10);
                else if (starts_with(line, "SwapFree:")) sw_free = strtoull(line + 9, NULL, 10);
            }
            fclose(f);
        }
    }
    uint64_t ram_used_kb = (mem_tot > mem_av) ? (mem_tot - mem_av) : 0;
    uint64_t sw_used_kb = (sw_tot > sw_free) ? (sw_tot - sw_free) : 0;
    double uptime_sec = 0.0;
    {
        char ub[128];
        if (read_file_small("/proc/uptime", ub, sizeof(ub)) > 0) uptime_sec = strtod(ub, NULL);
    }

    /* Temps & battery */
    int temp_c = 0, nvme_temp_c = 0;
    int64_t tv = 0;
    if (g_cpu_temp_path[0] && read_i64_file(g_cpu_temp_path, &tv) && tv > 0) temp_c = (int)(tv / 1000);
    if (g_nvme_temp_path[0] && read_i64_file(g_nvme_temp_path, &tv) && tv > 0) nvme_temp_c = (int)(tv / 1000);

    int bat_pct = -1;
    char bat_status[32] = "";
    double bat_watts = 0.0;
    if (g_bat_dir[0]) {
        char p[256];
        int64_t cap = -1, pnow = 0;
        snprintf(p, sizeof(p), "%s/capacity", g_bat_dir);
        if (read_i64_file(p, &cap)) bat_pct = (int)cap;
        snprintf(p, sizeof(p), "%s/status", g_bat_dir);
        if (read_file_small(p, bat_status, sizeof(bat_status)) > 0) trim_inplace(bat_status);
        snprintf(p, sizeof(p), "%s/power_now", g_bat_dir);
        if (read_i64_file(p, &pnow) && pnow > 0) bat_watts = (double)pnow / 1e6;
    }

    /* Disk I/O */
    uint64_t dr_b = 0, dw_b = 0, dio_ms = 0;
    {
        FILE *f = fopen("/proc/diskstats", "r");
        if (f) {
            char line[512];
            while (fgets(line, sizeof(line), f)) {
                char name[64];
                uint64_t rsec=0, wsec=0, ms_io=0, dummy;
                int sc = sscanf(line,
                    "%" SCNu64 " %" SCNu64 " %63s %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64
                    " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64,
                    &dummy, &dummy, name, &dummy, &dummy, &rsec, &dummy,
                    &dummy, &dummy, &wsec, &dummy, &dummy, &ms_io);
                if (sc >= 13) {
                    bool is_nvme = starts_with(name, "nvme") && strchr(name, 'p') == NULL;
                    bool is_sd = (starts_with(name, "sd") || starts_with(name, "vd")) && strlen(name) == 3;
                    if (is_nvme || is_sd) { dr_b += rsec * 512ULL; dw_b += wsec * 512ULL; dio_ms += ms_io; }
                }
            }
            fclose(f);
        }
    }
    double disk_r_bps = 0.0, disk_w_bps = 0.0, disk_active_pct = 0.0;
    if (g_has_prev_disk && dr_b >= g_prev_disk_r && dw_b >= g_prev_disk_w) {
        disk_r_bps = (double)(dr_b - g_prev_disk_r) / dt_sec;
        disk_w_bps = (double)(dw_b - g_prev_disk_w) / dt_sec;
        if (dio_ms >= g_prev_disk_io_ms) {
            disk_active_pct = ((double)(dio_ms - g_prev_disk_io_ms) / dt_ms) * 100.0;
            if (disk_active_pct > 100.0) disk_active_pct = 100.0;
        }
    }
    g_prev_disk_r = dr_b;
    g_prev_disk_w = dw_b;
    g_prev_disk_io_ms = dio_ms;
    g_has_prev_disk = true;

    /* Network I/O */
    uint64_t nrx = 0, ntx = 0;
    {
        FILE *f = fopen("/proc/net/dev", "r");
        if (f) {
            char line[512];
            while (fgets(line, sizeof(line), f)) {
                char *col = strchr(line, ':');
                if (!col) continue;
                *col = '\0';
                char iface[64];
                copy_trunc(iface, sizeof(iface), line);
                trim_inplace(iface);
                if (strcmp(iface, "lo") == 0) continue;
                uint64_t rb=0, tb=0, d=0;
                int sc = sscanf(col + 1,
                    "%" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64,
                    &rb, &d, &d, &d, &d, &d, &d, &d, &tb);
                if (sc >= 9) { nrx += rb; ntx += tb; }
            }
            fclose(f);
        }
    }
    double net_rx_bps = 0.0, net_tx_bps = 0.0;
    if (g_has_prev_net && nrx >= g_prev_net_rx && ntx >= g_prev_net_tx) {
        net_rx_bps = (double)(nrx - g_prev_net_rx) / dt_sec;
        net_tx_bps = (double)(ntx - g_prev_net_tx) / dt_sec;
    }
    g_prev_net_rx = nrx;
    g_prev_net_tx = ntx;
    g_has_prev_net = true;

    int wifi_signal_pct = 0;
    {
        FILE *f = fopen("/proc/net/wireless", "r");
        if (f) {
            char line[256];
            while (fgets(line, sizeof(line), f)) {
                char *col = strchr(line, ':');
                if (!col) continue;
                double qual = 0.0;
                unsigned status = 0;
                if (sscanf(col + 1, "%u %lf", &status, &qual) >= 2 && qual > 0.0) {
                    wifi_signal_pct = (int)(qual * 100.0 / 70.0 + 0.5);
                    if (wifi_signal_pct > 100) wifi_signal_pct = 100;
                    break;
                }
            }
            fclose(f);
        }
    }

    /* Quick GPU freq / busy fallback (zero fdinfo scanning) */
    int gpu_cur_mhz = 0, gpu_max_mhz = 0;
    int64_t mv = 0;
    if (g_gpu_act_path[0] && read_i64_file(g_gpu_act_path, &mv) && mv >= 0) gpu_cur_mhz = (int)mv;
    if (g_gpu_max_path[0] && read_i64_file(g_gpu_max_path, &mv) && mv > 0) gpu_max_mhz = (int)mv;
    double gpu_pct = 0.0;
    int64_t busy_val = -1;
    if (g_gpu_busy_path[0] && read_i64_file(g_gpu_busy_path, &busy_val) && busy_val >= 0) {
        gpu_pct = (double)busy_val;
    } else if (gpu_cur_mhz > 0 && gpu_max_mhz > 0) {
        gpu_pct = ((double)gpu_cur_mhz * 100.0) / (double)gpu_max_mhz;
        if (gpu_pct > 100.0) gpu_pct = 100.0;
    }

    g_prev_time = now;
    g_has_prev_sample = true;

    Buf b;
    buf_init(&b, 2048);
    buf_printf(&b,
        "{\"type\":\"quick\",\"cpuPct\":%.1f,\"cpuGhz\":%.2f,\"tempC\":%d,\"nvmeTempC\":%d"
        ",\"ramUsedKb\":%" PRIu64 ",\"ramTotalKb\":%" PRIu64 ",\"cachedKb\":%" PRIu64 ",\"buffersKb\":%" PRIu64
        ",\"swapUsedKb\":%" PRIu64 ",\"swapTotalKb\":%" PRIu64
        ",\"diskReadBps\":%.0f,\"diskWriteBps\":%.0f,\"diskActivePct\":%.1f"
        ",\"netRxBps\":%.0f,\"netTxBps\":%.0f,\"wifiSignalPct\":%d"
        ",\"gpuPct\":%.1f,\"gpuCurMhz\":%d,\"gpuMaxMhz\":%d"
        ",\"batPct\":%d,\"batWatts\":%.1f,\"batStatus\":",
        cpu_pct, cpu_ghz, temp_c, nvme_temp_c,
        ram_used_kb, mem_tot, cached, buffers,
        sw_used_kb, sw_tot,
        disk_r_bps, disk_w_bps, disk_active_pct,
        net_rx_bps, net_tx_bps, wifi_signal_pct,
        gpu_pct, gpu_cur_mhz, gpu_max_mhz,
        bat_pct, bat_watts);
    buf_json_str(&b, bat_status);
    buf_printf(&b, ",\"uptimeSec\":%.0f,\"corePcts\":[", uptime_sec);
    for (int i = 0; i < core_cnt; i++) {
        if (i > 0) buf_raw(&b, ",", 1);
        buf_printf(&b, "%d", (int)(core_pcts[i] + 0.5));
    }
    buf_str(&b, "]}\n");

    fwrite(b.data, 1, b.len, stdout);
    fflush(stdout);
    buf_free(&b);
}

static void emit_sample(const char *roots_arg, bool scan_gpu) {
    double now = now_monotonic_sec();
    double dt_sec = (g_has_prev_sample && now > g_prev_time) ? (now - g_prev_time) : 1.0;
    if (dt_sec < 0.05) dt_sec = 0.05;
    double dt_ms = dt_sec * 1000.0;
    double gpu_dt_sec = (g_has_prev_gpu && now > g_prev_gpu_time) ? (now - g_prev_gpu_time) : dt_sec;
    if (gpu_dt_sec < 0.05) gpu_dt_sec = 0.05;
    double dt_ns = gpu_dt_sec * 1e9;
    double sock_dt_sec = (g_has_prev_socks && now > g_prev_sock_time) ? (now - g_prev_sock_time) : dt_sec;
    if (sock_dt_sec < 0.05) sock_dt_sec = 0.05;

    /* 1. /proc/stat CPU & cores */
    double cpu_pct = 0.0;
    double core_pcts[256];
    int core_cnt = 0;
    {
        FILE *f = fopen("/proc/stat", "r");
        if (f) {
            char line[512];
            while (fgets(line, sizeof(line), f)) {
                if (starts_with(line, "cpu ")) {
                    uint64_t u=0, n=0, s=0, id=0, io=0, irq=0, sirq=0;
                    sscanf(line + 4, "%" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64,
                           &u, &n, &s, &id, &io, &irq, &sirq);
                    uint64_t tot = u + n + s + id + io + irq + sirq;
                    uint64_t idle = id + io;
                    if (g_has_prev_sample && tot > g_prev_cpu_tot) {
                        uint64_t dt = tot - g_prev_cpu_tot;
                        uint64_t di = (idle >= g_prev_cpu_idle) ? (idle - g_prev_cpu_idle) : 0;
                        cpu_pct = (1.0 - (double)di / (double)dt) * 100.0;
                        if (cpu_pct < 0.0) cpu_pct = 0.0;
                        if (cpu_pct > 100.0) cpu_pct = 100.0;
                    }
                    g_prev_cpu_tot = tot;
                    g_prev_cpu_idle = idle;
                } else if (starts_with(line, "cpu") && isdigit((unsigned char)line[3]) && core_cnt < 256) {
                    char *sp = strchr(line, ' ');
                    if (!sp) continue;
                    uint64_t u=0, n=0, s=0, id=0, io=0, irq=0, sirq=0;
                    sscanf(sp, "%" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64,
                           &u, &n, &s, &id, &io, &irq, &sirq);
                    uint64_t tot = u + n + s + id + io + irq + sirq;
                    uint64_t idle = id + io;
                    double cp = 0.0;
                    if (g_has_prev_sample && core_cnt < g_prev_core_cnt && tot > g_prev_core_tot[core_cnt]) {
                        uint64_t dt = tot - g_prev_core_tot[core_cnt];
                        uint64_t di = (idle >= g_prev_core_idle[core_cnt]) ? (idle - g_prev_core_idle[core_cnt]) : 0;
                        cp = (1.0 - (double)di / (double)dt) * 100.0;
                        if (cp < 0.0) cp = 0.0;
                        if (cp > 100.0) cp = 100.0;
                    }
                    core_pcts[core_cnt] = cp;
                    g_prev_core_tot[core_cnt] = tot;
                    g_prev_core_idle[core_cnt] = idle;
                    core_cnt++;
                }
            }
            fclose(f);
        }
    }
    g_prev_core_cnt = core_cnt;

    /* 2. Mean CPU frequency (GHz) */
    double cpu_ghz = 0.0;
    {
        double sum_khz = 0.0;
        int cnt = 0;
        for (int i = 0; i < g_num_cpus; i++) {
            char p[128];
            uint64_t khz = 0;
            snprintf(p, sizeof(p), "/sys/devices/system/cpu/cpu%d/cpufreq/scaling_cur_freq", i);
            if (read_u64_file(p, &khz) && khz > 0) {
                sum_khz += (double)khz;
                cnt++;
            }
        }
        if (cnt > 0) cpu_ghz = (sum_khz / (double)cnt) / 1e6;
    }

    /* 3. /proc/meminfo & /proc/uptime */
    uint64_t mem_tot=0, mem_av=0, buffers=0, cached=0, sw_tot=0, sw_free=0;
    {
        FILE *f = fopen("/proc/meminfo", "r");
        if (f) {
            char line[256];
            while (fgets(line, sizeof(line), f)) {
                if (starts_with(line, "MemTotal:")) mem_tot = strtoull(line + 9, NULL, 10);
                else if (starts_with(line, "MemAvailable:")) mem_av = strtoull(line + 13, NULL, 10);
                else if (starts_with(line, "Buffers:")) buffers = strtoull(line + 8, NULL, 10);
                else if (starts_with(line, "Cached:")) cached = strtoull(line + 7, NULL, 10);
                else if (starts_with(line, "SwapTotal:")) sw_tot = strtoull(line + 10, NULL, 10);
                else if (starts_with(line, "SwapFree:")) sw_free = strtoull(line + 9, NULL, 10);
            }
            fclose(f);
        }
    }
    uint64_t ram_used_kb = (mem_tot > mem_av) ? (mem_tot - mem_av) : 0;
    uint64_t sw_used_kb = (sw_tot > sw_free) ? (sw_tot - sw_free) : 0;
    double uptime_sec = 0.0;
    {
        char ub[128];
        if (read_file_small("/proc/uptime", ub, sizeof(ub)) > 0) uptime_sec = strtod(ub, NULL);
    }

    /* 4. Temps & Battery */
    int temp_c = 0, nvme_temp_c = 0;
    int64_t tv = 0;
    if (g_cpu_temp_path[0] && read_i64_file(g_cpu_temp_path, &tv) && tv > 0) temp_c = (int)(tv / 1000);
    if (g_nvme_temp_path[0] && read_i64_file(g_nvme_temp_path, &tv) && tv > 0) nvme_temp_c = (int)(tv / 1000);

    int bat_pct = -1;
    char bat_status[32] = "";
    double bat_watts = 0.0;
    if (g_bat_dir[0]) {
        char p[256];
        int64_t cap = -1, pnow = 0;
        snprintf(p, sizeof(p), "%s/capacity", g_bat_dir);
        if (read_i64_file(p, &cap)) bat_pct = (int)cap;
        snprintf(p, sizeof(p), "%s/status", g_bat_dir);
        if (read_file_small(p, bat_status, sizeof(bat_status)) > 0) trim_inplace(bat_status);
        snprintf(p, sizeof(p), "%s/power_now", g_bat_dir);
        if (read_i64_file(p, &pnow) && pnow > 0) bat_watts = (double)pnow / 1e6;
    }

    /* 5. Disk I/O (/proc/diskstats) */
    uint64_t dr_b = 0, dw_b = 0, dio_ms = 0;
    {
        FILE *f = fopen("/proc/diskstats", "r");
        if (f) {
            char line[512];
            while (fgets(line, sizeof(line), f)) {
                char name[64];
                uint64_t rsec=0, wsec=0, ms_io=0;
                uint64_t dummy;
                int scanned = sscanf(line,
                    "%" SCNu64 " %" SCNu64 " %63s %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64
                    " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64,
                    &dummy, &dummy, name, &dummy, &dummy, &rsec, &dummy,
                    &dummy, &dummy, &wsec, &dummy, &dummy, &ms_io);
                if (scanned >= 13) {
                    bool is_nvme = starts_with(name, "nvme") && strchr(name, 'p') == NULL;
                    bool is_sd = (starts_with(name, "sd") || starts_with(name, "vd")) && strlen(name) == 3;
                    if (is_nvme || is_sd) {
                        dr_b += rsec * 512ULL;
                        dw_b += wsec * 512ULL;
                        dio_ms += ms_io;
                    }
                }
            }
            fclose(f);
        }
    }
    double disk_r_bps = 0.0, disk_w_bps = 0.0, disk_active_pct = 0.0;
    if (g_has_prev_disk && dr_b >= g_prev_disk_r && dw_b >= g_prev_disk_w) {
        disk_r_bps = (double)(dr_b - g_prev_disk_r) / dt_sec;
        disk_w_bps = (double)(dw_b - g_prev_disk_w) / dt_sec;
        if (dio_ms >= g_prev_disk_io_ms) {
            disk_active_pct = ((double)(dio_ms - g_prev_disk_io_ms) / dt_ms) * 100.0;
            if (disk_active_pct > 100.0) disk_active_pct = 100.0;
        }
    }
    g_prev_disk_r = dr_b;
    g_prev_disk_w = dw_b;
    g_prev_disk_io_ms = dio_ms;
    g_has_prev_disk = true;

    /* 6. Network I/O (/proc/net/dev + /proc/net/wireless) */
    uint64_t nrx = 0, ntx = 0;
    {
        FILE *f = fopen("/proc/net/dev", "r");
        if (f) {
            char line[512];
            while (fgets(line, sizeof(line), f)) {
                char *col = strchr(line, ':');
                if (!col) continue;
                *col = '\0';
                char iface[64];
                copy_trunc(iface, sizeof(iface), line);
                trim_inplace(iface);
                if (strcmp(iface, "lo") == 0) continue;
                uint64_t rb=0, tb=0, d=0;
                int sc = sscanf(col + 1,
                    "%" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64,
                    &rb, &d, &d, &d, &d, &d, &d, &d, &tb);
                if (sc >= 9) { nrx += rb; ntx += tb; }
            }
            fclose(f);
        }
    }
    double net_rx_bps = 0.0, net_tx_bps = 0.0;
    if (g_has_prev_net && nrx >= g_prev_net_rx && ntx >= g_prev_net_tx) {
        net_rx_bps = (double)(nrx - g_prev_net_rx) / dt_sec;
        net_tx_bps = (double)(ntx - g_prev_net_tx) / dt_sec;
    }
    g_prev_net_rx = nrx;
    g_prev_net_tx = ntx;
    g_has_prev_net = true;

    int wifi_signal_pct = 0;
    {
        FILE *f = fopen("/proc/net/wireless", "r");
        if (f) {
            char line[256];
            while (fgets(line, sizeof(line), f)) {
                char *col = strchr(line, ':');
                if (!col) continue;
                double qual = 0.0;
                unsigned status = 0;
                if (sscanf(col + 1, "%u %lf", &status, &qual) >= 2 && qual > 0.0) {
                    wifi_signal_pct = (int)(qual * 100.0 / 70.0 + 0.5);
                    if (wifi_signal_pct > 100) wifi_signal_pct = 100;
                    break;
                }
            }
            fclose(f);
        }
    }

    /* 7. GPU frequencies */
    int gpu_cur_mhz = 0, gpu_max_mhz = 0;
    int64_t mv = 0;
    if (g_gpu_act_path[0] && read_i64_file(g_gpu_act_path, &mv) && mv >= 0) gpu_cur_mhz = (int)mv;
    if (g_gpu_max_path[0] && read_i64_file(g_gpu_max_path, &mv) && mv > 0) gpu_max_mhz = (int)mv;

    /* 8. Scan /proc/<pid> (dump TCP sockets first when scan_gpu == true) */
    if (scan_gpu) dump_tcp_sockets(sock_dt_sec);
    gcvec_clear(&g_cur_clients);
    size_t pcap = 512, plen = 0;
    ProcRec *procs = (ProcRec *)malloc(pcap * sizeof(ProcRec));
    if (!procs) exit(1);
    int threads_total = 0;
    int self_pid = (int)getpid();

    DIR *pd = opendir("/proc");
    if (pd) {
        struct dirent *de;
        char path[128], sbuf[1024], iobuf[512];
        while ((de = readdir(pd)) != NULL) {
            if (!isdigit((unsigned char)de->d_name[0])) continue;
            int pid = atoi(de->d_name);
            if (pid <= 0 || pid == self_pid) continue;

            snprintf(path, sizeof(path), "/proc/%d/stat", pid);
            if (read_file_small(path, sbuf, sizeof(sbuf)) <= 0) continue;

            char *lp = strchr(sbuf, '(');
            char *rp = strrchr(sbuf, ')');
            if (!lp || !rp || rp <= lp) continue;

            if (plen == pcap) {
                pcap *= 2;
                procs = (ProcRec *)realloc(procs, pcap * sizeof(ProcRec));
                if (!procs) exit(1);
            }
            ProcRec *pr = &procs[plen];
            memset(pr, 0, sizeof(*pr));
            pr->pid = pid;
            size_t clen = (size_t)(rp - lp - 1);
            if (clen >= sizeof(pr->comm)) clen = sizeof(pr->comm) - 1;
            memcpy(pr->comm, lp + 1, clen);
            pr->comm[clen] = '\0';

            /* Fields after ") ": state(3) ppid(4) ... utime(14) stime(15) ... num_threads(20) ... starttime(22) ... rss(24) */
            if (rp[1] != ' ' || rp[2] == '\0') continue;
            char state = 'S';
            int ppid = 0, threads = 1;
            uint64_t utime = 0, stime = 0, starttime = 0;
            int64_t rss_pages = 0;
            char *tok = rp + 2;
            int field = 3;
            while (*tok && field <= 24) {
                while (*tok == ' ') tok++;
                if (!*tok) break;
                char *end = tok;
                while (*end && *end != ' ') end++;
                if (field == 3) state = *tok;
                else if (field == 4) ppid = atoi(tok);
                else if (field == 14) utime = strtoull(tok, NULL, 10);
                else if (field == 15) stime = strtoull(tok, NULL, 10);
                else if (field == 20) threads = atoi(tok);
                else if (field == 22) starttime = strtoull(tok, NULL, 10);
                else if (field == 24) rss_pages = strtoll(tok, NULL, 10);
                tok = end;
                field++;
            }
            pr->state = state;
            pr->ppid = ppid;
            pr->threads = threads > 0 ? threads : 1;
            pr->ticks = utime + stime;
            pr->starttime = starttime;
            pr->rss_kb = (rss_pages > 0) ? ((uint64_t)rss_pages * (uint64_t)g_page_kb) : 0;
            threads_total += pr->threads;

            /* Read /proc/<pid>/io (best-effort for user-owned procs) */
            if (pr->rss_kb > 0) {
                snprintf(path, sizeof(path), "/proc/%d/io", pid);
                if (read_file_small(path, iobuf, sizeof(iobuf)) > 0) {
                    char *rb = strstr(iobuf, "read_bytes:");
                    char *wb = strstr(iobuf, "write_bytes:");
                    if (rb && wb) {
                        pr->rbytes = strtoull(rb + 11, NULL, 10);
                        pr->wbytes = strtoull(wb + 12, NULL, 10);
                        pr->has_io = true;
                    }
                }
                if (scan_gpu) scan_proc_fds(pr, true, g_cur_socks.len > 0);
            }

            /* Delta vs previous sample (verify starttime to guard against PID reuse) */
            const PrevProc *prev = find_prev_proc(pid);
            if (g_has_prev_sample && prev && prev->starttime == pr->starttime) {
                if (pr->ticks >= prev->ticks) {
                    double d_ticks = (double)(pr->ticks - prev->ticks);
                    double p_cpu = (d_ticks * 100.0) / ((double)g_clk_tck * dt_sec * (double)g_num_cpus);
                    if (p_cpu < 0.0) p_cpu = 0.0;
                    if (p_cpu > 100.0) p_cpu = 100.0;
                    pr->cpu_pct = p_cpu;
                }
                if (pr->has_io && prev->has_io) {
                    if (pr->rbytes >= prev->rbytes) pr->disk_r_bps = (double)(pr->rbytes - prev->rbytes) / dt_sec;
                    if (pr->wbytes >= prev->wbytes) pr->disk_w_bps = (double)(pr->wbytes - prev->wbytes) / dt_sec;
                }
            }

            plen++;
        }
        closedir(pd);
    }

    /* 9. Compute per-DRM-client GPU% deltas once (or reuse cached GPU rates when scan_gpu == false) */
    double gpu_pct = g_last_gpu_pct;
    uint64_t gpu_total_vram_kb = g_last_gpu_vram_kb;

    if (scan_gpu) {
        double eng_global_pct[MAX_ENG] = {0};
        double i915_global_pct = 0.0;
        gpu_total_vram_kb = 0;

        for (size_t i = 0; i < g_cur_clients.len; i++) {
            GpuClient *cur = &g_cur_clients.items[i];
            gpu_total_vram_kb += cur->vram_kb;
            cur->pct = 0.0;
            if (!g_has_prev_gpu) continue;
            GpuClient *prev = gcvec_find(&g_prev_clients, cur->cid);
            if (!prev) continue;
            if (cur->is_xe) {
                double csum = 0.0;
                for (int e = 0; e < MAX_ENG; e++) {
                    if (cur->xe_cyc[e] >= prev->xe_cyc[e] && cur->xe_tot[e] > prev->xe_tot[e]) {
                        double dc = (double)(cur->xe_cyc[e] - prev->xe_cyc[e]);
                        double dt = (double)(cur->xe_tot[e] - prev->xe_tot[e]);
                        double ep = (dc / (dt * (double)cur->xe_cap[e])) * 100.0;
                        if (ep > 100.0) ep = 100.0;
                        eng_global_pct[e] += ep;
                        if (ep > csum) csum = ep;
                    }
                }
                cur->pct = csum > 100.0 ? 100.0 : csum;
            } else if (cur->i915_ns >= prev->i915_ns && dt_ns > 0.0) {
                double p = ((double)(cur->i915_ns - prev->i915_ns) / dt_ns) * 100.0;
                if (p > 100.0) p = 100.0;
                cur->pct = p;
                i915_global_pct += p;
            }
        }

        int64_t busy_val = -1;
        if (g_gpu_busy_path[0] && read_i64_file(g_gpu_busy_path, &busy_val) && busy_val >= 0) {
            gpu_pct = (double)busy_val;
        } else {
            double max_eng = i915_global_pct;
            for (int e = 0; e < MAX_ENG; e++) {
                double clamped = eng_global_pct[e] > 100.0 ? 100.0 : eng_global_pct[e];
                if (clamped > max_eng) max_eng = clamped;
            }
            gpu_pct = max_eng > 100.0 ? 100.0 : max_eng;
        }

        for (size_t i = 0; i < plen; i++) {
            ProcRec *pr = &procs[i];
            double gp = 0.0;
            uint64_t vr = 0;
            for (uint8_t k = 0; k < pr->n_cids; k++) {
                GpuClient *gc = gcvec_find(&g_cur_clients, pr->cids[k]);
                if (!gc) continue;
                gp += gc->pct;
                vr += gc->vram_kb;
            }
            pr->gpu_pct = gp > 100.0 ? 100.0 : gp;
            pr->vram_kb = vr;
        }

        g_last_gpu_pct = gpu_pct;
        g_last_gpu_vram_kb = gpu_total_vram_kb;
    } else {
        for (size_t i = 0; i < plen; i++) {
            const CachedProcRate *cr = find_cached_rate(procs[i].pid);
            if (cr) {
                procs[i].gpu_pct = cr->gpu_pct;
                procs[i].vram_kb = cr->vram_kb;
                procs[i].net_rx_bps = cr->net_rx_bps;
                procs[i].net_tx_bps = cr->net_tx_bps;
            }
        }
    }

    /* Sort by PID for fast lookup + store prev snapshot + cached rates */
    qsort(procs, plen, sizeof(ProcRec), cmp_proc_pid);

    PrevProc *new_prev = (PrevProc *)malloc((plen ? plen : 1) * sizeof(PrevProc));
    CachedProcRate *new_cache = (CachedProcRate *)malloc((plen ? plen : 1) * sizeof(CachedProcRate));
    if (!new_prev || !new_cache) exit(1);
    for (size_t i = 0; i < plen; i++) {
        new_prev[i].pid = procs[i].pid;
        new_prev[i].ticks = procs[i].ticks;
        new_prev[i].starttime = procs[i].starttime;
        new_prev[i].rbytes = procs[i].rbytes;
        new_prev[i].wbytes = procs[i].wbytes;
        new_prev[i].has_io = procs[i].has_io;

        new_cache[i].pid = procs[i].pid;
        new_cache[i].cpu_pct = procs[i].cpu_pct;
        new_cache[i].gpu_pct = procs[i].gpu_pct;
        new_cache[i].vram_kb = procs[i].vram_kb;
        new_cache[i].disk_r_bps = procs[i].disk_r_bps;
        new_cache[i].disk_w_bps = procs[i].disk_w_bps;
        new_cache[i].net_rx_bps = procs[i].net_rx_bps;
        new_cache[i].net_tx_bps = procs[i].net_tx_bps;
        new_cache[i].rss_kb = procs[i].rss_kb;
    }
    free(g_prev_procs);
    g_prev_procs = new_prev;
    g_prev_procs_len = plen;
    free(g_cached_rates);
    g_cached_rates = new_cache;
    g_cached_rates_len = plen;

    /* Swap cur_clients -> prev_clients only on real GPU scans */
    if (scan_gpu) {
        GpuClientVec tmp_gc = g_prev_clients;
        g_prev_clients = g_cur_clients;
        g_cur_clients = tmp_gc;
        g_prev_gpu_time = now;
        g_has_prev_gpu = true;
    }

    g_prev_time = now;
    g_has_prev_sample = true;

    /* 10. Build JSON output */
    Buf b;
    buf_init(&b, 32768);
    buf_printf(&b,
        "{\"type\":\"sample\",\"cpuPct\":%.1f,\"cpuGhz\":%.2f,\"tempC\":%d,\"nvmeTempC\":%d"
        ",\"ramUsedKb\":%" PRIu64 ",\"ramTotalKb\":%" PRIu64 ",\"cachedKb\":%" PRIu64 ",\"buffersKb\":%" PRIu64
        ",\"swapUsedKb\":%" PRIu64 ",\"swapTotalKb\":%" PRIu64
        ",\"diskReadBps\":%.0f,\"diskWriteBps\":%.0f,\"diskActivePct\":%.1f"
        ",\"netRxBps\":%.0f,\"netTxBps\":%.0f,\"wifiSignalPct\":%d"
        ",\"gpuPct\":%.1f,\"gpuCurMhz\":%d,\"gpuMaxMhz\":%d,\"gpuVramKb\":%" PRIu64
        ",\"batPct\":%d,\"batWatts\":%.1f,\"batStatus\":",
        cpu_pct, cpu_ghz, temp_c, nvme_temp_c,
        ram_used_kb, mem_tot, cached, buffers,
        sw_used_kb, sw_tot,
        disk_r_bps, disk_w_bps, disk_active_pct,
        net_rx_bps, net_tx_bps, wifi_signal_pct,
        gpu_pct, gpu_cur_mhz, gpu_max_mhz, gpu_total_vram_kb,
        bat_pct, bat_watts);
    buf_json_str(&b, bat_status);
    buf_printf(&b, ",\"uptimeSec\":%.0f,\"threadsTotal\":%d,\"procsTotal\":%zu,\"corePcts\":[",
               uptime_sec, threads_total, plen);
    for (int i = 0; i < core_cnt; i++) {
        if (i > 0) buf_raw(&b, ",", 1);
        buf_printf(&b, "%d", (int)(core_pcts[i] + 0.5));
    }
    buf_str(&b, "],\"tree\":{");

    /* Build parent->children adjacency list for requested window roots */
    int roots[64];
    int n_roots = roots_arg ? parse_root_pids(roots_arg, roots, 64) : 0;
    if (n_roots > 0 && plen > 0) {
        int *head = (int *)malloc(plen * sizeof(int));
        int *next = (int *)malloc(plen * sizeof(int));
        uint8_t *seen = (uint8_t *)malloc(plen);
        int *stack = (int *)malloc(plen * sizeof(int));
        int *desc = (int *)malloc(plen * sizeof(int));
        uint64_t *tree_cids = (uint64_t *)malloc(256 * sizeof(uint64_t));
        uint32_t *tree_socks = (uint32_t *)malloc(512 * sizeof(uint32_t));
        if (!head || !next || !seen || !stack || !desc || !tree_cids || !tree_socks) exit(1);
        for (size_t i = 0; i < plen; i++) { head[i] = -1; next[i] = -1; }
        for (size_t i = 0; i < plen; i++) {
            int ppid = procs[i].ppid;
            if (ppid <= 0) continue;
            ProcRec key;
            key.pid = ppid;
            ProcRec *par = (ProcRec *)bsearch(&key, procs, plen, sizeof(ProcRec), cmp_proc_pid);
            if (!par || par == &procs[i]) continue;
            int pi = (int)(par - procs);
            next[i] = head[pi];
            head[pi] = (int)i;
        }

        bool first_tree = true;
        for (int r = 0; r < n_roots; r++) {
            ProcRec key;
            key.pid = roots[r];
            ProcRec *rp = (ProcRec *)bsearch(&key, procs, plen, sizeof(ProcRec), cmp_proc_pid);
            if (!rp) continue;
            int ri = (int)(rp - procs);
            memset(seen, 0, plen);
            int top = 0, ndesc = 0, n_tc = 0, n_ts = 0;
            stack[top++] = ri;
            seen[ri] = 1;

            double t_cpu = 0.0, t_dr = 0.0, t_dw = 0.0, t_nrx = 0.0, t_ntx = 0.0;
            uint64_t t_rss = 0;
            while (top > 0) {
                int ci = stack[--top];
                const ProcRec *cp = &procs[ci];
                t_cpu += cp->cpu_pct;
                t_rss += cp->rss_kb;
                t_dr += cp->disk_r_bps;
                t_dw += cp->disk_w_bps;
                for (uint8_t k = 0; k < cp->n_cids; k++) {
                    bool dup = false;
                    for (int m = 0; m < n_tc; m++) {
                        if (tree_cids[m] == cp->cids[k]) { dup = true; break; }
                    }
                    if (!dup && n_tc < 256) tree_cids[n_tc++] = cp->cids[k];
                }
                if (scan_gpu) {
                    for (uint8_t k = 0; k < cp->n_socks; k++) {
                        bool dup = false;
                        for (int m = 0; m < n_ts; m++) {
                            if (tree_socks[m] == cp->sock_inodes[k]) { dup = true; break; }
                        }
                        if (!dup && n_ts < 512) tree_socks[n_ts++] = cp->sock_inodes[k];
                    }
                } else {
                    t_nrx += cp->net_rx_bps;
                    t_ntx += cp->net_tx_bps;
                }
                desc[ndesc++] = ci;
                for (int e = head[ci]; e != -1; e = next[e]) {
                    if (!seen[e]) {
                        seen[e] = 1;
                        stack[top++] = e;
                    }
                }
            }
            if (t_cpu > 100.0) t_cpu = 100.0;

            if (scan_gpu && g_cur_socks.len > 0) {
                for (int m = 0; m < n_ts; m++) {
                    SockRec key;
                    memset(&key, 0, sizeof(key));
                    key.inode = tree_socks[m];
                    const SockRec *sr = (const SockRec *)bsearch(&key, g_cur_socks.items, g_cur_socks.len, sizeof(SockRec), cmp_sock_inode);
                    if (sr) {
                        t_nrx += sr->rx_bps;
                        t_ntx += sr->tx_bps;
                    }
                }
            }

            double t_gpu = 0.0;
            uint64_t t_vram = 0;
            if (scan_gpu) {
                for (int m = 0; m < n_tc; m++) {
                    GpuClient *gc = gcvec_find(&g_prev_clients, tree_cids[m]);
                    if (!gc) continue;
                    t_gpu += gc->pct;
                    t_vram += gc->vram_kb;
                }
            } else {
                for (int m = 0; m < ndesc; m++) {
                    t_gpu += procs[desc[m]].gpu_pct;
                    t_vram += procs[desc[m]].vram_kb;
                }
            }
            if (t_gpu > 100.0) t_gpu = 100.0;

            if (!first_tree) buf_raw(&b, ",", 1);
            first_tree = false;
            buf_printf(&b, "\"%d\":{\"cpu\":%.1f,\"rssKb\":%" PRIu64 ",\"diskReadBps\":%.0f,\"diskWriteBps\":%.0f,\"netRxBps\":%.0f,\"netTxBps\":%.0f,\"gpu\":%.1f,\"vramKb\":%" PRIu64 ",\"count\":%d,\"pids\":[",
                       roots[r], t_cpu, t_rss, t_dr, t_dw, t_nrx, t_ntx, t_gpu, t_vram, ndesc);
            for (int m = 0; m < ndesc; m++) {
                if (m > 0) buf_raw(&b, ",", 1);
                buf_printf(&b, "%d", procs[desc[m]].pid);
            }
            buf_str(&b, "],\"children\":[");
            /* Sort non-root descendants with rss > 0 */
            int nkids = 0;
            for (int m = 1; m < ndesc; m++) {
                if (procs[desc[m]].rss_kb > 0) desc[nkids++] = desc[m];
            }
            g_sort_procs_ref = procs;
            if (nkids > 1) qsort(desc, (size_t)nkids, sizeof(int), cmp_child_idx);
            int limit = nkids > 14 ? 14 : nkids;
            for (int m = 0; m < limit; m++) {
                const ProcRec *cp = &procs[desc[m]];
                if (m > 0) buf_raw(&b, ",", 1);
                buf_printf(&b, "{\"pid\":%d,\"comm\":", cp->pid);
                buf_json_str(&b, cp->comm);
                char st_s[2] = { cp->state, '\0' };
                buf_str(&b, ",\"state\":");
                buf_json_str(&b, st_s);
                buf_printf(&b, ",\"threads\":%d,\"cpu\":%.1f,\"rssKb\":%" PRIu64 ",\"diskReadBps\":%.0f,\"diskWriteBps\":%.0f,\"netRxBps\":%.0f,\"netTxBps\":%.0f,\"gpu\":%.1f,\"vramKb\":%" PRIu64 "}",
                           cp->threads, cp->cpu_pct, cp->rss_kb, cp->disk_r_bps, cp->disk_w_bps, cp->net_rx_bps, cp->net_tx_bps, cp->gpu_pct, cp->vram_kb);
            }
            buf_str(&b, "]}");
        }
        free(head);
        free(next);
        free(seen);
        free(stack);
        free(desc);
        free(tree_cids);
        free(tree_socks);
    }
    buf_str(&b, "},\"procs\":[");

    /* Emit top 160 non-zero-RSS processes */
    size_t n_valid = 0;
    ProcRec *ranked = (ProcRec *)malloc((plen ? plen : 1) * sizeof(ProcRec));
    if (!ranked) exit(1);
    for (size_t i = 0; i < plen; i++) {
        if (procs[i].rss_kb > 0) ranked[n_valid++] = procs[i];
    }
    if (n_valid > 1) qsort(ranked, n_valid, sizeof(ProcRec), cmp_proc_rank);
    size_t emit_n = n_valid > 160 ? 160 : n_valid;
    for (size_t i = 0; i < emit_n; i++) {
        const ProcRec *cp = &ranked[i];
        if (i > 0) buf_raw(&b, ",", 1);
        buf_printf(&b, "{\"pid\":%d,\"ppid\":%d,\"comm\":", cp->pid, cp->ppid);
        buf_json_str(&b, cp->comm);
        char st_s[2] = { cp->state, '\0' };
        buf_str(&b, ",\"state\":");
        buf_json_str(&b, st_s);
        buf_printf(&b, ",\"threads\":%d,\"cpu\":%.1f,\"rssKb\":%" PRIu64 ",\"diskReadBps\":%.0f,\"diskWriteBps\":%.0f,\"netRxBps\":%.0f,\"netTxBps\":%.0f,\"gpu\":%.1f,\"vramKb\":%" PRIu64 "}",
                   cp->threads, cp->cpu_pct, cp->rss_kb, cp->disk_r_bps, cp->disk_w_bps, cp->net_rx_bps, cp->net_tx_bps, cp->gpu_pct, cp->vram_kb);
    }
    buf_str(&b, "]}\n");

    if (scan_gpu) {
        SockVec tmp_s = g_prev_socks;
        g_prev_socks = g_cur_socks;
        g_cur_socks = tmp_s;
        g_prev_sock_time = now;
        g_has_prev_socks = true;
    }

    fwrite(b.data, 1, b.len, stdout);
    fflush(stdout);
    buf_free(&b);
    free(ranked);
    free(procs);
}

/* ---------------- INSPECT Command ---------------- */

static void emit_inspect(int pid) {
    Buf b;
    buf_init(&b, 4096);
    if (pid <= 0) {
        buf_str(&b, "{\"type\":\"inspect\",\"ok\":false}\n");
        fwrite(b.data, 1, b.len, stdout);
        fflush(stdout);
        buf_free(&b);
        return;
    }

    char path[128], buf[4096], name[128] = "", state[32] = "S";
    int ppid = 0, threads = 1;
    uint64_t rss_kb = 0, swap_kb = 0, rbytes = 0, wbytes = 0;

    snprintf(path, sizeof(path), "/proc/%d/status", pid);
    if (read_file_small(path, buf, sizeof(buf)) <= 0) {
        buf_printf(&b, "{\"type\":\"inspect\",\"ok\":false,\"pid\":%d}\n", pid);
        fwrite(b.data, 1, b.len, stdout);
        fflush(stdout);
        buf_free(&b);
        return;
    }
    char *line = buf;
    while (line && *line) {
        char *nl = strchr(line, '\n');
        if (nl) *nl = '\0';
        if (starts_with(line, "Name:")) {
            copy_trunc(name, sizeof(name), line + 5);
            trim_inplace(name);
        } else if (starts_with(line, "State:")) {
            char *s = line + 6;
            while (*s == ' ' || *s == '\t') s++;
            copy_trunc(state, sizeof(state), s);
        } else if (starts_with(line, "PPid:")) {
            ppid = atoi(line + 5);
        } else if (starts_with(line, "Threads:")) {
            threads = atoi(line + 8);
        } else if (starts_with(line, "VmRSS:")) {
            rss_kb = strtoull(line + 6, NULL, 10);
        } else if (starts_with(line, "VmSwap:")) {
            swap_kb = strtoull(line + 7, NULL, 10);
        }
        line = nl ? (nl + 1) : NULL;
    }

    char exe[512] = "", cwd[512] = "", cmdline[1024] = "";
    snprintf(path, sizeof(path), "/proc/%d/exe", pid);
    ssize_t rl = readlink(path, exe, sizeof(exe) - 1);
    if (rl > 0) exe[rl] = '\0';
    snprintf(path, sizeof(path), "/proc/%d/cwd", pid);
    rl = readlink(path, cwd, sizeof(cwd) - 1);
    if (rl > 0) cwd[rl] = '\0';

    snprintf(path, sizeof(path), "/proc/%d/cmdline", pid);
    FILE *cf = fopen(path, "r");
    if (cf) {
        size_t n = fread(cmdline, 1, sizeof(cmdline) - 1, cf);
        fclose(cf);
        for (size_t i = 0; i < n; i++) {
            if (cmdline[i] == '\0') cmdline[i] = ' ';
        }
        cmdline[n] = '\0';
        trim_inplace(cmdline);
    }

    int fd_count = 0;
    snprintf(path, sizeof(path), "/proc/%d/fd", pid);
    DIR *fd = opendir(path);
    if (fd) {
        struct dirent *de;
        while ((de = readdir(fd)) != NULL) {
            if (de->d_name[0] != '.') fd_count++;
        }
        closedir(fd);
    }

    snprintf(path, sizeof(path), "/proc/%d/io", pid);
    if (read_file_small(path, buf, sizeof(buf)) > 0) {
        char *rb = strstr(buf, "read_bytes:");
        char *wb = strstr(buf, "write_bytes:");
        if (rb) rbytes = strtoull(rb + 11, NULL, 10);
        if (wb) wbytes = strtoull(wb + 12, NULL, 10);
    }

    const CachedProcRate *cr = find_cached_rate(pid);
    buf_printf(&b, "{\"type\":\"inspect\",\"ok\":true,\"pid\":%d,\"ppid\":%d,\"name\":", pid, ppid);
    buf_json_str(&b, name);
    buf_str(&b, ",\"state\":");
    buf_json_str(&b, state);
    buf_printf(&b, ",\"threads\":%d,\"fds\":%d,\"rssKb\":%" PRIu64 ",\"swapKb\":%" PRIu64
               ",\"readBytes\":%" PRIu64 ",\"writeBytes\":%" PRIu64,
               threads, fd_count, rss_kb, swap_kb, rbytes, wbytes);
    if (cr) {
        buf_printf(&b, ",\"cpu\":%.1f,\"gpu\":%.1f,\"vramKb\":%" PRIu64
                   ",\"diskReadBps\":%.0f,\"diskWriteBps\":%.0f,\"netRxBps\":%.0f,\"netTxBps\":%.0f",
                   cr->cpu_pct, cr->gpu_pct, cr->vram_kb, cr->disk_r_bps, cr->disk_w_bps,
                   cr->net_rx_bps, cr->net_tx_bps);
    }
    buf_str(&b, ",\"exe\":");
    buf_json_str(&b, exe);
    buf_str(&b, ",\"cwd\":");
    buf_json_str(&b, cwd);
    buf_str(&b, ",\"cmdline\":");
    buf_json_str(&b, cmdline);
    buf_str(&b, "}\n");

    fwrite(b.data, 1, b.len, stdout);
    fflush(stdout);
    buf_free(&b);
}

int main(void) {
    prctl(PR_SET_PDEATHSIG, SIGTERM);
    signal(SIGPIPE, SIG_IGN);
    probe_sysfs_paths();
    setvbuf(stdout, NULL, _IOFBF, 65536);

    char *line = NULL;
    size_t cap = 0;
    while (getline(&line, &cap, stdin) != -1) {
        trim_inplace(line);
        if (!line[0]) continue;
        if (strcmp(line, "STATIC") == 0) {
            emit_static();
        } else if (strcmp(line, "QUICK") == 0) {
            emit_quick();
        } else if (strcmp(line, "SAMPLE") == 0) {
            emit_sample(NULL, true);
        } else if (starts_with(line, "SAMPLE ")) {
            emit_sample(line + 7, true);
        } else if (strcmp(line, "SAMPLE_NOGPU") == 0) {
            emit_sample(NULL, false);
        } else if (starts_with(line, "SAMPLE_NOGPU ")) {
            emit_sample(line + 13, false);
        } else if (starts_with(line, "INSPECT ")) {
            emit_inspect(atoi(line + 8));
        } else if (strcmp(line, "QUIT") == 0) {
            break;
        }
    }

    free(line);
    free(g_prev_procs);
    free(g_cached_rates);
    free(g_prev_clients.items);
    free(g_cur_clients.items);
    free(g_prev_socks.items);
    free(g_cur_socks.items);
    if (g_nl_fd >= 0) close(g_nl_fd);
    return 0;
}
