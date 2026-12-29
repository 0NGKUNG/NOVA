#include "sysmon.h"

#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <unistd.h>

/* ---------------- Global Sampler State Definitions ---------------- */

long g_clk_tck = 100;
long g_page_kb = 4;
int g_num_cpus = 1;

bool g_has_prev_sample = false;
double g_prev_time = 0.0;
bool g_has_prev_gpu = false;
double g_prev_gpu_time = 0.0;
double g_prev_sock_time = 0.0;

PrevProc *g_prev_procs = NULL;
size_t g_prev_procs_len = 0;
GpuClientVec g_prev_clients = {0};
GpuClientVec g_cur_clients = {0};

int g_nl_fd = -1;
bool g_has_prev_socks = false;
SockVec g_prev_socks = {0};
SockVec g_cur_socks = {0};

CachedProcRate *g_cached_rates = NULL;
size_t g_cached_rates_len = 0;

double g_last_gpu_pct = 0.0;
double g_last_gpu_eng[MAX_ENG] = {0};
uint64_t g_last_gpu_vram_kb = 0;

char g_gpu_card_dir[128] = "";
char g_gpu_driver[32] = "";
char g_gpu_model[128] = "Integrated Graphics";
char g_gpu_act_path[256] = "";
char g_gpu_max_path[256] = "";
char g_gpu_busy_path[256] = "";
char g_cpu_temp_path[256] = "";
char g_nvme_temp_path[256] = "";
char g_bat_dir[128] = "";
char g_wifi_iface[64] = "";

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
