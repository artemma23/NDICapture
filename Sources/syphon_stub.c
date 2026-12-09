// Used when Syphon could not be built: Syphon output is simply unavailable.
#include "syphon_bridge.h"

int syphon_available(void) { return 0; }
void *syphon_create(const char *name) { (void)name; return 0; }
void syphon_publish(void *server, CVPixelBufferRef pb, int flipped) { (void)server; (void)pb; (void)flipped; }
int syphon_has_clients(void *server) { (void)server; return 0; }
void syphon_destroy(void *server) { (void)server; }
