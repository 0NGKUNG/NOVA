#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <pipewire/extensions/metadata.h>
#include <pipewire/pipewire.h>
#include <spa/param/audio/format-utils.h>
#include <spa/param/props.h>
#include <spa/pod/builder.h>
#include <spa/pod/parser.h>
#include <spa/utils/dict.h>

static pthread_once_t g_pw_init_once = PTHREAD_ONCE_INIT;

static void nova_pw_do_init(void) {
    pw_init(NULL, NULL);
}

static void nova_pw_ensure_init(void) {
    pthread_once(&g_pw_init_once, nova_pw_do_init);
}

typedef void (*nova_pw_capture_cb)(const uint8_t *data, size_t len, void *userdata);
typedef void (*nova_pw_node_cb)(uint32_t id,
                                const char *name,
                                const char *description,
                                const char *media_class,
                                void *userdata);
typedef void (*nova_pw_default_cb)(const char *key, const char *val, void *userdata);

/* ============================================================================
 * 1. Native Capture Stream (s16le PCM)
 * ============================================================================ */

typedef struct nova_pw_capture {
    struct pw_thread_loop *loop;
    struct pw_stream *stream;
    struct spa_hook listener;
    nova_pw_capture_cb cb;
    void *userdata;
} nova_pw_capture_t;

static void on_capture_process(void *userdata) {
    nova_pw_capture_t *cap = (nova_pw_capture_t *)userdata;
    struct pw_buffer *b = pw_stream_dequeue_buffer(cap->stream);
    if (!b) return;

    struct spa_buffer *buf = b->buffer;
    if (buf && buf->n_datas > 0 && buf->datas[0].data && buf->datas[0].chunk) {
        const uint8_t *base = (const uint8_t *)buf->datas[0].data;
        uint32_t offset = buf->datas[0].chunk->offset;
        uint32_t size = buf->datas[0].chunk->size;
        uint32_t maxsize = buf->datas[0].maxsize;
        if (offset < maxsize && size > 0) {
            if (size > maxsize - offset) size = maxsize - offset;
            if (cap->cb) cap->cb(base + offset, (size_t)size, cap->userdata);
        }
    }

    pw_stream_queue_buffer(cap->stream, b);
}

static const struct pw_stream_events g_capture_events = {
    PW_VERSION_STREAM_EVENTS,
    .process = on_capture_process,
};

