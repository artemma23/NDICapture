// Minimal runtime loader for the NDI library (libndi.dylib).
// The library is opened with dlopen at runtime, so the app builds
// without the NDI SDK headers and works with NDI 5 or NDI 6 runtimes.
#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Tries `preferred_path` first, then the standard install locations.
// Returns 1 on success and writes the loaded path into `out_path`.
int ndi_load(const char *preferred_path, char *out_path, int out_len);

// NDI version string (empty if not loaded).
const char *ndi_version(void);

// Creates an NDI sender. clock_video=1 makes video sends pace themselves
// to the frame rate given in each frame (constant output frame rate).
void *ndi_send_create(const char *name, int clock_video);
void ndi_send_destroy(void *instance);

// Sends one 32-bit BGRA/BGRX frame (alpha ignored).
void ndi_send_video_bgrx(void *instance, int width, int height, int stride,
                         const uint8_t *data, int fps_n, int fps_d);

// Sends one UYVY (4:2:2) frame — half the bandwidth/CPU of BGRX for NDI.
void ndi_send_video_uyvy(void *instance, int width, int height, int stride,
                         const uint8_t *data, int fps_n, int fps_d);

// Async variants: NDI compresses on its own thread while we prepare the next frame.
// The buffer must stay valid and unchanged until the NEXT async call or ndi_send_flush returns.
int ndi_has_async(void);
void ndi_send_video_bgrx_async(void *instance, int width, int height, int stride,
                               const uint8_t *data, int fps_n, int fps_d);
void ndi_send_video_uyvy_async(void *instance, int width, int height, int stride,
                               const uint8_t *data, int fps_n, int fps_d);
void ndi_send_flush(void *instance);   // waits until the last async frame is done

// Sends planar 32-bit float audio (channel after channel).
void ndi_send_audio_planar(void *instance, int sample_rate, int channels,
                           int samples, const float *data,
                           int channel_stride_bytes);

// Number of receivers currently connected (e.g. vMix).
int ndi_send_connections(void *instance);

// Tally from receivers (vMix Program/Preview). Returns 1 if supported.
int ndi_send_tally(void *instance, int *on_program, int *on_preview);

// Full network name of this sender, e.g. "MACBOOK (Mac Capture)". "" if unknown.
const char *ndi_send_source_name(void *instance);

// ---- Receiving (Canvas outputs) ----
// Source discovery. ndi_find_sources writes names separated by '\n'; returns the count.
void *ndi_find_create(void);
int ndi_find_sources(void *finder, char *out, int out_len);
void ndi_find_destroy(void *finder);

// Receiver that delivers 8-bit BGRA/BGRX frames at full quality.
void *ndi_recv_create(const char *source_name);
// 1 = got a video frame (release it with ndi_recv_free), 0 = nothing yet, -1 = connection error.
int ndi_recv_video(void *recv, int timeout_ms, int *width, int *height, int *stride,
                   const uint8_t **data, void **frame_handle);
void ndi_recv_free(void *recv, void *frame_handle);
void ndi_recv_destroy(void *recv);

#ifdef __cplusplus
}
#endif
