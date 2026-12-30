#define _POSIX_C_SOURCE 200809L

#include "nova_vaapi.h"

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/avutil.h>
#include <libavutil/channel_layout.h>
#include <libavutil/error.h>
#include <libavutil/hwcontext.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libavutil/pixfmt.h>
#include <libswscale/swscale.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct NovaVaapiEncoder {
    AVFormatContext *fmt;
    AVCodecContext *vctx;
    AVStream *vstream;
    AVBufferRef *hw_device_ctx;
    AVBufferRef *hw_frames_ctx;
    AVFrame *sw_frame;
    AVFrame *hw_frame;
    AVPacket *vpkt;
    struct SwsContext *sws;
    int sws_src_w;
    int sws_src_h;
    int sws_src_fmt;
    int used_hw;
    int out_w;
    int out_h;
    int64_t last_vpts;

    /* Optional AAC audio stream */
    AVCodecContext *actx;
    AVStream *astream;
    AVFrame *aframe;
    AVPacket *apkt;
    int enable_audio;
    int audio_channels;
    int audio_sample_rate;
    int audio_frame_size;
    int audio_buffered;
    int64_t audio_pts;
    float *audio_buf_l;
    float *audio_buf_r;

    pthread_mutex_t mux_mtx;
    int finished;
    int header_written;
};

static void set_err(char *buf, size_t len, const char *fmt, ...) {
    if (!buf || len == 0) {
        return;
    }
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, len, fmt, ap);
    va_end(ap);
}

static void set_av_err(char *buf, size_t len, const char *prefix, int errnum) {
    char avbuf[192];
    av_strerror(errnum, avbuf, sizeof(avbuf));
    set_err(buf, len, "%s: %s", prefix, avbuf);
}

static enum AVPixelFormat map_pixfmt(int pixfmt) {
    switch (pixfmt) {
        case NOVA_PIXFMT_BGRA:
            return AV_PIX_FMT_BGRA;
        case NOVA_PIXFMT_RGBA:
            return AV_PIX_FMT_RGBA;
        case NOVA_PIXFMT_RGB24:
            return AV_PIX_FMT_RGB24;
        default:
            return AV_PIX_FMT_NONE;
    }
}

static int drain_packets_locked(AVFormatContext *fmt,
                                AVCodecContext *ctx,
                                AVStream *stream,
                                AVPacket *pkt,
                                char *err_buf,
                                size_t err_len) {
    for (;;) {
        int rc = avcodec_receive_packet(ctx, pkt);
        if (rc == AVERROR(EAGAIN) || rc == AVERROR_EOF) {
            return 0;
        }
        if (rc < 0) {
            set_av_err(err_buf, err_len, "avcodec_receive_packet failed", rc);
            return -1;
        }
        av_packet_rescale_ts(pkt, ctx->time_base, stream->time_base);
        pkt->stream_index = stream->index;
        int wrc = av_interleaved_write_frame(fmt, pkt);
        av_packet_unref(pkt);
        if (wrc < 0) {
            set_av_err(err_buf, err_len, "av_interleaved_write_frame failed", wrc);
            return -1;
        }
    }
}