nova_pw_capture_t *nova_pw_capture_open(const char *stream_name,
                                        uint32_t sample_rate,
                                        uint32_t channels,
                                        const char *target_object,
                                        int capture_sink,
                                        uint32_t latency_frames,
                                        nova_pw_capture_cb cb,
                                        void *userdata) {
    nova_pw_ensure_init();
    if (sample_rate == 0) sample_rate = 16000;
    if (channels == 0) channels = 1;

    nova_pw_capture_t *cap = (nova_pw_capture_t *)calloc(1, sizeof(*cap));
    if (!cap) return NULL;
    cap->cb = cb;
    cap->userdata = userdata;

    cap->loop = pw_thread_loop_new(stream_name ? stream_name : "nova-capture", NULL);
    if (!cap->loop) {
        free(cap);
        return NULL;
    }

    struct pw_properties *props = pw_properties_new(
        PW_KEY_MEDIA_TYPE, "Audio",
        PW_KEY_MEDIA_CATEGORY, "Capture",
        PW_KEY_MEDIA_ROLE, capture_sink ? "Music" : "Communication",
        NULL);
    if (!props) {
        pw_thread_loop_destroy(cap->loop);
        free(cap);
        return NULL;
    }
    if (capture_sink) {
        pw_properties_set(props, PW_KEY_STREAM_CAPTURE_SINK, "true");
    }
    if (target_object && target_object[0] != '\0') {
        pw_properties_set(props, PW_KEY_TARGET_OBJECT, target_object);
    }
    if (latency_frames > 0) {
        char lat[64];
        snprintf(lat, sizeof(lat), "%u/%u", latency_frames, sample_rate);
        pw_properties_set(props, PW_KEY_NODE_LATENCY, lat);
    }

    pw_thread_loop_lock(cap->loop);
    cap->stream = pw_stream_new_simple(
        pw_thread_loop_get_loop(cap->loop),
        stream_name ? stream_name : "nova-capture",
        props,
        &g_capture_events,
        cap);
    if (!cap->stream) {
        pw_thread_loop_unlock(cap->loop);
        pw_thread_loop_destroy(cap->loop);
        free(cap);
        return NULL;
    }

    uint8_t pod_buf[512];
    struct spa_pod_builder b = SPA_POD_BUILDER_INIT(pod_buf, sizeof(pod_buf));
    struct spa_audio_info_raw info;
    memset(&info, 0, sizeof(info));
    info.format = SPA_AUDIO_FORMAT_S16_LE;
    info.rate = sample_rate;
    info.channels = channels;
    if (channels == 1) {
        info.position[0] = SPA_AUDIO_CHANNEL_MONO;
    } else if (channels == 2) {
        info.position[0] = SPA_AUDIO_CHANNEL_FL;
        info.position[1] = SPA_AUDIO_CHANNEL_FR;
    }
    const struct spa_pod *params[1];
    params[0] = spa_format_audio_raw_build(&b, SPA_PARAM_EnumFormat, &info);

    int res = pw_stream_connect(
        cap->stream,
        PW_DIRECTION_INPUT,
        PW_ID_ANY,
        (enum pw_stream_flags)(PW_STREAM_FLAG_AUTOCONNECT |
                               PW_STREAM_FLAG_MAP_BUFFERS |
                               PW_STREAM_FLAG_RT_PROCESS),
        params,
        1);
    pw_thread_loop_unlock(cap->loop);

    if (res < 0 || pw_thread_loop_start(cap->loop) < 0) {
        pw_thread_loop_lock(cap->loop);
        pw_stream_destroy(cap->stream);
        cap->stream = NULL;
        pw_thread_loop_unlock(cap->loop);
        pw_thread_loop_destroy(cap->loop);
        free(cap);
        return NULL;
    }
    return cap;
}

void nova_pw_capture_close(nova_pw_capture_t *cap) {
    if (!cap) return;
    if (cap->loop) {
        pw_thread_loop_stop(cap->loop);
        if (cap->stream) {
            pw_stream_destroy(cap->stream);
            cap->stream = NULL;
        }
        pw_thread_loop_destroy(cap->loop);
        cap->loop = NULL;
    }
    free(cap);
}

/* ============================================================================
 * 2. Native Playback Stream (s16le PCM + 512 KB lock-guarded ring buffer)
 * ============================================================================ */

#define NOVA_PW_RING_CAP (512u * 1024u)

typedef struct nova_pw_playback {
    struct pw_thread_loop *loop;
    struct pw_stream *stream;
    uint32_t stride;
    uint8_t *ring;
    size_t read_pos;
    size_t write_pos;
    size_t used;
    int closed;
    pthread_mutex_t mu;
    pthread_cond_t can_write;
} nova_pw_playback_t;

