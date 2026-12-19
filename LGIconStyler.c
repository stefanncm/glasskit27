// LGIconStyler: restyles one app icon in the iOS 26/27 icon styles.
//
// Pure C on a premultiplied RGBA8 buffer (the layout CGBitmapContext uses with
// kCGImageAlphaPremultipliedLast), so the same code runs in SpringBoard and in
// the desktop test harness.
//
// How it works:
//  1. Estimate the icon's background colour from a ring of pixels just inside
//     the icon shape.
//  2. Every pixel gets a "foreground" weight: how far its colour is from that
//     background. For flat icons (most of them) this separates the symbol.
//  3. Rebuild the icon for the chosen style: dark glass, clear glass or tinted,
//     keeping the symbol.
//  4. Add the glass look: a light edge (brighter where light comes from the top
//     left) and a soft sheen at the top.

#include "LGIconStyler.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#ifdef LG_DEBUG
#include <stdio.h>
#endif

typedef struct { float r, g, b; } rgb;

static inline float clampf(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }
static inline float mixf(float a, float b, float t) { return a + (b - a) * t; }
static inline rgb mixc(rgb a, rgb b, float t) { return (rgb){ mixf(a.r, b.r, t), mixf(a.g, b.g, t), mixf(a.b, b.b, t) }; }
static inline float lum(rgb c) { return 0.2126f * c.r + 0.7152f * c.g + 0.0722f * c.b; }
static inline float smooth(float e0, float e1, float x) {
    float t = clampf((x - e0) / (e1 - e0), 0, 1);
    return t * t * (3 - 2 * t);
}
static inline float sat(rgb c) {
    float mx = fmaxf(c.r, fmaxf(c.g, c.b)), mn = fminf(c.r, fminf(c.g, c.b));
    return mx <= 0.0001f ? 0 : (mx - mn) / mx;
}
static int cmpf(const void *a, const void *b) {
    float x = *(const float *)a, y = *(const float *)b;
    return (x > y) - (x < y);
}

// Median colour of a ring of opaque pixels just inside the edges.
static rgb estimate_background(const float *r, const float *g, const float *b, const float *a,
                               int w, int h, float *spread) {
    int cap = 4 * (w + h);
    float *sr = malloc(sizeof(float) * cap), *sg = malloc(sizeof(float) * cap), *sb = malloc(sizeof(float) * cap);
    int n = 0;
    // Close to the edge (5%), where icons leave a margin even around big symbols
    // like Safari's compass. Only the middle of each side: the corners are masked.
    int y0 = (int)(0.05f * h), y1 = (int)(0.95f * h) - 1, x0 = (int)(0.05f * w), x1 = (int)(0.95f * w) - 1;
    for (int x = (int)(0.2f * w); x < (int)(0.8f * w) && n + 2 <= cap; x++) {
        int ys[2] = { y0, y1 };
        for (int k = 0; k < 2; k++) { int i = ys[k] * w + x; if (a[i] > 0.9f) { sr[n] = r[i]; sg[n] = g[i]; sb[n] = b[i]; n++; } }
    }
    for (int y = (int)(0.2f * h); y < (int)(0.8f * h) && n + 2 <= cap; y++) {
        int xs[2] = { x0, x1 };
        for (int k = 0; k < 2; k++) { int i = y * w + xs[k]; if (a[i] > 0.9f) { sr[n] = r[i]; sg[n] = g[i]; sb[n] = b[i]; n++; } }
    }
    rgb bg = { 1, 1, 1 };
    *spread = 0;
    if (n > 0) {
        float *tr = malloc(sizeof(float) * n), *tg = malloc(sizeof(float) * n), *tb = malloc(sizeof(float) * n);
        memcpy(tr, sr, sizeof(float) * n); memcpy(tg, sg, sizeof(float) * n); memcpy(tb, sb, sizeof(float) * n);
        qsort(tr, n, sizeof(float), cmpf); qsort(tg, n, sizeof(float), cmpf); qsort(tb, n, sizeof(float), cmpf);
        bg = (rgb){ tr[n / 2], tg[n / 2], tb[n / 2] };
        // Typical distance of ring pixels from the median: large for gradients.
        float *d = tr;   // reuse
        for (int i = 0; i < n; i++) {
            float dr = sr[i] - bg.r, dg = sg[i] - bg.g, db = sb[i] - bg.b;
            d[i] = sqrtf(dr * dr + dg * dg + db * db);
        }
        qsort(d, n, sizeof(float), cmpf);
        *spread = d[(int)(n * 0.75f)];
        free(tr); free(tg); free(tb);
    }
    free(sr); free(sg); free(sb);
    return bg;
}