static int try_open_vaapi_video(NovaVaapiEncoder *enc,
                                const char *dev_path,
                                int codec_kind,
                                int fps,
                                int quality) {
    const char *enc_name = (codec_kind == NOVA_CODEC_HEVC) ? "hevc_vaapi" : "h264_vaapi";
    const AVCodec *codec = avcodec_find_encoder_by_name(enc_name);
    if (!codec) {
        return -1;
    }

    AVBufferRef *hw_dev = NULL;
    if (av_hwdevice_ctx_create(&hw_dev, AV_HWDEVICE_TYPE_VAAPI, dev_path, NULL, 0) < 0) {
        return -1;
    }

    AVBufferRef *hw_frames = av_hwframe_ctx_alloc(hw_dev);
    if (!hw_frames) {
        av_buffer_unref(&hw_dev);
        return -1;
    }

    AVHWFramesContext *fctx = (AVHWFramesContext *)hw_frames->data;
    fctx->format = AV_PIX_FMT_VAAPI;
    fctx->sw_format = AV_PIX_FMT_NV12;
    fctx->width = enc->out_w;
    fctx->height = enc->out_h;
    fctx->initial_pool_size = 16;

    if (av_hwframe_ctx_init(hw_frames) < 0) {
        av_buffer_unref(&hw_frames);
        av_buffer_unref(&hw_dev);
        return -1;
    }

    AVCodecContext *vctx = avcodec_alloc_context3(codec);
    if (!vctx) {
        av_buffer_unref(&hw_frames);
        av_buffer_unref(&hw_dev);
        return -1;
    }

    vctx->width = enc->out_w;
    vctx->height = enc->out_h;
    vctx->time_base = (AVRational){1, 1000000};
    vctx->framerate = (AVRational){fps, 1};
    vctx->gop_size = fps * 2;
    vctx->max_b_frames = 0;
    vctx->pix_fmt = AV_PIX_FMT_VAAPI;
    vctx->sample_aspect_ratio = (AVRational){1, 1};
    vctx->hw_frames_ctx = av_buffer_ref(hw_frames);
    if (!vctx->hw_frames_ctx) {
        avcodec_free_context(&vctx);
        av_buffer_unref(&hw_frames);
        av_buffer_unref(&hw_dev);
        return -1;
    }

    if (enc->fmt->oformat->flags & AVFMT_GLOBALHEADER) {
        vctx->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    }

    if (av_opt_set(vctx->priv_data, "rc_mode", "CQP", 0) == 0) {
        av_opt_set_int(vctx->priv_data, "qp", quality, 0);
    } else {
        vctx->global_quality = quality;
    }

    if (avcodec_open2(vctx, codec, NULL) < 0) {
        avcodec_free_context(&vctx);
        av_buffer_unref(&hw_frames);
        av_buffer_unref(&hw_dev);
        return -1;
    }

    enc->hw_device_ctx = hw_dev;
    enc->hw_frames_ctx = hw_frames;
    enc->vctx = vctx;
    enc->used_hw = 1;
    return 0;
}

static int open_sw_video(NovaVaapiEncoder *enc,
                         int fps,
                         int quality,
                         char *err_buf,
                         size_t err_len) {
    const AVCodec *codec = avcodec_find_encoder_by_name("libx264");
    if (!codec) {
        codec = avcodec_find_encoder(AV_CODEC_ID_H264);
    }
    if (!codec) {
        set_err(err_buf, err_len, "Neither VA-API nor software H.264 encoder is available.");
        return -1;
    }

    AVCodecContext *vctx = avcodec_alloc_context3(codec);
    if (!vctx) {
        set_err(err_buf, err_len, "Failed allocating software video codec context.");
        return -1;
    }

    vctx->width = enc->out_w;
    vctx->height = enc->out_h;
    vctx->time_base = (AVRational){1, 1000000};
    vctx->framerate = (AVRational){fps, 1};
    vctx->gop_size = fps * 2;
    vctx->max_b_frames = 0;
    vctx->pix_fmt = AV_PIX_FMT_YUV420P;
    vctx->sample_aspect_ratio = (AVRational){1, 1};

    if (enc->fmt->oformat->flags & AVFMT_GLOBALHEADER) {
        vctx->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    }

    av_opt_set(vctx->priv_data, "preset", "ultrafast", 0);
    av_opt_set(vctx->priv_data, "tune", "zerolatency", 0);
    av_opt_set_int(vctx->priv_data, "crf", quality, 0);

    int rc = avcodec_open2(vctx, codec, NULL);
    if (rc < 0) {
        set_av_err(err_buf, err_len, "Failed opening software H.264 encoder", rc);
        avcodec_free_context(&vctx);
        return -1;
    }

    enc->vctx = vctx;
    enc->used_hw = 0;
    return 0;
}