static void on_playback_process(void *userdata) {
    nova_pw_playback_t *pb = (nova_pw_playback_t *)userdata;
    struct pw_buffer *b = pw_stream_dequeue_buffer(pb->stream);
    if (!b) return;

    struct spa_buffer *buf = b->buffer;
    if (!buf || buf->n_datas == 0 || !buf->datas[0].data || !buf->datas[0].chunk) {
        pw_stream_queue_buffer(pb->stream, b);
        return;
    }

    struct spa_data *d = &buf->datas[0];
    uint8_t *dst = (uint8_t *)d->data;
    uint32_t stride = pb->stride ? pb->stride : 2;
    uint32_t want = d->maxsize;
    if (b->requested > 0 && (uint64_t)b->requested * stride < want) {
        want = (uint32_t)((uint64_t)b->requested * stride);
    }
    want -= want % stride;

    pthread_mutex_lock(&pb->mu);
    size_t avail = pb->used;
    size_t to_copy = avail < (size_t)want ? avail : (size_t)want;
    to_copy -= to_copy % stride;

    size_t copied = 0;
    while (copied < to_copy) {
        size_t chunk = NOVA_PW_RING_CAP - pb->read_pos;
        if (chunk > to_copy - copied) chunk = to_copy - copied;
        memcpy(dst + copied, pb->ring + pb->read_pos, chunk);
        pb->read_pos = (pb->read_pos + chunk) % NOVA_PW_RING_CAP;
        copied += chunk;
    }
    pb->used -= copied;
    if (copied > 0) pthread_cond_signal(&pb->can_write);
    pthread_mutex_unlock(&pb->mu);

    if (copied < (size_t)want) {
        memset(dst + copied, 0, (size_t)want - copied);
    }

    d->chunk->offset = 0;
    d->chunk->stride = (int32_t)stride;
    d->chunk->size = want;
    pw_stream_queue_buffer(pb->stream, b);
}

static const struct pw_stream_events g_playback_events = {
    PW_VERSION_STREAM_EVENTS,
    .process = on_playback_process,
};

nova_pw_playback_t *nova_pw_playback_open(const char *stream_name,
                                          uint32_t sample_rate,
                                          uint32_t channels,
                                          const char *target_object,
                                          uint32_t latency_frames) {
    nova_pw_ensure_init();
    if (sample_rate == 0) sample_rate = 24000;
    if (channels == 0) channels = 1;

    nova_pw_playback_t *pb = (nova_pw_playback_t *)calloc(1, sizeof(*pb));
    if (!pb) return NULL;
    pb->stride = channels * 2u;
    pb->ring = (uint8_t *)calloc(1, NOVA_PW_RING_CAP);
    if (!pb->ring) {
        free(pb);
        return NULL;
    }
    pthread_mutex_init(&pb->mu, NULL);
    pthread_cond_init(&pb->can_write, NULL);

    pb->loop = pw_thread_loop_new(stream_name ? stream_name : "nova-playback", NULL);
    if (!pb->loop) {
        pthread_cond_destroy(&pb->can_write);
        pthread_mutex_destroy(&pb->mu);
        free(pb->ring);
        free(pb);
        return NULL;
    }

    struct pw_properties *props = pw_properties_new(
        PW_KEY_MEDIA_TYPE, "Audio",
        PW_KEY_MEDIA_CATEGORY, "Playback",
        PW_KEY_MEDIA_ROLE, "Communication",
        NULL);
    if (!props) {
        pw_thread_loop_destroy(pb->loop);
        pthread_cond_destroy(&pb->can_write);
        pthread_mutex_destroy(&pb->mu);
        free(pb->ring);
        free(pb);
        return NULL;
    }
    if (target_object && target_object[0] != '\0') {
        pw_properties_set(props, PW_KEY_TARGET_OBJECT, target_object);
    }
    if (latency_frames > 0) {
        char lat[64];
        snprintf(lat, sizeof(lat), "%u/%u", latency_frames, sample_rate);
        pw_properties_set(props, PW_KEY_NODE_LATENCY, lat);
    }

    pw_thread_loop_lock(pb->loop);
    pb->stream = pw_stream_new_simple(
        pw_thread_loop_get_loop(pb->loop),
        stream_name ? stream_name : "nova-playback",
        props,
        &g_playback_events,
        pb);
    if (!pb->stream) {
        pw_thread_loop_unlock(pb->loop);
        pw_thread_loop_destroy(pb->loop);
        pthread_cond_destroy(&pb->can_write);
        pthread_mutex_destroy(&pb->mu);
        free(pb->ring);
        free(pb);
        return NULL;
    }

    uint8_t pod_buf[512];
    struct spa_pod_builder b = SPA_POD_BUILDER_INIT(pod_buf, sizeof(pod_buf));
    struct spa_audio_info_raw info;
    memset(&info, 0, sizeof(info));
    info.format = SPA_AUDIO_FORMAT_S16_LE;
    info.rate = sample_rate;
    info.channels = channels;
    if (channels == 1) {
        info.position[0] = SPA_AUDIO_CHANNEL_MONO;
    } else if (channels == 2) {
        info.position[0] = SPA_AUDIO_CHANNEL_FL;
        info.position[1] = SPA_AUDIO_CHANNEL_FR;
    }
    const struct spa_pod *params[1];
    params[0] = spa_format_audio_raw_build(&b, SPA_PARAM_EnumFormat, &info);

    int res = pw_stream_connect(
        pb->stream,
        PW_DIRECTION_OUTPUT,
        PW_ID_ANY,
        (enum pw_stream_flags)(PW_STREAM_FLAG_AUTOCONNECT |
                               PW_STREAM_FLAG_MAP_BUFFERS |
                               PW_STREAM_FLAG_RT_PROCESS),
        params,
        1);
    pw_thread_loop_unlock(pb->loop);

    if (res < 0 || pw_thread_loop_start(pb->loop) < 0) {
        pw_thread_loop_lock(pb->loop);
        pw_stream_destroy(pb->stream);
        pb->stream = NULL;
        pw_thread_loop_unlock(pb->loop);
        pw_thread_loop_destroy(pb->loop);
        pthread_cond_destroy(&pb->can_write);
        pthread_mutex_destroy(&pb->mu);
        free(pb->ring);
        free(pb);
        return NULL;
    }
    return pb;
}