// Signed distance to a rounded rectangle centred in the icon (negative inside).
static float rrect_sd(float x, float y, float w, float h, float rad, float *nx, float *ny) {
    float px = x - w * 0.5f, py = y - h * 0.5f;
    float qx = fabsf(px) - (w * 0.5f - rad), qy = fabsf(py) - (h * 0.5f - rad);
    float ox = fmaxf(qx, 0), oy = fmaxf(qy, 0);
    float outside = sqrtf(ox * ox + oy * oy), inside = fminf(fmaxf(qx, qy), 0);
    // Outward normal, for the direction of the light on the edge.
    float gx, gy;
    if (qx > 0 && qy > 0) { float l = outside > 1e-4f ? outside : 1; gx = ox / l; gy = oy / l; }
    else if (qx > qy) { gx = 1; gy = 0; } else { gx = 0; gy = 1; }
    *nx = px < 0 ? -gx : gx; *ny = py < 0 ? -gy : gy;
    return outside + inside - rad;
}

void lg_style_icon(uint8_t *px, int w, int h, size_t stride, const lg_params *p) {
    if (!px || w < 8 || h < 8 || !p) return;
    int N = w * h;
    float *R = malloc(sizeof(float) * N), *G = malloc(sizeof(float) * N), *B = malloc(sizeof(float) * N),
          *A = malloc(sizeof(float) * N), *F = malloc(sizeof(float) * N);
    if (!R || !G || !B || !A || !F) { free(R); free(G); free(B); free(A); free(F); return; }

    for (int y = 0; y < h; y++) {
        uint8_t *row = px + y * stride;
        for (int x = 0; x < w; x++) {
            int i = y * w + x; uint8_t *q = row + 4 * x;
            float a = q[3] / 255.f;
            A[i] = a;
            if (a > 0.002f) { R[i] = q[0] / 255.f / a; G[i] = q[1] / 255.f / a; B[i] = q[2] / 255.f / a; }
            else { R[i] = G[i] = B[i] = 0; }
            R[i] = clampf(R[i], 0, 1); G[i] = clampf(G[i], 0, 1); B[i] = clampf(B[i], 0, 1);
        }
    }

    int style = p->style;
    float spread = 0;
    rgb bg = estimate_background(R, G, B, A, w, h, &spread);
    float bgLum = lum(bg), bgSat = sat(bg);

    // Foreground weight from colour distance to the background.
    float t0 = 0.10f + spread, t1 = 0.30f + spread, fsum = 0, asum = 0, glyphMaxLum = 0;
    for (int i = 0; i < N; i++) {
        float dr = R[i] - bg.r, dg = G[i] - bg.g, db = B[i] - bg.b;
        F[i] = smooth(t0, t1, sqrtf(dr * dr + dg * dg + db * db));
        if (A[i] > 0.5f) { fsum += F[i]; asum += 1; }
        if (F[i] > 0.5f) { float l = lum((rgb){ R[i], G[i], B[i] }); if (l > glyphMaxLum) glyphMaxLum = l; }
    }
    // Busy, photo-like icons have no single background: use brightness instead,
    // so the bright parts become the symbol.
    // Busy = no clear background: the ring varies a lot (photos, scenes) or most
    // of the icon differs from it.
    // A big symbol on a plain background (Safari's compass on white) is not
    // busy: that needs a background that varies too.
    int busy = spread > 0.30f || (asum > 0 && fsum / asum > 0.62f && spread > 0.12f);
#ifdef LG_DEBUG
    fprintf(stderr, "bg %.2f %.2f %.2f spread %.3f fg %.2f\n", bg.r, bg.g, bg.b, spread, asum > 0 ? fsum / asum : 0);
#endif
    if (busy && style != LG_DEFAULT) {
        glyphMaxLum = 0;
        for (int i = 0; i < N; i++) {
            float l = lum((rgb){ R[i], G[i], B[i] });
            F[i] = smooth(0.10f, 0.85f, l);   // mid-tones stay partly visible
            if (l > glyphMaxLum) glyphMaxLum = l;
        }
    }
    if (glyphMaxLum < 0.05f) glyphMaxLum = 1;

    rgb tint = { clampf(p->tint[0], 0, 1), clampf(p->tint[1], 0, 1), clampf(p->tint[2], 0, 1) };
    rgb white = { 1, 1, 1 }, black = { 0, 0, 0 };
    // In Dark style a pale symbol on a saturated background takes the background
    // colour (white phone on green -> green phone on dark).
    rgb accent = mixc(bg, white, 0.12f);
    if (lum(accent) < 0.35f) accent = mixc(accent, white, 0.35f);

    float rad = clampf(p->corner, 0.05f, 0.5f) * w;
    float s = w / 120.f;                       // ~1.5 px edge width at 180 px
    float rim = clampf(p->rim, 0, 1);
    const float Lx = -0.7071f, Ly = -0.7071f;  // light from the top left

    for (int y = 0; y < h; y++) {
        uint8_t *row = px + y * stride;
        float fy = (y + 0.5f) / h;
        for (int x = 0; x < w; x++) {
            int i = y * w + x;
            float a = A[i];
            if (a <= 0.002f) continue;
            rgb c = { R[i], G[i], B[i] };
            float f = F[i];
            float glyphLight = clampf(lum(c) / glyphMaxLum, 0, 1);
            rgb outC = c; float outA = 1;   // unpremultiplied, alpha relative to the icon shape

            switch (style) {
            case LG_DARK: {
                rgb base = mixc((rgb){ 0.205f, 0.205f, 0.22f }, (rgb){ 0.105f, 0.105f, 0.115f }, fy);
                rgb glyph = c;
                if (busy) { outC = mixc(base, (rgb){ c.r * 0.78f, c.g * 0.78f, c.b * 0.78f }, 0.92f); break; }   // keep photo-like icons, dimmed
                if (sat(c) < 0.18f && lum(c) > 0.55f && bgSat > 0.25f) glyph = mixc(accent, white, 0.25f * (1 - glyphLight));
                else if (lum(c) < 0.25f && bgLum > 0.6f) glyph = mixc(white, c, 0.15f);   // dark symbol on light: make it light
                outC = mixc(base, glyph, f);
                break;
            }
            case LG_CLEAR_LIGHT: case LG_CLEAR_DARK: {
                int dark = style == LG_CLEAR_DARK;
                rgb glass = dark ? (rgb){ 0.06f, 0.06f, 0.08f } : (rgb){ 0.93f, 0.95f, 0.98f };
                float glassA = dark ? 0.42f : 0.30f;
                rgb glyph = mixc((rgb){ 0.86f, 0.87f, 0.90f }, white, glyphLight);
                float glyphA = 0.97f;
                float oa = mixf(glassA, glyphA, f);
                // Premultiplied mix, then back to straight colour.
                rgb pm = { glass.r * glassA * (1 - f) + glyph.r * glyphA * f,
                           glass.g * glassA * (1 - f) + glyph.g * glyphA * f,
                           glass.b * glassA * (1 - f) + glyph.b * glyphA * f };
                outC = (rgb){ pm.r / oa, pm.g / oa, pm.b / oa };
                outA = oa;
                break;
            }
            case LG_TINT_DARK: {
                rgb base = mixc(mixc((rgb){ 0.13f, 0.13f, 0.14f }, (rgb){ 0.07f, 0.07f, 0.08f }, fy), tint, 0.10f);
                rgb glyph = mixc(mixc(tint, white, 0.18f), mixc(tint, black, 0.35f), 1 - glyphLight);
                outC = mixc(base, glyph, f);
                break;
            }
            case LG_TINT_LIGHT: {
                rgb base = mixc(mixc(white, tint, 0.16f), mixc(white, tint, 0.30f), fy);
                rgb glyph = mixc(mixc(tint, black, 0.10f), mixc(tint, black, 0.40f), 1 - glyphLight);
                outC = mixc(base, glyph, f);
                break;
            }
            default: break;   // LG_DEFAULT keeps the original colours
            }

            // Glass light: edge highlight and top sheen, added as white over the result.
            float add = 0;
            if (rim > 0) {
                float nx, ny;
                float sd = rrect_sd(x + 0.5f, y + 0.5f, (float)w, (float)h, rad, &nx, &ny);
                float depth = -sd;   // distance inside the edge
                float band = expf(-((depth - 1.1f * s) * (depth - 1.1f * s)) / (2 * (0.75f * s) * (0.75f * s)));
                float lit = fmaxf(nx * Lx + ny * Ly, 0) * 1.0f + fmaxf(-(nx * Lx + ny * Ly), 0) * 0.55f + 0.18f;
                float inner = expf(-depth / (6.f * s)) * 0.10f;   // faint glow just inside the edge
                add += rim * (0.62f * band * lit + inner);
                if (fy < 0.5f) { float t = 1 - fy / 0.5f; add += rim * 0.15f * t * t; }
                if (fy > 0.72f) { float t = (fy - 0.72f) / 0.28f; add += rim * 0.05f * t * t; }
                add = clampf(add, 0, 0.85f);
            }

            // Back to premultiplied, inside the original icon shape (alpha a).
            float fa = outA * a;
            float pr = outC.r * fa, pg = outC.g * fa, pb = outC.b * fa;
            if (add > 0) {
                // White "over" the pixel, limited to the icon shape.
                pr = pr * (1 - add) + add * a; pg = pg * (1 - add) + add * a; pb = pb * (1 - add) + add * a;
                fa = fa + add * (a - fa);
            }
            uint8_t *q = row + 4 * x;
            q[0] = (uint8_t)lroundf(clampf(pr, 0, 1) * 255);
            q[1] = (uint8_t)lroundf(clampf(pg, 0, 1) * 255);
            q[2] = (uint8_t)lroundf(clampf(pb, 0, 1) * 255);
            q[3] = (uint8_t)lroundf(clampf(fa, 0, 1) * 255);
        }
    }
    free(R); free(G); free(B); free(A); free(F);
}