static int open_audio_stream(NovaVaapiEncoder *enc,
                             int sample_rate,
                             int channels,
                             char *err_buf,
                             size_t err_len) {
    const AVCodec *acodec = avcodec_find_encoder_by_name("aac");
    if (!acodec) {
        acodec = avcodec_find_encoder(AV_CODEC_ID_AAC);
    }
    if (!acodec) {
        set_err(err_buf, err_len, "AAC audio encoder unavailable.");
        return -1;
    }

    AVCodecContext *actx = avcodec_alloc_context3(acodec);
    if (!actx) {
        set_err(err_buf, err_len, "Failed allocating AAC codec context.");
        return -1;
    }

    actx->sample_fmt = AV_SAMPLE_FMT_FLTP;
    actx->sample_rate = (sample_rate > 0) ? sample_rate : 48000;
    av_channel_layout_default(&actx->ch_layout, (channels == 1) ? 1 : 2);
    actx->bit_rate = 160000;
    actx->time_base = (AVRational){1, actx->sample_rate};
    if (enc->fmt->oformat->flags & AVFMT_GLOBALHEADER) {
        actx->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    }

    int rc = avcodec_open2(actx, acodec, NULL);
    if (rc < 0) {
        set_av_err(err_buf, err_len, "Failed opening AAC encoder", rc);
        avcodec_free_context(&actx);
        return -1;
    }

    AVStream *astream = avformat_new_stream(enc->fmt, NULL);
    if (!astream) {
        set_err(err_buf, err_len, "Failed creating MP4 audio stream.");
        avcodec_free_context(&actx);
        return -1;
    }
    astream->time_base = actx->time_base;
    rc = avcodec_parameters_from_context(astream->codecpar, actx);
    if (rc < 0) {
        set_av_err(err_buf, err_len, "Failed copying AAC codec parameters", rc);
        avcodec_free_context(&actx);
        return -1;
    }

    int frame_sz = (actx->frame_size > 0) ? actx->frame_size : 1024;
    enc->aframe = av_frame_alloc();
    enc->apkt = av_packet_alloc();
    enc->audio_buf_l = (float *)calloc((size_t)frame_sz, sizeof(float));
    enc->audio_buf_r = (float *)calloc((size_t)frame_sz, sizeof(float));
    if (!enc->aframe || !enc->apkt || !enc->audio_buf_l || !enc->audio_buf_r) {
        set_err(err_buf, err_len, "Out of memory allocating audio encoder buffers.");
        avcodec_free_context(&actx);
        return -1;
    }

    enc->aframe->format = actx->sample_fmt;
    enc->aframe->nb_samples = frame_sz;
    av_channel_layout_copy(&enc->aframe->ch_layout, &actx->ch_layout);
    enc->aframe->sample_rate = actx->sample_rate;
    rc = av_frame_get_buffer(enc->aframe, 0);
    if (rc < 0) {
        set_av_err(err_buf, err_len, "av_frame_get_buffer (audio) failed", rc);
        avcodec_free_context(&actx);
        return -1;
    }

    enc->actx = actx;
    enc->astream = astream;
    enc->enable_audio = 1;
    enc->audio_channels = (channels == 1) ? 1 : 2;
    enc->audio_sample_rate = actx->sample_rate;
    enc->audio_frame_size = frame_sz;
    enc->audio_buffered = 0;
    enc->audio_pts = 0;
    return 0;
}

static int flush_audio_frame(NovaVaapiEncoder *enc,
                             int nb_samples,
                             char *err_buf,
                             size_t err_len) {
    int rc = av_frame_make_writable(enc->aframe);
    if (rc < 0) {
        set_av_err(err_buf, err_len, "av_frame_make_writable (audio) failed", rc);
        return -1;
    }

    /* Zero-pad partial final frame cleanly */
    if (nb_samples < enc->audio_frame_size) {
        memset(enc->audio_buf_l + nb_samples, 0,
               (size_t)(enc->audio_frame_size - nb_samples) * sizeof(float));
        if (enc->audio_channels > 1) {
            memset(enc->audio_buf_r + nb_samples, 0,
                   (size_t)(enc->audio_frame_size - nb_samples) * sizeof(float));
        }
    }

    enc->aframe->nb_samples = enc->audio_frame_size;
    memcpy(enc->aframe->data[0], enc->audio_buf_l, (size_t)enc->audio_frame_size * sizeof(float));
    if (enc->audio_channels > 1 && enc->aframe->data[1]) {
        memcpy(enc->aframe->data[1], enc->audio_buf_r,
               (size_t)enc->audio_frame_size * sizeof(float));
    }
    enc->aframe->pts = enc->audio_pts;
    enc->audio_pts += nb_samples;

    pthread_mutex_lock(&enc->mux_mtx);
    rc = avcodec_send_frame(enc->actx, enc->aframe);
    if (rc < 0) {
        pthread_mutex_unlock(&enc->mux_mtx);
        set_av_err(err_buf, err_len, "avcodec_send_frame (audio) failed", rc);
        return -1;
    }
    rc = drain_packets_locked(enc->fmt, enc->actx, enc->astream, enc->apkt, err_buf, err_len);
    pthread_mutex_unlock(&enc->mux_mtx);
    enc->audio_buffered = 0;
    return rc;
}