size_t nova_pw_playback_write(nova_pw_playback_t *pb, const uint8_t *data, size_t len) {
    if (!pb || !data || len == 0) return 0;

    pthread_mutex_lock(&pb->mu);
    if (pb->closed) {
        pthread_mutex_unlock(&pb->mu);
        return 0;
    }
    size_t free_space = NOVA_PW_RING_CAP - pb->used;
    if (free_space == 0) {
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        ts.tv_nsec += 50000000L; /* 50 ms wait */
        if (ts.tv_nsec >= 1000000000L) {
            ts.tv_sec += 1;
            ts.tv_nsec -= 1000000000L;
        }
        pthread_cond_timedwait(&pb->can_write, &pb->mu, &ts);
        if (pb->closed) {
            pthread_mutex_unlock(&pb->mu);
            return 0;
        }
        free_space = NOVA_PW_RING_CAP - pb->used;
    }

    size_t to_write = len < free_space ? len : free_space;
    size_t written = 0;
    while (written < to_write) {
        size_t chunk = NOVA_PW_RING_CAP - pb->write_pos;
        if (chunk > to_write - written) chunk = to_write - written;
        memcpy(pb->ring + pb->write_pos, data + written, chunk);
        pb->write_pos = (pb->write_pos + chunk) % NOVA_PW_RING_CAP;
        written += chunk;
    }
    pb->used += written;
    pthread_mutex_unlock(&pb->mu);
    return written;
}

void nova_pw_playback_flush(nova_pw_playback_t *pb) {
    if (!pb) return;
    pthread_mutex_lock(&pb->mu);
    pb->read_pos = 0;
    pb->write_pos = 0;
    pb->used = 0;
    pthread_cond_broadcast(&pb->can_write);
    pthread_mutex_unlock(&pb->mu);
}

size_t nova_pw_playback_queued_bytes(nova_pw_playback_t *pb) {
    if (!pb) return 0;
    pthread_mutex_lock(&pb->mu);
    size_t q = pb->used;
    pthread_mutex_unlock(&pb->mu);
    return q;
}

