#include "ndi_loader.h"

#include <dlfcn.h>
#include <glob.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ---- Subset of the public NDI C ABI (Processing.NDI.*.h) ----------------

typedef struct {
    const char *p_ndi_name;
    const char *p_groups;
    bool clock_video;
    bool clock_audio;
} NDIlib_send_create_t;

typedef struct {
    int xres, yres;
    uint32_t FourCC;
    int frame_rate_N, frame_rate_D;
    float picture_aspect_ratio;
    int frame_format_type;          // 1 = progressive
    int64_t timecode;
    uint8_t *p_data;
    int line_stride_in_bytes;       // union with data_size_in_bytes
    const char *p_metadata;
    int64_t timestamp;
} NDIlib_video_frame_v2_t;

typedef struct {
    int sample_rate;
    int no_channels;
    int no_samples;
    int64_t timecode;
    float *p_data;
    int channel_stride_in_bytes;
    const char *p_metadata;
    int64_t timestamp;
} NDIlib_audio_frame_v2_t;

typedef struct {
    bool on_program;
    bool on_preview;
} NDIlib_tally_t;

typedef struct {
    const char *p_ndi_name;
    const char *p_url_address;
} NDIlib_source_t;

#define NDI_FOURCC(a, b, c, d) \
    ((uint32_t)(uint8_t)(a) | ((uint32_t)(uint8_t)(b) << 8) | \
     ((uint32_t)(uint8_t)(c) << 16) | ((uint32_t)(uint8_t)(d) << 24))
#define NDI_TIMECODE_SYNTHESIZE INT64_MAX

typedef bool (*fn_initialize)(void);
typedef const char *(*fn_version)(void);
typedef void *(*fn_send_create)(const NDIlib_send_create_t *);
typedef void (*fn_send_destroy)(void *);
typedef void (*fn_send_video)(void *, const NDIlib_video_frame_v2_t *);
typedef void (*fn_send_audio)(void *, const NDIlib_audio_frame_v2_t *);
typedef int (*fn_send_conns)(void *, uint32_t);
typedef bool (*fn_send_tally)(void *, NDIlib_tally_t *, uint32_t);

typedef struct {
    bool show_local_sources;
    const char *p_groups;
    const char *p_extra_ips;
} NDIlib_find_create_t;

typedef struct {
    NDIlib_source_t source_to_connect_to;
    int color_format;               // 0 = BGRX_BGRA
    int bandwidth;                  // 100 = highest
    bool allow_video_fields;
    const char *p_ndi_recv_name;
} NDIlib_recv_create_v3_t;

typedef void *(*fn_find_create)(const NDIlib_find_create_t *);
typedef const NDIlib_source_t *(*fn_find_sources)(void *, uint32_t *);
typedef void (*fn_find_destroy)(void *);
typedef void *(*fn_recv_create)(const NDIlib_recv_create_v3_t *);
typedef int (*fn_recv_capture)(void *, NDIlib_video_frame_v2_t *, NDIlib_audio_frame_v2_t *, void *, uint32_t);
typedef void (*fn_recv_free_video)(void *, const NDIlib_video_frame_v2_t *);
typedef void (*fn_recv_destroy)(void *);
typedef const NDIlib_source_t *(*fn_send_srcname)(void *);

static int g_ready = 0;
static fn_version g_version;
static fn_send_create g_send_create;
static fn_send_destroy g_send_destroy;
static fn_send_video g_send_video;
static fn_send_video g_send_video_async;   /* optional: compress on NDI's thread */
static fn_send_audio g_send_audio;
static fn_send_conns g_send_conns;
static fn_send_tally g_send_tally;      // optional
static fn_send_srcname g_send_srcname;  // optional (NDI 5+)
static fn_find_create g_find_create;
static fn_find_sources g_find_sources;
static fn_find_destroy g_find_destroy;
static fn_recv_create g_recv_create;
static fn_recv_capture g_recv_capture;
static fn_recv_free_video g_recv_free_video;
static fn_recv_destroy g_recv_destroy;