NovaVaapiEncoder *nova_vaapi_open(const NovaVaapiConfig *cfg,
                                  int *out_used_hw,
                                  char *err_buf,
                                  size_t err_len) {
    if (!cfg || !cfg->output_path || cfg->output_path[0] == '\0') {
        set_err(err_buf, err_len, "Missing output path.");
        return NULL;
    }
    if (cfg->width < 16 || cfg->height < 16) {
        set_err(err_buf, err_len, "Invalid video dimensions (%dx%d).", cfg->width, cfg->height);
        return NULL;
    }

    NovaVaapiEncoder *enc = (NovaVaapiEncoder *)calloc(1, sizeof(NovaVaapiEncoder));
    if (!enc) {
        set_err(err_buf, err_len, "Out of memory allocating NovaVaapiEncoder.");
        return NULL;
    }
    pthread_mutex_init(&enc->mux_mtx, NULL);
    enc->out_w = (cfg->width & ~1);
    enc->out_h = (cfg->height & ~1);
    if (enc->out_w < 16) enc->out_w = 16;
    if (enc->out_h < 16) enc->out_h = 16;
    enc->last_vpts = -1;

    int fps = (cfg->fps > 0 && cfg->fps <= 240) ? cfg->fps : 60;
    int quality = (cfg->quality >= 1 && cfg->quality <= 51) ? cfg->quality : 22;

    int rc = avformat_alloc_output_context2(&enc->fmt, NULL, "mp4", cfg->output_path);
    if (rc < 0 || !enc->fmt) {
        set_av_err(err_buf, err_len, "avformat_alloc_output_context2 failed", rc < 0 ? rc : AVERROR_UNKNOWN);
        nova_vaapi_close(enc);
        return NULL;
    }

    const char *dev = (cfg->vaapi_device && cfg->vaapi_device[0] != '\0')
                          ? cfg->vaapi_device
                          : "/dev/dri/renderD128";
    int opened_hw = 0;
    if (strcmp(dev, "__none__") != 0) {
        if (try_open_vaapi_video(enc, dev, cfg->codec, fps, quality) == 0) {
            opened_hw = 1;
        }
    }
    if (!opened_hw) {
        if (open_sw_video(enc, fps, quality, err_buf, err_len) != 0) {
            nova_vaapi_close(enc);
            return NULL;
        }
    }

    enc->vstream = avformat_new_stream(enc->fmt, NULL);
    if (!enc->vstream) {
        set_err(err_buf, err_len, "Failed creating MP4 video stream.");
        nova_vaapi_close(enc);
        return NULL;
    }
    enc->vstream->time_base = enc->vctx->time_base;
    enc->vstream->avg_frame_rate = (AVRational){fps, 1};
    rc = avcodec_parameters_from_context(enc->vstream->codecpar, enc->vctx);
    if (rc < 0) {
        set_av_err(err_buf, err_len, "Failed copying video codec parameters", rc);
        nova_vaapi_close(enc);
        return NULL;
    }

    enc->sw_frame = av_frame_alloc();
    enc->hw_frame = av_frame_alloc();
    enc->vpkt = av_packet_alloc();
    if (!enc->sw_frame || !enc->hw_frame || !enc->vpkt) {
        set_err(err_buf, err_len, "Out of memory allocating video frames.");
        nova_vaapi_close(enc);
        return NULL;
    }

    enc->sw_frame->format = enc->used_hw ? AV_PIX_FMT_NV12 : AV_PIX_FMT_YUV420P;
    enc->sw_frame->width = enc->out_w;
    enc->sw_frame->height = enc->out_h;
    rc = av_frame_get_buffer(enc->sw_frame, 32);
    if (rc < 0) {
        set_av_err(err_buf, err_len, "av_frame_get_buffer (video) failed", rc);
        nova_vaapi_close(enc);
        return NULL;
    }

    if (cfg->enable_audio) {
        if (open_audio_stream(enc, cfg->audio_sample_rate, cfg->audio_channels, err_buf, err_len) != 0) {
            nova_vaapi_close(enc);
            return NULL;
        }
    }

    if (!(enc->fmt->oformat->flags & AVFMT_NOFILE)) {
        rc = avio_open(&enc->fmt->pb, cfg->output_path, AVIO_FLAG_WRITE);
        if (rc < 0) {
            set_av_err(err_buf, err_len, "Failed opening output MP4 file", rc);
            nova_vaapi_close(enc);
            return NULL;
        }
    }

    AVDictionary *opts = NULL;
    av_dict_set(&opts, "movflags", "+faststart", 0);
    rc = avformat_write_header(enc->fmt, &opts);
    av_dict_free(&opts);
    if (rc < 0) {
        set_av_err(err_buf, err_len, "avformat_write_header failed", rc);
        nova_vaapi_close(enc);
        return NULL;
    }
    enc->header_written = 1;

    if (out_used_hw) {
        *out_used_hw = enc->used_hw;
    }
    return enc;
}