void nova_pw_playback_close(nova_pw_playback_t *pb) {
    if (!pb) return;
    pthread_mutex_lock(&pb->mu);
    pb->closed = 1;
    pthread_cond_broadcast(&pb->can_write);
    pthread_mutex_unlock(&pb->mu);

    if (pb->loop) {
        pw_thread_loop_stop(pb->loop);
        if (pb->stream) {
            pw_stream_destroy(pb->stream);
            pb->stream = NULL;
        }
        pw_thread_loop_destroy(pb->loop);
        pb->loop = NULL;
    }
    pthread_cond_destroy(&pb->can_write);
    pthread_mutex_destroy(&pb->mu);
    free(pb->ring);
    free(pb);
}

/* ============================================================================
 * 3. Bounded Graph Enumeration, Default Routing & Default Source Mute
 * ============================================================================ */

typedef struct node_entry {
    uint32_t id;
    char *name;
    struct node_entry *next;
} node_entry_t;

typedef struct graph_ctx {
    struct pw_main_loop *loop;
    struct pw_context *context;
    struct pw_core *core;
    struct pw_registry *registry;
    struct pw_metadata *metadata;
    struct pw_node *target_node;
    struct spa_hook core_listener;
    struct spa_hook reg_listener;
    struct spa_hook meta_listener;
    struct spa_hook node_listener;
    int sync_seq;
    int phase; /* 0 = discover, 1 = action/reply */
    int op;    /* 0=list, 1=set_default, 2=get_mute, 3=set_mute */
    int is_sink;
    int set_muted;
    int got_mute;
    int muted_val;
    int status;
    const char *target_name;
    char *default_source_json;
    char *cfg_source_json;
    node_entry_t *sources;
    nova_pw_node_cb node_cb;
    nova_pw_default_cb default_cb;
    void *userdata;
} graph_ctx_t;

static char *extract_json_name(const char *json_str) {
    if (!json_str || json_str[0] == '\0') return NULL;
    const char *p = strstr(json_str, "\"name\"");
    if (!p) return NULL;
    p = strchr(p + 6, ':');
    if (!p) return NULL;
    p++;
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') p++;
    if (*p != '"') return NULL;
    p++;
    size_t cap = strlen(p) + 1;
    char *out = (char *)malloc(cap);
    if (!out) return NULL;
    size_t i = 0;
    while (*p && *p != '"') {
        if (*p == '\\' && p[1] != '\0') {
            p++;
        }
        out[i++] = *p++;
    }
    out[i] = '\0';
    return out;
}

static void add_source_entry(graph_ctx_t *ctx, uint32_t id, const char *name) {
    if (!name || name[0] == '\0') return;
    node_entry_t *e = (node_entry_t *)calloc(1, sizeof(*e));
    if (!e) return;
    e->id = id;
    e->name = strdup(name);
    if (!e->name) {
        free(e);
        return;
    }
    e->next = ctx->sources;
    ctx->sources = e;
}

static uint32_t find_source_id(graph_ctx_t *ctx, const char *name) {
    if (!name || name[0] == '\0') return PW_ID_ANY;
    for (node_entry_t *e = ctx->sources; e != NULL; e = e->next) {
        if (strcmp(e->name, name) == 0) return e->id;
    }
    return PW_ID_ANY;
}

static void free_sources(graph_ctx_t *ctx) {
    node_entry_t *e = ctx->sources;
    while (e) {
        node_entry_t *next = e->next;
        free(e->name);
        free(e);
        e = next;
    }
    ctx->sources = NULL;
}

static void json_escape_name(const char *src, char *dst, size_t dst_cap) {
    size_t j = 0;
    for (size_t i = 0; src[i] != '\0' && j + 2 < dst_cap; i++) {
        char c = src[i];
        if (c == '"' || c == '\\') {
            if (j + 3 >= dst_cap) break;
            dst[j++] = '\\';
        }
        dst[j++] = c;
    }
    dst[j] = '\0';
}

