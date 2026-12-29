#include "sysmon.h"

#include <arpa/inet.h>
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <inttypes.h>
#include <linux/inet_diag.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <linux/sock_diag.h>
#include <linux/tcp.h>
#include <math.h>
#include <netinet/in.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

/* ---------------- GPU Client helpers ---------------- */

static int eng_index(const char *name) {
    if (starts_with(name, "rcs")) return 0;
    if (starts_with(name, "vcs")) return 1;
    if (starts_with(name, "vecs")) return 2;
    if (starts_with(name, "bcs")) return 3;
    if (starts_with(name, "ccs")) return 4;
    return 5;
}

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

/* ---------------- Socket helpers ---------------- */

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
    long long qa = llround(sa * 100.0);
    long long qb = llround(sb * 100.0);
    if (qb != qa) return (qb > qa) ? 1 : -1;
    if (pb->vram_kb != pa->vram_kb) return (pb->vram_kb > pa->vram_kb) ? 1 : -1;
    if (pb->rss_kb != pa->rss_kb) return (pb->rss_kb > pa->rss_kb) ? 1 : -1;
    return (pa->pid > pb->pid) - (pa->pid < pb->pid);
}

static const ProcRec *g_sort_procs_ref = NULL;
static int cmp_child_idx(const void *a, const void *b) {
    const ProcRec *pa = &g_sort_procs_ref[*(const int *)a];
    const ProcRec *pb = &g_sort_procs_ref[*(const int *)b];
    long long ca = llround(pa->cpu_pct * 100.0);
    long long cb = llround(pb->cpu_pct * 100.0);
    if (cb != ca) return (cb > ca) ? 1 : -1;
    long long ga = llround(pa->gpu_pct * 100.0);
    long long gb = llround(pb->gpu_pct * 100.0);
    if (gb != ga) return (gb > ga) ? 1 : -1;
    if (pb->rss_kb != pa->rss_kb) return (pb->rss_kb > pa->rss_kb) ? 1 : -1;
    return (pa->pid > pb->pid) - (pa->pid < pb->pid);
}

/* ---------------- NETLINK_SOCK_DIAG TCP Dump ---------------- */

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
            if (got_info) sockvec_push(&g_cur_socks, r->idiag_inode, rx, tx);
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

/* ---------------- fdinfo + socket inode scanner ---------------- */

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
                if (col && strstr(col, "ns")) i915_ns += strtoull(col + 1, NULL, 10);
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
        if (!dup && pr->n_cids < 8) pr->cids[pr->n_cids++] = cid;
    }
    closedir(d);
}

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

/* ---------------- SAMPLE Command ---------------- */

void emit_sample(const char *roots_arg, bool scan_gpu) {
    double now = now_monotonic_sec();
    double dt_sec = (g_has_prev_sample && now > g_prev_time) ? (now - g_prev_time) : 1.0;
    if (dt_sec < 0.05) dt_sec = 0.05;
    double gpu_dt_sec = (g_has_prev_gpu && now > g_prev_gpu_time) ? (now - g_prev_gpu_time) : dt_sec;
    if (gpu_dt_sec < 0.05) gpu_dt_sec = 0.05;
    double dt_ns = gpu_dt_sec * 1e9;
    double sock_dt_sec = (g_has_prev_socks && now > g_prev_sock_time) ? (now - g_prev_sock_time) : dt_sec;
    if (sock_dt_sec < 0.05) sock_dt_sec = 0.05;

    SysScalars sc;
    sample_sys_scalars(&sc, dt_sec, false);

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
        for (int e = 0; e < MAX_ENG; e++) {
            double ev = eng_global_pct[e];
            if (ev < 0.0) ev = 0.0;
            if (ev > 100.0) ev = 100.0;
            g_last_gpu_eng[e] = ev;
        }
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

    if (scan_gpu) {
        GpuClientVec tmp_gc = g_prev_clients;
        g_prev_clients = g_cur_clients;
        g_cur_clients = tmp_gc;
        g_prev_gpu_time = now;
        g_has_prev_gpu = true;
    }

    g_prev_time = now;
    g_has_prev_sample = true;

    Buf b;
    buf_init(&b, 32768);
    buf_str(&b, "{\"type\":\"sample\"");
    buf_append_scalars(&b, &sc, gpu_pct, gpu_total_vram_kb, true);
    size_t user_procs = 0;
    for (size_t i = 0; i < plen; i++) {
        if (procs[i].rss_kb > 0) user_procs++;
    }
    buf_printf(&b, ",\"threadsTotal\":%d,\"procsTotal\":%zu", threads_total, user_procs);
    buf_append_core_pcts(&b, &sc);
    double eng_video = g_last_gpu_eng[1] + g_last_gpu_eng[2];
    if (eng_video > 100.0) eng_video = 100.0;
    buf_printf(&b, ",\"gpuEngines\":{\"render\":%.1f,\"video\":%.1f,\"copy\":%.1f,\"compute\":%.1f}",
               g_last_gpu_eng[0], eng_video, g_last_gpu_eng[3], g_last_gpu_eng[4]);
    buf_str(&b, ",\"tree\":{");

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
                    SockRec skey;
                    memset(&skey, 0, sizeof(skey));
                    skey.inode = tree_socks[m];
                    const SockRec *sr = (const SockRec *)bsearch(&skey, g_cur_socks.items, g_cur_socks.len, sizeof(SockRec), cmp_sock_inode);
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

void emit_inspect(int pid) {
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
