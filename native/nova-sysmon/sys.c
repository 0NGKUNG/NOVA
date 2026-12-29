#include "sysmon.h"

#include <ctype.h>
#include <dirent.h>
#include <inttypes.h>
#include <linux/netlink.h>
#include <linux/sock_diag.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/time.h>
#include <sys/utsname.h>
#include <unistd.h>

/* ---------------- System-level previous counters ---------------- */

static uint64_t g_prev_cpu_tot = 0;
static uint64_t g_prev_cpu_idle = 0;
static uint64_t g_prev_core_tot[MAX_CORES];
static uint64_t g_prev_core_idle[MAX_CORES];
static int g_prev_core_cnt = 0;

static bool g_has_prev_disk = false;
static uint64_t g_prev_disk_r = 0;
static uint64_t g_prev_disk_w = 0;
static uint64_t g_prev_disk_io_ms = 0;

static bool g_has_prev_net = false;
static uint64_t g_prev_net_rx = 0;
static uint64_t g_prev_net_tx = 0;

/* ---------------- One-time hardware probe ---------------- */

void probe_sysfs_paths(void) {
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
            if (strcmp(name_buf, "coretemp") == 0
                || strcmp(name_buf, "k10temp") == 0
                || strcmp(name_buf, "zenpower") == 0) {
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
        tv.tv_usec = 500000;
        setsockopt(g_nl_fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    }
}

/* ---------------- STATIC Command ---------------- */

void emit_static(void) {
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

/* ---------------- Shared Scalar Sampling (reused by QUICK & SAMPLE) ---------------- */

void sample_sys_scalars(SysScalars *out, double dt_sec, bool compute_quick_gpu) {
    memset(out, 0, sizeof(*out));
    out->bat_pct = -1;
    double dt_ms = dt_sec * 1000.0;

    /* CPU & per-core % */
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
                        out->cpu_pct = (1.0 - (double)di / (double)dt) * 100.0;
                        if (out->cpu_pct < 0.0) out->cpu_pct = 0.0;
                        if (out->cpu_pct > 100.0) out->cpu_pct = 100.0;
                    }
                    g_prev_cpu_tot = tot;
                    g_prev_cpu_idle = idle;
                } else if (starts_with(line, "cpu") && isdigit((unsigned char)line[3]) && out->core_cnt < MAX_CORES) {
                    char *sp = strchr(line, ' ');
                    if (!sp) continue;
                    uint64_t u=0, n=0, s=0, id=0, io=0, irq=0, sirq=0;
                    sscanf(sp, "%" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64 " %" SCNu64,
                           &u, &n, &s, &id, &io, &irq, &sirq);
                    uint64_t tot = u + n + s + id + io + irq + sirq;
                    uint64_t idle = id + io;
                    double cp = 0.0;
                    if (g_has_prev_sample && out->core_cnt < g_prev_core_cnt && tot > g_prev_core_tot[out->core_cnt]) {
                        uint64_t dt = tot - g_prev_core_tot[out->core_cnt];
                        uint64_t di = (idle >= g_prev_core_idle[out->core_cnt]) ? (idle - g_prev_core_idle[out->core_cnt]) : 0;
                        cp = (1.0 - (double)di / (double)dt) * 100.0;
                        if (cp < 0.0) cp = 0.0;
                        if (cp > 100.0) cp = 100.0;
                    }
                    out->core_pcts[out->core_cnt] = cp;
                    g_prev_core_tot[out->core_cnt] = tot;
                    g_prev_core_idle[out->core_cnt] = idle;
                    out->core_cnt++;
                }
            }
            fclose(f);
        }
    }
    g_prev_core_cnt = out->core_cnt;

    /* Mean CPU GHz */
    {
        double sum_khz = 0.0;
        int cnt = 0;
        for (int i = 0; i < g_num_cpus; i++) {
            char p[128];
            uint64_t khz = 0;
            snprintf(p, sizeof(p), "/sys/devices/system/cpu/cpu%d/cpufreq/scaling_cur_freq", i);
            if (read_u64_file(p, &khz) && khz > 0) { sum_khz += (double)khz; cnt++; }
        }
        if (cnt > 0) out->cpu_ghz = (sum_khz / (double)cnt) / 1e6;
    }

    /* Memory & uptime */
    uint64_t mem_av = 0, sw_free = 0;
    {
        FILE *f = fopen("/proc/meminfo", "r");
        if (f) {
            char line[256];
            while (fgets(line, sizeof(line), f)) {
                if (starts_with(line, "MemTotal:")) out->mem_tot = strtoull(line + 9, NULL, 10);
                else if (starts_with(line, "MemAvailable:")) mem_av = strtoull(line + 13, NULL, 10);
                else if (starts_with(line, "Buffers:")) out->buffers = strtoull(line + 8, NULL, 10);
                else if (starts_with(line, "Cached:")) out->cached = strtoull(line + 7, NULL, 10);
                else if (starts_with(line, "SwapTotal:")) out->sw_tot = strtoull(line + 10, NULL, 10);
                else if (starts_with(line, "SwapFree:")) sw_free = strtoull(line + 9, NULL, 10);
            }
            fclose(f);
        }
    }
    out->ram_used_kb = (out->mem_tot > mem_av) ? (out->mem_tot - mem_av) : 0;
    out->sw_used_kb = (out->sw_tot > sw_free) ? (out->sw_tot - sw_free) : 0;
    {
        char ub[128];
        if (read_file_small("/proc/uptime", ub, sizeof(ub)) > 0) out->uptime_sec = strtod(ub, NULL);
    }

    /* Temps & battery */
    int64_t tv = 0;
    if (g_cpu_temp_path[0] && read_i64_file(g_cpu_temp_path, &tv) && tv > 0) out->temp_c = (int)(tv / 1000);
    if (g_nvme_temp_path[0] && read_i64_file(g_nvme_temp_path, &tv) && tv > 0) out->nvme_temp_c = (int)(tv / 1000);

    if (g_bat_dir[0]) {
        char p[256];
        int64_t cap = -1, pnow = 0;
        snprintf(p, sizeof(p), "%s/capacity", g_bat_dir);
        if (read_i64_file(p, &cap)) out->bat_pct = (int)cap;
        snprintf(p, sizeof(p), "%s/status", g_bat_dir);
        if (read_file_small(p, out->bat_status, sizeof(out->bat_status)) > 0) trim_inplace(out->bat_status);
        snprintf(p, sizeof(p), "%s/power_now", g_bat_dir);
        if (read_i64_file(p, &pnow) && pnow > 0) out->bat_watts = (double)pnow / 1e6;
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
    if (g_has_prev_disk && dr_b >= g_prev_disk_r && dw_b >= g_prev_disk_w) {
        out->disk_r_bps = (double)(dr_b - g_prev_disk_r) / dt_sec;
        out->disk_w_bps = (double)(dw_b - g_prev_disk_w) / dt_sec;
        if (dio_ms >= g_prev_disk_io_ms) {
            out->disk_active_pct = ((double)(dio_ms - g_prev_disk_io_ms) / dt_ms) * 100.0;
            if (out->disk_active_pct > 100.0) out->disk_active_pct = 100.0;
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
    if (g_has_prev_net && nrx >= g_prev_net_rx && ntx >= g_prev_net_tx) {
        out->net_rx_bps = (double)(nrx - g_prev_net_rx) / dt_sec;
        out->net_tx_bps = (double)(ntx - g_prev_net_tx) / dt_sec;
    }
    g_prev_net_rx = nrx;
    g_prev_net_tx = ntx;
    g_has_prev_net = true;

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
                    out->wifi_signal_pct = (int)(qual * 100.0 / 70.0 + 0.5);
                    if (out->wifi_signal_pct > 100) out->wifi_signal_pct = 100;
                    break;
                }
            }
            fclose(f);
        }
    }

    /* GPU frequencies (and optional busy fallback for QUICK) */
    int64_t mv = 0;
    if (g_gpu_act_path[0] && read_i64_file(g_gpu_act_path, &mv) && mv >= 0) out->gpu_cur_mhz = (int)mv;
    if (g_gpu_max_path[0] && read_i64_file(g_gpu_max_path, &mv) && mv > 0) out->gpu_max_mhz = (int)mv;
    if (compute_quick_gpu) {
        int64_t busy_val = -1;
        if (g_gpu_busy_path[0] && read_i64_file(g_gpu_busy_path, &busy_val) && busy_val >= 0) {
            out->quick_gpu_pct = (double)busy_val;
        } else {
            /* No sysfs gpu_busy_percent (e.g. Intel xe): reuse last real drm-cycles% instead of clock ratio */
            out->quick_gpu_pct = g_last_gpu_pct;
        }
    }
}