static void on_node_param(void *data,
                          int seq,
                          uint32_t id,
                          uint32_t index,
                          uint32_t next,
                          const struct spa_pod *param) {
    graph_ctx_t *ctx = (graph_ctx_t *)data;
    if (ctx->op != 2 || id != SPA_PARAM_Props || !param) return;
    bool muted = false;
    if (spa_pod_parse_object(param,
                             SPA_TYPE_OBJECT_Props, NULL,
                             SPA_PROP_mute, SPA_POD_OPT_Bool(&muted)) >= 0) {
        ctx->got_mute = 1;
        ctx->muted_val = muted ? 1 : 0;
    }
}

static const struct pw_node_events g_node_events = {
    PW_VERSION_NODE_EVENTS,
    .param = on_node_param,
};

static int on_meta_property(void *data,
                            uint32_t subject,
                            const char *key,
                            const char *type,
                            const char *value) {
    graph_ctx_t *ctx = (graph_ctx_t *)data;
    if (!key || !value) return 0;
    if (ctx->op == 0) {
        if (strcmp(key, "default.audio.sink") == 0 ||
            strcmp(key, "default.audio.source") == 0 ||
            strcmp(key, "default.configured.audio.sink") == 0 ||
            strcmp(key, "default.configured.audio.source") == 0) {
            if (ctx->default_cb) ctx->default_cb(key, value, ctx->userdata);
        }
    } else if (ctx->op == 2 || ctx->op == 3) {
        if (strcmp(key, "default.audio.source") == 0) {
            free(ctx->default_source_json);
            ctx->default_source_json = strdup(value);
        } else if (strcmp(key, "default.configured.audio.source") == 0) {
            free(ctx->cfg_source_json);
            ctx->cfg_source_json = strdup(value);
        }
    }
    return 0;
}

static const struct pw_metadata_events g_meta_events = {
    PW_VERSION_METADATA_EVENTS,
    .property = on_meta_property,
};

static void on_registry_global(void *data,
                               uint32_t id,
                               uint32_t permissions,
                               const char *type,
                               uint32_t version,
                               const struct spa_dict *props) {
    graph_ctx_t *ctx = (graph_ctx_t *)data;
    if (!type || !props) return;

    if (strcmp(type, PW_TYPE_INTERFACE_Node) == 0) {
        const char *mclass = spa_dict_lookup(props, PW_KEY_MEDIA_CLASS);
        if (!mclass) return;
        int is_sink = strcmp(mclass, "Audio/Sink") == 0;
        int is_src = strcmp(mclass, "Audio/Source") == 0;
        if (!is_sink && !is_src) return;

        const char *name = spa_dict_lookup(props, PW_KEY_NODE_NAME);
        if (!name || name[0] == '\0') return;
        const char *desc = spa_dict_lookup(props, PW_KEY_NODE_DESCRIPTION);
        if (!desc || desc[0] == '\0') desc = spa_dict_lookup(props, PW_KEY_NODE_NICK);
        if (!desc || desc[0] == '\0') desc = name;

        if (ctx->op == 0 && ctx->node_cb) {
            ctx->node_cb(id, name, desc, mclass, ctx->userdata);
        } else if ((ctx->op == 2 || ctx->op == 3) && is_src) {
            add_source_entry(ctx, id, name);
        }
    } else if (strcmp(type, PW_TYPE_INTERFACE_Metadata) == 0) {
        const char *mname = spa_dict_lookup(props, "metadata.name");
        if (mname && strcmp(mname, "default") == 0 && !ctx->metadata) {
            ctx->metadata = (struct pw_metadata *)pw_registry_bind(
                ctx->registry, id, PW_TYPE_INTERFACE_Metadata, PW_VERSION_METADATA, 0);
            if (ctx->metadata) {
                pw_metadata_add_listener(ctx->metadata, &ctx->meta_listener, &g_meta_events, ctx);
            }
        }
    }
}