int nova_vaapi_push_video(NovaVaapiEncoder *enc,
                          const uint8_t *data,
                          int src_w,
                          int src_h,
                          int stride,
                          int pixfmt,
                          int y_invert,
                          int64_t pts_us,
                          char *err_buf,
                          size_t err_len) {
    if (!enc || enc->finished || !data || src_w <= 0 || src_h <= 0 || stride <= 0) {
        set_err(err_buf, err_len, "Invalid video frame input.");
        return -1;
    }

    enum AVPixelFormat av_src_fmt = map_pixfmt(pixfmt);
    if (av_src_fmt == AV_PIX_FMT_NONE) {
        set_err(err_buf, err_len, "Unsupported pixel format %d.", pixfmt);
        return -1;
    }

    enum AVPixelFormat dst_fmt = enc->used_hw ? AV_PIX_FMT_NV12 : AV_PIX_FMT_YUV420P;
    if (!enc->sws || enc->sws_src_w != src_w || enc->sws_src_h != src_h ||
        enc->sws_src_fmt != (int)av_src_fmt) {
        sws_freeContext(enc->sws);
        enc->sws = sws_getContext(src_w, src_h, av_src_fmt,
                                  enc->out_w, enc->out_h, dst_fmt,
                                  SWS_BILINEAR, NULL, NULL, NULL);
        if (!enc->sws) {
            set_err(err_buf, err_len, "sws_getContext failed.");
            return -1;
        }
        enc->sws_src_w = src_w;
        enc->sws_src_h = src_h;
        enc->sws_src_fmt = (int)av_src_fmt;
    }

    int rc = av_frame_make_writable(enc->sw_frame);
    if (rc < 0) {
        set_av_err(err_buf, err_len, "av_frame_make_writable (video) failed", rc);
        return -1;
    }

    const uint8_t *src_data[4] = {NULL, NULL, NULL, NULL};
    int src_linesize[4] = {0, 0, 0, 0};
    if (y_invert) {
        src_data[0] = data + (size_t)(src_h - 1) * (size_t)stride;
        src_linesize[0] = -stride;
    } else {
        src_data[0] = data;
        src_linesize[0] = stride;
    }

    sws_scale(enc->sws, src_data, src_linesize, 0, src_h,
              enc->sw_frame->data, enc->sw_frame->linesize);

    int64_t pts = (pts_us >= 0) ? pts_us : (enc->last_vpts + 16667);
    if (pts <= enc->last_vpts) {
        pts = enc->last_vpts + 1;
    }
    enc->last_vpts = pts;

    AVFrame *frame_to_send = enc->sw_frame;
    if (enc->used_hw) {
        av_frame_unref(enc->hw_frame);
        rc = av_hwframe_get_buffer(enc->vctx->hw_frames_ctx, enc->hw_frame, 0);
        if (rc < 0) {
            set_av_err(err_buf, err_len, "av_hwframe_get_buffer failed", rc);
            return -1;
        }
        rc = av_hwframe_transfer_data(enc->hw_frame, enc->sw_frame, 0);
        if (rc < 0) {
            set_av_err(err_buf, err_len, "av_hwframe_transfer_data failed", rc);
            return -1;
        }
        frame_to_send = enc->hw_frame;
    }
    frame_to_send->pts = pts;

    pthread_mutex_lock(&enc->mux_mtx);
    rc = avcodec_send_frame(enc->vctx, frame_to_send);
    if (rc < 0) {
        pthread_mutex_unlock(&enc->mux_mtx);
        set_av_err(err_buf, err_len, "avcodec_send_frame (video) failed", rc);
        return -1;
    }
    rc = drain_packets_locked(enc->fmt, enc->vctx, enc->vstream, enc->vpkt, err_buf, err_len);
    pthread_mutex_unlock(&enc->mux_mtx);
    return rc;
}

