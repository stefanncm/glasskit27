#ifndef LG_ICON_STYLER_H
#define LG_ICON_STYLER_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// Icon styles, as in iOS 26/27 Settings > Home Screen > Customize.
enum {
    LG_DEFAULT = 0,     // original icon + glass edge
    LG_DARK = 1,        // dark glass background, symbol kept
    LG_CLEAR_LIGHT = 2, // white symbol on see-through light glass
    LG_CLEAR_DARK = 3,  // white symbol on see-through dark glass
    LG_TINT_LIGHT = 4,  // tinted symbol on light tinted glass
    LG_TINT_DARK = 5,   // tinted symbol on dark glass
};

typedef struct {
    int style;
    float tint[3];   // RGB 0..1, for the tinted styles
    float rim;       // strength of the glass edge and sheen, 0..1
    float corner;    // corner radius as a fraction of the width (iOS: ~0.225)
} lg_params;

// Restyles the icon in place. px: premultiplied RGBA8, `stride` bytes per row.
void lg_style_icon(uint8_t *px, int w, int h, size_t stride, const lg_params *p);

#ifdef __cplusplus
}
#endif

#endif