static const struct pw_registry_events g_reg_events = {
    PW_VERSION_REGISTRY_EVENTS,
    .global = on_registry_global,
};

static void on_core_done(void *data, uint32_t id, int seq) {
    graph_ctx_t *ctx = (graph_ctx_t *)data;
    if (id != PW_ID_CORE || seq != ctx->sync_seq) return;

    if (ctx->op == 0) {
        if (ctx->phase == 0 && ctx->metadata) {
            ctx->phase = 1;
            ctx->sync_seq = pw_core_sync(ctx->core, PW_ID_CORE, 0);
            return;
        }
        ctx->status = 0;
        pw_main_loop_quit(ctx->loop);
        return;
    }

    if (ctx->phase == 0) {
        if (ctx->metadata) {
            /* Flush pending metadata property events before resolving defaults */
            ctx->phase = 1;
            ctx->sync_seq = pw_core_sync(ctx->core, PW_ID_CORE, 0);
            return;
        }
        ctx->phase = 1;
    }

    if (ctx->phase == 1) {
        if (ctx->op == 1) {
            if (!ctx->metadata || !ctx->target_name) {
                ctx->status = -ENOENT;
                pw_main_loop_quit(ctx->loop);
                return;
            }
            char esc[512];
            char val[600];
            json_escape_name(ctx->target_name, esc, sizeof(esc));
            snprintf(val, sizeof(val), "{\"name\":\"%s\"}", esc);
            const char *key = ctx->is_sink ? "default.configured.audio.sink"
                                           : "default.configured.audio.source";
            pw_metadata_set_property(ctx->metadata, PW_ID_CORE, key, "Spa:String:JSON", val);
            ctx->phase = 2;
            ctx->sync_seq = pw_core_sync(ctx->core, PW_ID_CORE, 0);
            return;
        }

        if (ctx->op == 2 || ctx->op == 3) {
            char *def_name = extract_json_name(ctx->default_source_json);
            if (!def_name) def_name = extract_json_name(ctx->cfg_source_json);
            uint32_t src_id = find_source_id(ctx, def_name);
            free(def_name);
            if (src_id == PW_ID_ANY) {
                ctx->status = -ENOENT;
                pw_main_loop_quit(ctx->loop);
                return;
            }
            ctx->target_node = (struct pw_node *)pw_registry_bind(
                ctx->registry, src_id, PW_TYPE_INTERFACE_Node, PW_VERSION_NODE, 0);
            if (!ctx->target_node) {
                ctx->status = -EIO;
                pw_main_loop_quit(ctx->loop);
                return;
            }
            if (ctx->op == 2) {
                pw_node_add_listener(ctx->target_node, &ctx->node_listener, &g_node_events, ctx);
                pw_node_enum_params(ctx->target_node, 0, SPA_PARAM_Props, 0, UINT32_MAX, NULL);
            } else {
                uint8_t pod_buf[256];
                struct spa_pod_builder b = SPA_POD_BUILDER_INIT(pod_buf, sizeof(pod_buf));
                struct spa_pod *pod = (struct spa_pod *)spa_pod_builder_add_object(
                    &b,
                    SPA_TYPE_OBJECT_Props, SPA_PARAM_Props,
                    SPA_PROP_mute, SPA_POD_Bool(ctx->set_muted != 0));
                pw_node_set_param(ctx->target_node, SPA_PARAM_Props, 0, pod);
            }
            ctx->phase = 2;
            ctx->sync_seq = pw_core_sync(ctx->core, PW_ID_CORE, 0);
            return;
        }
    }

    ctx->status = (ctx->op == 2 && !ctx->got_mute) ? -ENOENT : 0;
    pw_main_loop_quit(ctx->loop);
}

static void on_core_error(void *data, uint32_t id, int seq, int res, const char *message) {
    graph_ctx_t *ctx = (graph_ctx_t *)data;
    if (id == PW_ID_CORE) {
        ctx->status = res < 0 ? res : -EIO;
        pw_main_loop_quit(ctx->loop);
    }
}

