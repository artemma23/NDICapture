// Virtual displays through macOS's own CGVirtualDisplay (the mechanism BetterDisplay, DeskPad and
// Virtual Display Pro use). A display lives while this app runs; it disappears when the app quits.
#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 1 if this macOS offers CGVirtualDisplay.
int vd_supported(void);

/// Creates a display. Returns its CGDirectDisplayID, or 0 on failure.
/// `serial` should be stable per display so macOS remembers its arrangement.
uint32_t vd_create(const char *name, int width, int height, double refreshHz, int hidpi, uint32_t serial);

/// Changes resolution / refresh rate / HiDPI of a display we created. 1 = ok.
int vd_apply(uint32_t displayID, int width, int height, double refreshHz, int hidpi);

/// Puts the display around the others: 0 right, 1 left, 2 top, 3 bottom,
/// 4 top-left, 5 top-right, 6 bottom-left, 7 bottom-right.
int vd_place(uint32_t displayID, int pos);

/// Removes a display we created.
void vd_destroy(uint32_t displayID);

#ifdef __cplusplus
}
#endif