int nova_vaapi_push_audio_s16(NovaVaapiEncoder *enc,
                              const int16_t *samples,
                              int num_frames,
                              char *err_buf,
                              size_t err_len) {
    if (!enc || enc->finished || !enc->enable_audio || !enc->actx || !samples || num_frames <= 0) {
        return 0;
    }

    int ch = enc->audio_channels;
    int offset = 0;
    while (offset < num_frames) {
        int space = enc->audio_frame_size - enc->audio_buffered;
        int take = num_frames - offset;
        if (take > space) {
            take = space;
        }

        for (int i = 0; i < take; i++) {
            int src_idx = (offset + i) * ch;
            enc->audio_buf_l[enc->audio_buffered + i] = (float)samples[src_idx] / 32768.0f;
            if (ch > 1) {
                enc->audio_buf_r[enc->audio_buffered + i] = (float)samples[src_idx + 1] / 32768.0f;
            }
        }
        enc->audio_buffered += take;
        offset += take;

        if (enc->audio_buffered >= enc->audio_frame_size) {
            if (flush_audio_frame(enc, enc->audio_frame_size, err_buf, err_len) != 0) {
                return -1;
            }
        }
    }
    return 0;
}

int nova_vaapi_finish(NovaVaapiEncoder *enc, char *err_buf, size_t err_len) {
    if (!enc || enc->finished) {
        return 0;
    }

    int ret = 0;
    if (enc->enable_audio && enc->actx && enc->audio_buffered > 0) {
        if (flush_audio_frame(enc, enc->audio_buffered, err_buf, err_len) != 0) {
            ret = -1;
        }
    }

    pthread_mutex_lock(&enc->mux_mtx);
    if (enc->vctx) {
        int rc = avcodec_send_frame(enc->vctx, NULL);
        if (rc >= 0 || rc == AVERROR_EOF) {
            if (drain_packets_locked(enc->fmt, enc->vctx, enc->vstream, enc->vpkt, err_buf, err_len) != 0) {
                ret = -1;
            }
        }
    }
    if (enc->enable_audio && enc->actx) {
        int rc = avcodec_send_frame(enc->actx, NULL);
        if (rc >= 0 || rc == AVERROR_EOF) {
            if (drain_packets_locked(enc->fmt, enc->actx, enc->astream, enc->apkt, err_buf, err_len) != 0) {
                ret = -1;
            }
        }
    }
    if (enc->header_written && enc->fmt) {
        int wrc = av_write_trailer(enc->fmt);
        if (wrc < 0 && ret == 0) {
            set_av_err(err_buf, err_len, "av_write_trailer failed", wrc);
            ret = -1;
        }
        enc->header_written = 0;
    }
    if (enc->fmt && !(enc->fmt->oformat->flags & AVFMT_NOFILE) && enc->fmt->pb) {
        avio_closep(&enc->fmt->pb);
    }
    enc->finished = 1;
    pthread_mutex_unlock(&enc->mux_mtx);
    return ret;
}

void nova_vaapi_close(NovaVaapiEncoder *enc) {
    if (!enc) {
        return;
    }
    if (enc->sws) {
        sws_freeContext(enc->sws);
    }
    if (enc->vpkt) {
        av_packet_free(&enc->vpkt);
    }
    if (enc->apkt) {
        av_packet_free(&enc->apkt);
    }
    if (enc->sw_frame) {
        av_frame_free(&enc->sw_frame);
    }
    if (enc->hw_frame) {
        av_frame_free(&enc->hw_frame);
    }
    if (enc->aframe) {
        av_frame_free(&enc->aframe);
    }
    free(enc->audio_buf_l);
    free(enc->audio_buf_r);
    if (enc->vctx) {
        avcodec_free_context(&enc->vctx);
    }
    if (enc->actx) {
        avcodec_free_context(&enc->actx);
    }
    if (enc->hw_frames_ctx) {
        av_buffer_unref(&enc->hw_frames_ctx);
    }
    if (enc->hw_device_ctx) {
        av_buffer_unref(&enc->hw_device_ctx);
    }
    if (enc->fmt) {
        if (!(enc->fmt->oformat->flags & AVFMT_NOFILE) && enc->fmt->pb) {
            avio_closep(&enc->fmt->pb);
        }
        avformat_free_context(enc->fmt);
    }
    pthread_mutex_destroy(&enc->mux_mtx);
    free(enc);
}