static const struct pw_core_events g_core_events = {
    PW_VERSION_CORE_EVENTS,
    .done = on_core_done,
    .error = on_core_error,
};

static void on_timeout(void *data, uint64_t expirations) {
    graph_ctx_t *ctx = (graph_ctx_t *)data;
    if (ctx->status == -EINPROGRESS) ctx->status = -ETIMEDOUT;
    pw_main_loop_quit(ctx->loop);
}

static int run_graph_op(graph_ctx_t *ctx) {
    nova_pw_ensure_init();
    ctx->status = -EINPROGRESS;
    ctx->loop = pw_main_loop_new(NULL);
    if (!ctx->loop) return -ENOMEM;

    ctx->context = pw_context_new(pw_main_loop_get_loop(ctx->loop), NULL, 0);
    if (!ctx->context) {
        pw_main_loop_destroy(ctx->loop);
        return -ENOMEM;
    }

    ctx->core = pw_context_connect(ctx->context, NULL, 0);
    if (!ctx->core) {
        pw_context_destroy(ctx->context);
        pw_main_loop_destroy(ctx->loop);
        return -ECONNREFUSED;
    }

    pw_core_add_listener(ctx->core, &ctx->core_listener, &g_core_events, ctx);
    ctx->registry = pw_core_get_registry(ctx->core, PW_VERSION_REGISTRY, 0);
    pw_registry_add_listener(ctx->registry, &ctx->reg_listener, &g_reg_events, ctx);

    struct spa_source *timer = pw_loop_add_timer(pw_main_loop_get_loop(ctx->loop), on_timeout, ctx);
    struct timespec timeout;
    timeout.tv_sec = 1;
    timeout.tv_nsec = 500000000L; /* 1.5s safety bound */
    pw_loop_update_timer(pw_main_loop_get_loop(ctx->loop), timer, &timeout, NULL, false);

    ctx->sync_seq = pw_core_sync(ctx->core, PW_ID_CORE, 0);
    pw_main_loop_run(ctx->loop);

    if (timer) pw_loop_destroy_source(pw_main_loop_get_loop(ctx->loop), timer);
    if (ctx->target_node) pw_proxy_destroy((struct pw_proxy *)ctx->target_node);
    if (ctx->metadata) pw_proxy_destroy((struct pw_proxy *)ctx->metadata);
    if (ctx->registry) pw_proxy_destroy((struct pw_proxy *)ctx->registry);
    pw_core_disconnect(ctx->core);
    pw_context_destroy(ctx->context);
    pw_main_loop_destroy(ctx->loop);
    free(ctx->default_source_json);
    free(ctx->cfg_source_json);
    free_sources(ctx);
    return ctx->status;
}

int nova_pw_list_graph(nova_pw_node_cb node_cb, nova_pw_default_cb default_cb, void *userdata) {
    graph_ctx_t ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.op = 0;
    ctx.node_cb = node_cb;
    ctx.default_cb = default_cb;
    ctx.userdata = userdata;
    return run_graph_op(&ctx);
}

int nova_pw_set_default(int is_sink, const char *node_name) {
    if (!node_name || node_name[0] == '\0') return -EINVAL;
    graph_ctx_t ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.op = 1;
    ctx.is_sink = is_sink ? 1 : 0;
    ctx.target_name = node_name;
    return run_graph_op(&ctx);
}

int nova_pw_get_default_source_mute(int *out_muted) {
    if (!out_muted) return -EINVAL;
    graph_ctx_t ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.op = 2;
    int rc = run_graph_op(&ctx);
    if (rc == 0) *out_muted = ctx.muted_val;
    return rc;
}

int nova_pw_set_default_source_mute(int muted) {
    graph_ctx_t ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.op = 3;
    ctx.set_muted = muted ? 1 : 0;
    return run_graph_op(&ctx);
}
