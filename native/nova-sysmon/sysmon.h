#ifndef NOVA_SYSMON_H
#define NOVA_SYSMON_H

#define _GNU_SOURCE
#define _POSIX_C_SOURCE 200809L

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

#define MAX_ENG 6
#define MAX_CORES 256

/* ---------------- Growable JSON buffer ---------------- */

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} Buf;

void buf_init(Buf *b, size_t cap);
void buf_free(Buf *b);
void buf_reserve(Buf *b, size_t extra);
void buf_raw(Buf *b, const char *s, size_t n);
void buf_str(Buf *b, const char *s);
void buf_printf(Buf *b, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
void buf_json_str(Buf *b, const char *s);

/* ---------------- Small file / string / time helpers ---------------- */

ssize_t read_file_small(const char *path, char *out, size_t max_len);
void copy_trunc(char *dst, size_t dst_sz, const char *src);
void trim_inplace(char *s);
bool read_u64_file(const char *path, uint64_t *val);
bool read_i64_file(const char *path, int64_t *val);
bool starts_with(const char *s, const char *prefix);
double now_monotonic_sec(void);
void clean_cpu_model(const char *raw, char *out, size_t out_sz);

/* ---------------- Shared system scalar snapshot ---------------- */

typedef struct {
    double cpu_pct;
    double cpu_ghz;
    double core_pcts[MAX_CORES];
    int core_cnt;
    int temp_c;
    int nvme_temp_c;
    uint64_t mem_tot;
    uint64_t ram_used_kb;
    uint64_t cached;
    uint64_t buffers;
    uint64_t sw_tot;
    uint64_t sw_used_kb;
    double uptime_sec;
    double disk_r_bps;
    double disk_w_bps;
    double disk_active_pct;
    double net_rx_bps;
    double net_tx_bps;
    int wifi_signal_pct;
    int gpu_cur_mhz;
    int gpu_max_mhz;
    double quick_gpu_pct;
    int bat_pct;
    double bat_watts;
    char bat_status[32];
} SysScalars;

/* ---------------- GPU Client Tracking (xe + i915) ---------------- */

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

/* ---------------- Shared Sampler State ---------------- */

extern long g_clk_tck;
extern long g_page_kb;
extern int g_num_cpus;

extern bool g_has_prev_sample;
extern double g_prev_time;
extern bool g_has_prev_gpu;
extern double g_prev_gpu_time;
extern double g_prev_sock_time;

extern PrevProc *g_prev_procs;
extern size_t g_prev_procs_len;
extern GpuClientVec g_prev_clients;
extern GpuClientVec g_cur_clients;

extern int g_nl_fd;
extern bool g_has_prev_socks;
extern SockVec g_prev_socks;
extern SockVec g_cur_socks;

extern CachedProcRate *g_cached_rates;
extern size_t g_cached_rates_len;

extern double g_last_gpu_pct;
extern double g_last_gpu_eng[MAX_ENG];
extern uint64_t g_last_gpu_vram_kb;

extern char g_gpu_card_dir[128];
extern char g_gpu_driver[32];
extern char g_gpu_model[128];
extern char g_gpu_act_path[256];
extern char g_gpu_max_path[256];
extern char g_gpu_busy_path[256];
extern char g_cpu_temp_path[256];
extern char g_nvme_temp_path[256];
extern char g_bat_dir[128];
extern char g_wifi_iface[64];

/* ---------------- Module Entry Points ---------------- */

void probe_sysfs_paths(void);
void emit_static(void);
void sample_sys_scalars(SysScalars *out, double dt_sec, bool compute_quick_gpu);
void buf_append_scalars(Buf *b, const SysScalars *s, double gpu_pct, uint64_t gpu_vram_kb, bool include_vram);
void buf_append_core_pcts(Buf *b, const SysScalars *s);
void emit_quick(void);

void emit_sample(const char *roots_arg, bool scan_gpu);
void emit_inspect(int pid);

#endif /* NOVA_SYSMON_H */