void buf_append_scalars(Buf *b, const SysScalars *s, double gpu_pct, uint64_t gpu_vram_kb, bool include_vram) {
    buf_printf(b,
        ",\"cpuPct\":%.1f,\"cpuGhz\":%.2f,\"tempC\":%d,\"nvmeTempC\":%d"
        ",\"ramUsedKb\":%" PRIu64 ",\"ramTotalKb\":%" PRIu64 ",\"cachedKb\":%" PRIu64 ",\"buffersKb\":%" PRIu64
        ",\"swapUsedKb\":%" PRIu64 ",\"swapTotalKb\":%" PRIu64
        ",\"diskReadBps\":%.0f,\"diskWriteBps\":%.0f,\"diskActivePct\":%.1f"
        ",\"netRxBps\":%.0f,\"netTxBps\":%.0f,\"wifiSignalPct\":%d"
        ",\"gpuPct\":%.1f,\"gpuCurMhz\":%d,\"gpuMaxMhz\":%d",
        s->cpu_pct, s->cpu_ghz, s->temp_c, s->nvme_temp_c,
        s->ram_used_kb, s->mem_tot, s->cached, s->buffers,
        s->sw_used_kb, s->sw_tot,
        s->disk_r_bps, s->disk_w_bps, s->disk_active_pct,
        s->net_rx_bps, s->net_tx_bps, s->wifi_signal_pct,
        gpu_pct, s->gpu_cur_mhz, s->gpu_max_mhz);
    if (include_vram) {
        buf_printf(b, ",\"gpuVramKb\":%" PRIu64, gpu_vram_kb);
    }
    buf_printf(b, ",\"batPct\":%d,\"batWatts\":%.1f,\"batStatus\":", s->bat_pct, s->bat_watts);
    buf_json_str(b, s->bat_status);
    buf_printf(b, ",\"uptimeSec\":%.0f", s->uptime_sec);
}

void buf_append_core_pcts(Buf *b, const SysScalars *s) {
    buf_str(b, ",\"corePcts\":[");
    for (int i = 0; i < s->core_cnt; i++) {
        if (i > 0) buf_raw(b, ",", 1);
        buf_printf(b, "%d", (int)(s->core_pcts[i] + 0.5));
    }
    buf_str(b, "]");
}

void emit_quick(void) {
    double now = now_monotonic_sec();
    double dt_sec = (g_has_prev_sample && now > g_prev_time) ? (now - g_prev_time) : 1.0;
    if (dt_sec < 0.05) dt_sec = 0.05;

    SysScalars sc;
    sample_sys_scalars(&sc, dt_sec, true);

    g_prev_time = now;
    g_has_prev_sample = true;

    Buf b;
    buf_init(&b, 2048);
    buf_str(&b, "{\"type\":\"quick\"");
    buf_append_scalars(&b, &sc, sc.quick_gpu_pct, 0, false);
    buf_append_core_pcts(&b, &sc);
    buf_str(&b, "}\n");

    fwrite(b.data, 1, b.len, stdout);
    fflush(stdout);
    buf_free(&b);
}
