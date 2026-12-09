// Tiny C interface to a Syphon server (local GPU video sharing for Resolume, OBS, etc.).
// Implemented in syphon_bridge.m when Syphon is built, or syphon_stub.c otherwise.
#pragma once
#include <CoreVideo/CoreVideo.h>

#ifdef __cplusplus
extern "C" {
#endif

int syphon_available(void);
void *syphon_create(const char *name);
void syphon_publish(void *server, CVPixelBufferRef pixelBuffer, int flipped);
int syphon_has_clients(void *server);
void syphon_destroy(void *server);

#ifdef __cplusplus
}
#endif