static int try_open(const char *path) {
    if (!path || !*path) return 0;
    void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!h) return 0;

    fn_initialize init = (fn_initialize)dlsym(h, "NDIlib_initialize");
    fn_version ver = (fn_version)dlsym(h, "NDIlib_version");
    fn_send_create sc = (fn_send_create)dlsym(h, "NDIlib_send_create");
    fn_send_destroy sd = (fn_send_destroy)dlsym(h, "NDIlib_send_destroy");
    fn_send_video sv = (fn_send_video)dlsym(h, "NDIlib_send_send_video_v2");
    fn_send_audio sa = (fn_send_audio)dlsym(h, "NDIlib_send_send_audio_v2");
    fn_send_conns cn = (fn_send_conns)dlsym(h, "NDIlib_send_get_no_connections");

    if (!init || !sc || !sd || !sv || !sa || !cn || !init()) {
        dlclose(h);
        return 0;
    }
    g_version = ver;
    g_send_create = sc;
    g_send_destroy = sd;
    g_send_video = sv;
    g_send_video_async = (fn_send_video)dlsym(h, "NDIlib_send_send_video_async_v2");
    g_send_audio = sa;
    g_send_conns = cn;
    g_send_tally = (fn_send_tally)dlsym(h, "NDIlib_send_get_tally");
    g_send_srcname = (fn_send_srcname)dlsym(h, "NDIlib_send_get_source_name");
    g_find_create = (fn_find_create)dlsym(h, "NDIlib_find_create_v2");
    g_find_sources = (fn_find_sources)dlsym(h, "NDIlib_find_get_current_sources");
    g_find_destroy = (fn_find_destroy)dlsym(h, "NDIlib_find_destroy");
    g_recv_create = (fn_recv_create)dlsym(h, "NDIlib_recv_create_v3");
    g_recv_capture = (fn_recv_capture)dlsym(h, "NDIlib_recv_capture_v2");
    g_recv_free_video = (fn_recv_free_video)dlsym(h, "NDIlib_recv_free_video_v2");
    g_recv_destroy = (fn_recv_destroy)dlsym(h, "NDIlib_recv_destroy");
    g_ready = 1;
    return 1;
}

static int found(const char *path, char *out, int out_len) {
    if (out && out_len > 0) snprintf(out, (size_t)out_len, "%s", path);
    return 1;
}

int ndi_load(const char *preferred_path, char *out, int out_len) {
    if (g_ready) return 1;
    char buf[2048];

    if (try_open(preferred_path)) return found(preferred_path, out, out_len);

    const char *envs[] = {"NDI_RUNTIME_DIR_V6", "NDI_RUNTIME_DIR_V5"};
    for (size_t i = 0; i < sizeof envs / sizeof envs[0]; i++) {
        const char *dir = getenv(envs[i]);
        if (dir && *dir) {
            snprintf(buf, sizeof buf, "%s/libndi.dylib", dir);
            if (try_open(buf)) return found(buf, out, out_len);
        }
    }

    const char *fixed[] = {
        "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib",
        "/Library/NDI 6 SDK for Apple/lib/macOS/libndi.dylib",
        "/usr/local/lib/libndi.dylib",
        "/opt/homebrew/lib/libndi.dylib",
    };
    for (size_t i = 0; i < sizeof fixed / sizeof fixed[0]; i++)
        if (try_open(fixed[i])) return found(fixed[i], out, out_len);

    // Last resort: a libndi bundled inside an installed NDI Tools app.
    const char *patterns[] = {
        "/Applications/NDI*.app/Contents/Frameworks/libndi*.dylib",
        "/Applications/NDI*/*.app/Contents/Frameworks/libndi*.dylib",
    };
    for (size_t p = 0; p < sizeof patterns / sizeof patterns[0]; p++) {
        glob_t g;
        if (glob(patterns[p], 0, NULL, &g) == 0) {
            for (size_t i = 0; i < g.gl_pathc; i++) {
                if (try_open(g.gl_pathv[i])) {
                    found(g.gl_pathv[i], out, out_len);
                    globfree(&g);
                    return 1;
                }
            }
            globfree(&g);
        }
    }
    return 0;
}

