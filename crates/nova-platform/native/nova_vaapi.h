#ifndef NOVA_VAAPI_H
#define NOVA_VAAPI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NOVA_PIXFMT_BGRA  0
#define NOVA_PIXFMT_RGBA  1
#define NOVA_PIXFMT_RGB24 2

#define NOVA_CODEC_H264   0
#define NOVA_CODEC_HEVC   1

typedef struct NovaVaapiConfig {
    const char *output_path;
    const char *vaapi_device; /* NULL or empty uses "/dev/dri/renderD128"; "__none__" forces SW */
    int width;
    int height;
    int fps;
    int codec;            /* NOVA_CODEC_H264 or NOVA_CODEC_HEVC */
    int quality;          /* CQP / CRF, default 22 */
    int enable_audio;     /* 0 or 1 */
    int audio_sample_rate;/* default 48000 */
    int audio_channels;   /* default 2 (stereo interleaved s16le) */
} NovaVaapiConfig;

typedef struct NovaVaapiEncoder NovaVaapiEncoder;

NovaVaapiEncoder *nova_vaapi_open(const NovaVaapiConfig *cfg,
                                  int *out_used_hw,
                                  char *err_buf,
                                  size_t err_len);

int nova_vaapi_push_video(NovaVaapiEncoder *enc,
                          const uint8_t *data,
                          int src_w,
                          int src_h,
                          int stride,
                          int pixfmt,
                          int y_invert,
                          int64_t pts_us,
                          char *err_buf,
                          size_t err_len);

int nova_vaapi_push_audio_s16(NovaVaapiEncoder *enc,
                              const int16_t *samples,
                              int num_frames,
                              char *err_buf,
                              size_t err_len);

int nova_vaapi_finish(NovaVaapiEncoder *enc, char *err_buf, size_t err_len);

void nova_vaapi_close(NovaVaapiEncoder *enc);

#ifdef __cplusplus
}
#endif

#endif /* NOVA_VAAPI_H */