const char *ndi_version(void) {
    return (g_ready && g_version) ? g_version() : "";
}

void *ndi_send_create(const char *name, int clock_video) {
    if (!g_ready) return NULL;
    NDIlib_send_create_t c;
    memset(&c, 0, sizeof c);
    c.p_ndi_name = name;
    c.clock_video = clock_video != 0;
    c.clock_audio = false;
    return g_send_create(&c);
}

void ndi_send_destroy(void *instance) {
    if (g_ready && instance) g_send_destroy(instance);
}

static void send_video_ex(void *instance, int width, int height, int stride,
                          const uint8_t *data, int fps_n, int fps_d, uint32_t fourcc, int async) {
    if (!g_ready || !instance || !data || width <= 0 || height <= 0) return;
    NDIlib_video_frame_v2_t f;
    memset(&f, 0, sizeof f);
    f.xres = width;
    f.yres = height;
    f.FourCC = fourcc;
    f.frame_rate_N = fps_n;
    f.frame_rate_D = fps_d;
    f.picture_aspect_ratio = (float)width / (float)height;
    f.frame_format_type = 1;
    f.timecode = NDI_TIMECODE_SYNTHESIZE;
    f.p_data = (uint8_t *)data;
    f.line_stride_in_bytes = stride;
    if (async && g_send_video_async) g_send_video_async(instance, &f);
    else g_send_video(instance, &f);
}

static void send_video(void *instance, int width, int height, int stride,
                       const uint8_t *data, int fps_n, int fps_d, uint32_t fourcc) {
    send_video_ex(instance, width, height, stride, data, fps_n, fps_d, fourcc, 0);
}

int ndi_has_async(void) { return g_ready && g_send_video_async ? 1 : 0; }

void ndi_send_video_bgrx_async(void *instance, int width, int height, int stride,
                               const uint8_t *data, int fps_n, int fps_d) {
    send_video_ex(instance, width, height, stride, data, fps_n, fps_d, NDI_FOURCC('B', 'G', 'R', 'X'), 1);
}

void ndi_send_video_uyvy_async(void *instance, int width, int height, int stride,
                               const uint8_t *data, int fps_n, int fps_d) {
    send_video_ex(instance, width, height, stride, data, fps_n, fps_d, NDI_FOURCC('U', 'Y', 'V', 'Y'), 1);
}

void ndi_send_flush(void *instance) {
    if (g_ready && instance && g_send_video_async) g_send_video_async(instance, NULL);
}

void ndi_send_video_bgrx(void *instance, int width, int height, int stride,
                         const uint8_t *data, int fps_n, int fps_d) {
    send_video(instance, width, height, stride, data, fps_n, fps_d, NDI_FOURCC('B', 'G', 'R', 'X'));
}

void ndi_send_video_uyvy(void *instance, int width, int height, int stride,
                         const uint8_t *data, int fps_n, int fps_d) {
    send_video(instance, width, height, stride, data, fps_n, fps_d, NDI_FOURCC('U', 'Y', 'V', 'Y'));
}

void ndi_send_audio_planar(void *instance, int sample_rate, int channels,
                           int samples, const float *data,
                           int channel_stride_bytes) {
    if (!g_ready || !instance || !data || samples <= 0 || channels <= 0) return;
    NDIlib_audio_frame_v2_t a;
    memset(&a, 0, sizeof a);
    a.sample_rate = sample_rate;
    a.no_channels = channels;
    a.no_samples = samples;
    a.timecode = NDI_TIMECODE_SYNTHESIZE;
    a.p_data = (float *)data;
    a.channel_stride_in_bytes = channel_stride_bytes;
    g_send_audio(instance, &a);
}

int ndi_send_connections(void *instance) {
    return (g_ready && instance) ? g_send_conns(instance, 0) : 0;
}

int ndi_send_tally(void *instance, int *on_program, int *on_preview) {
    if (on_program) *on_program = 0;
    if (on_preview) *on_preview = 0;
    if (!g_ready || !instance || !g_send_tally) return 0;
    NDIlib_tally_t t;
    memset(&t, 0, sizeof t);
    g_send_tally(instance, &t, 0);
    if (on_program) *on_program = t.on_program ? 1 : 0;
    if (on_preview) *on_preview = t.on_preview ? 1 : 0;
    return 1;
}

const char *ndi_send_source_name(void *instance) {
    if (!g_ready || !instance || !g_send_srcname) return "";
    const NDIlib_source_t *s = g_send_srcname(instance);
    return (s && s->p_ndi_name) ? s->p_ndi_name : "";
}

// ---- Receiving ----

void *ndi_find_create(void) {
    if (!g_ready || !g_find_create) return NULL;
    NDIlib_find_create_t f;
    memset(&f, 0, sizeof f);
    f.show_local_sources = true;
    return g_find_create(&f);
}

int ndi_find_sources(void *finder, char *out, int out_len) {
    if (out && out_len > 0) out[0] = 0;
    if (!g_ready || !finder || !g_find_sources || !out || out_len <= 0) return 0;
    uint32_t n = 0;
    const NDIlib_source_t *s = g_find_sources(finder, &n);
    int written = 0, count = 0;
    for (uint32_t i = 0; s && i < n; i++) {
        if (!s[i].p_ndi_name) continue;
        int r = snprintf(out + written, (size_t)(out_len - written), "%s%s", count ? "\n" : "", s[i].p_ndi_name);
        if (r < 0 || written + r >= out_len) break;
        written += r;
        count++;
    }
    return count;
}

void ndi_find_destroy(void *finder) {
    if (g_ready && finder && g_find_destroy) g_find_destroy(finder);
}

void *ndi_recv_create(const char *source_name) {
    if (!g_ready || !g_recv_create || !source_name) return NULL;
    NDIlib_recv_create_v3_t r;
    memset(&r, 0, sizeof r);
    r.source_to_connect_to.p_ndi_name = source_name;
    r.color_format = 0;      // BGRX_BGRA
    r.bandwidth = 100;       // highest
    r.allow_video_fields = false;
    r.p_ndi_recv_name = "NDI Capture Canvas";
    return g_recv_create(&r);
}

int ndi_recv_video(void *recv, int timeout_ms, int *width, int *height, int *stride,
                   const uint8_t **data, void **frame_handle) {
    if (frame_handle) *frame_handle = NULL;
    if (!g_ready || !recv || !g_recv_capture || !g_recv_free_video) return 0;
    NDIlib_video_frame_v2_t *f = (NDIlib_video_frame_v2_t *)calloc(1, sizeof *f);
    if (!f) return 0;
    int t = g_recv_capture(recv, f, NULL, NULL, (uint32_t)(timeout_ms < 0 ? 0 : timeout_ms));
    if (t != 1 || !f->p_data) {        // 1 = video
        free(f);
        return t == 4 ? -1 : 0;         // 4 = error
    }
    if (width) *width = f->xres;
    if (height) *height = f->yres;
    if (stride) *stride = f->line_stride_in_bytes;
    if (data) *data = f->p_data;
    if (frame_handle) *frame_handle = f;
    return 1;
}

void ndi_recv_free(void *recv, void *frame_handle) {
    if (!frame_handle) return;
    if (g_ready && recv && g_recv_free_video) g_recv_free_video(recv, (NDIlib_video_frame_v2_t *)frame_handle);
    free(frame_handle);
}

void ndi_recv_destroy(void *recv) {
    if (g_ready && recv && g_recv_destroy) g_recv_destroy(recv);
}
