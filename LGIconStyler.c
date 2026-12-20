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

typedef struct { float r, g, b, y; } sample;

static inline float dist(rgb a, float r, float g, float b) {
    float dr = a.r - r, dg = a.g - g, db = a.b - b;
    return sqrtf(dr * dr + dg * dg + db * db);
}

// The most common real colour among the samples: the candidate with the most
// samples close to it. Unlike a per-channel median it never invents a colour
// that appears nowhere in the icon (white background + red symbol must not
// give pink).
static rgb mode_colour(const sample *s, int n) {
    rgb best = { 1, 1, 1 };
    if (n <= 0) return best;
    int cstep = n > 160 ? n / 160 : 1, sstep = n > 600 ? n / 600 : 1, bestCount = -1;
    float bestSum = 1e9f;
    for (int i = 0; i < n; i += cstep) {
        rgb c = { s[i].r, s[i].g, s[i].b };
        int count = 0; float sum = 0;
        for (int j = 0; j < n; j += sstep) {
            float d = dist(c, s[j].r, s[j].g, s[j].b);
            if (d < 0.10f) count++;
            sum += d;
        }
        if (count > bestCount || (count == bestCount && sum < bestSum)) { bestCount = count; bestSum = sum; best = c; }
    }
    return best;
}

// Background of the icon, as a colour at the top and one at the bottom (most
// icon backgrounds are flat or a top-to-bottom gradient). Sampled where icons
// leave a margin even around big symbols: just inside the four corners and 5%
// in from the middle of each side.
// spreadMid: how much the background varies around that fit (photos: a lot).
// spread: allowance for gentle texture when telling symbol from background.
static void estimate_background(const float *r, const float *g, const float *b, const float *a,
                                int w, int h, rgb *top, rgb *bottom, float *spread, float *spreadMid) {
    int cap = 8 * (w + h) + 4096;
    sample *all = malloc(sizeof(sample) * cap);
    int n = 0;
#define ADD(X, Y) do { int xx = (X), yy = (Y); \
        if (xx >= 0 && yy >= 0 && xx < w && yy < h && n < cap) { int i = yy * w + xx; \
            if (a[i] > 0.9f) { all[n].r = r[i]; all[n].g = g[i]; all[n].b = b[i]; all[n].y = (yy + 0.5f) / h; n++; } } } while (0)
    int step = w > 120 ? 2 : 1;
    int y0 = (int)(0.05f * h), y1 = (int)(0.95f * h) - 1, x0 = (int)(0.05f * w), x1 = (int)(0.95f * w) - 1;
    for (int x = (int)(0.22f * w); x < (int)(0.78f * w); x += step) { ADD(x, y0); ADD(x, y1); }
    for (int y = (int)(0.22f * h); y < (int)(0.78f * h); y += step) { ADD(x0, y); ADD(x1, y); }
    // Corner patches, counted twice: the most reliable background.
    int c0 = (int)(0.085f * w), c1 = (int)(0.135f * w);
    for (int k = 0; k < 2; k++)
        for (int dy = c0; dy <= c1; dy += step)
            for (int dx = c0; dx <= c1; dx += step) {
                ADD(dx, dy); ADD(w - 1 - dx, dy); ADD(dx, h - 1 - dy); ADD(w - 1 - dx, h - 1 - dy);
            }
#undef ADD
    *top = *bottom = (rgb){ 1, 1, 1 };
    *spread = *spreadMid = 0;
    if (n == 0) { free(all); return; }

    sample *half = malloc(sizeof(sample) * n);
    int nt = 0, nb = 0;
    for (int i = 0; i < n; i++) if (all[i].y < 0.5f) half[nt++] = all[i];
    *top = nt ? mode_colour(half, nt) : mode_colour(all, n);
    for (int i = 0; i < n; i++) if (all[i].y >= 0.5f) half[nb++] = all[i];
    *bottom = nb ? mode_colour(half, nb) : *top;
    free(half);

    float *d = malloc(sizeof(float) * (size_t)n);
    for (int i = 0; i < n; i++) {
        rgb e = mixc(*top, *bottom, smooth(0.08f, 0.92f, all[i].y));
        d[i] = dist(e, all[i].r, all[i].g, all[i].b);
    }
    // Mid-height check: a real top-to-bottom gradient passes through the blend
    // of top and bottom halfway down. If instead the sides there show one
    // steady third colour, running continuously down both sides (a sky's
    // horizon, a scene), the icon is a picture. A symbol touching the edges
    // (Settings' gear) alternates with background instead, so it doesn't count.
    float midFit = 0;
    {
        int cap2 = n, nm = 0;
        sample *mid = malloc(sizeof(sample) * (size_t)cap2);
        int x0s = (int)(0.05f * w), x1s = (int)(0.95f * w) - 1, step2 = w > 120 ? 2 : 1;
        // Left then right column, top to bottom, so runs can be counted.
        for (int side = 0; side < 2; side++)
            for (int y = (int)(0.30f * h); y < (int)(0.70f * h); y += step2) {
                int i = y * w + (side ? x1s : x0s);
                if (a[i] > 0.9f && nm < cap2) { mid[nm].r = r[i]; mid[nm].g = g[i]; mid[nm].b = b[i]; mid[nm].y = side; nm++; }
            }
        if (nm > 8) {
            rgb m = mode_colour(mid, nm);
            int near = 0, switches = 0, prev = -1;
            for (int i = 0; i < nm; i++) {
                int isNear = dist(m, mid[i].r, mid[i].g, mid[i].b) < 0.12f;
                near += isNear;
                if (i > 0 && mid[i].y != mid[i - 1].y) prev = -1;   // new column
                if (prev >= 0 && isNear != prev) switches++;
                prev = isNear;
            }
            rgb blend = mixc(*top, *bottom, 0.5f);
            int steady = near >= nm * 0.5f && switches <= 4;
            int third = dist(blend, m.r, m.g, m.b) > 0.20f && dist(*top, m.r, m.g, m.b) > 0.15f && dist(*bottom, m.r, m.g, m.b) > 0.15f;
            if (steady && third) midFit = 1;
#ifdef LG_DEBUG
            fprintf(stderr, "  mid %d near %d switches %d third %d\n", nm, near, switches, third);
#endif
        }
        free(mid);
    }
    qsort(d, n, sizeof(float), cmpf);
    *spreadMid = fmaxf(d[n / 2], midFit);
    *spread = d[(int)(n * 0.75f)];
    free(d); free(all);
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
    float spread = 0, spreadMid = 0;
    rgb bgTop, bgBottom;
    estimate_background(R, G, B, A, w, h, &bgTop, &bgBottom, &spread, &spreadMid);
    rgb bg = mixc(bgTop, bgBottom, 0.5f);
    float bgLum = lum(bg), bgSat = sat(bg);
    if (spread > 0.25f) spread = 0.25f;

    // Foreground weight: how much of each pixel is symbol. Solid symbol pixels
    // are 1. A soft edge pixel is a blend of background and symbol colour, so
    // its weight is its distance from the background divided by that of the
    // solid symbol colour next to it. Only neighbours in the same colour
    // direction count, so where two symbol colours meet (Gmail's M) neither
    // becomes see-through. This keeps edges smooth instead of jagged.
    float t0 = 0.10f + spread, t1 = 0.30f + spread, nz = 0.05f + spread * 0.5f;
    float fsum = 0, asum = 0, glyphMaxLum = 0;
    float *D = malloc(sizeof(float) * (size_t)N), *V = malloc(sizeof(float) * 3 * (size_t)N);
    if (!D || !V) { free(D); free(V); free(R); free(G); free(B); free(A); free(F); return; }
    for (int y = 0; y < h; y++) {
        rgb e = mixc(bgTop, bgBottom, smooth(0.08f, 0.92f, (y + 0.5f) / h));
        for (int x = 0; x < w; x++) {
            int i = y * w + x;
            V[3 * i] = R[i] - e.r; V[3 * i + 1] = G[i] - e.g; V[3 * i + 2] = B[i] - e.b;
            D[i] = sqrtf(V[3 * i] * V[3 * i] + V[3 * i + 1] * V[3 * i + 1] + V[3 * i + 2] * V[3 * i + 2]);
        }
    }
    int nb = w >= 120 ? 3 : 2;   // neighbourhood radius
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            int i = y * w + x;
            float d = D[i];
            if (d <= nz) { F[i] = 0; continue; }
            float dm = d, dmin = d;
            for (int yy = y - nb; yy <= y + nb; yy++) {
                if (yy < 0 || yy >= h) continue;
                for (int xx = x - nb; xx <= x + nb; xx++) {
                    if (xx < 0 || xx >= w) continue;
                    int j = yy * w + xx;
                    if (A[j] > 0.5f && D[j] < dmin) dmin = D[j];
                    if (D[j] <= dm || A[j] < 0.5f) continue;
                    float dot = V[3 * i] * V[3 * j] + V[3 * i + 1] * V[3 * j + 1] + V[3 * i + 2] * V[3 * j + 2];
                    if (dot > 0.92f * d * D[j]) dm = D[j];   // same colour direction
                }
            }
            // An edge is where symbol meets background: background must be
            // right next to it. Inside a symbol, where two of its parts meet
            // (a compass face and its ticks), keep the plain weight.
            int edge = dm > t1 && dmin < nz + 0.04f;
            F[i] = edge ? clampf((d - nz) / (dm - nz), 0, 1) : smooth(t0, t1, d);
        }
    }
    free(D); free(V);
    for (int i = 0; i < N; i++) {
        if (A[i] > 0.5f) { fsum += F[i]; asum += 1; }
        if (F[i] > 0.5f) { float l = lum((rgb){ R[i], G[i], B[i] }); if (l > glyphMaxLum) glyphMaxLum = l; }
    }
    // Busy = no clear background: photos, game art, scenes. Either the edges
    // vary a lot, or most of the icon differs from a background that is itself
    // not quite even. (A big symbol on a plain background, like Safari's
    // compass on white, is not busy.)
    int busy = spreadMid > 0.20f || (asum > 0 && fsum / asum > 0.62f && spreadMid > 0.08f);
#ifdef LG_DEBUG
    fprintf(stderr, "top %.2f %.2f %.2f bottom %.2f %.2f %.2f spread %.3f mid %.3f fg %.2f busy %d\n", bgTop.r, bgTop.g, bgTop.b,
            bgBottom.r, bgBottom.g, bgBottom.b, spread, spreadMid, asum > 0 ? fsum / asum : 0, busy);
#endif
    if (busy && style != LG_DEFAULT) {
        for (int i = 0; i < N; i++) {
            float l = lum((rgb){ R[i], G[i], B[i] });
            // A see-through monochrome version of the picture: brighter parts
            // more solid, darker parts let more glass through.
            F[i] = 0.20f + 0.60f * l;
            (void)l;
        }
        glyphMaxLum = 1;   // keep the picture's own light and shade
    }
    if (glyphMaxLum < 0.05f) glyphMaxLum = 1;

    rgb tint = { clampf(p->tint[0], 0, 1), clampf(p->tint[1], 0, 1), clampf(p->tint[2], 0, 1) };
    rgb white = { 1, 1, 1 }, black = { 0, 0, 0 };
    // In Dark style a pale symbol on a saturated background takes the background
    // colour (white phone on green -> green phone on dark).
    rgb accent = mixc(bg, white, 0.12f);
    if (lum(accent) < 0.35f) accent = mixc(accent, white, 0.35f);

    // Dark style: how to recolour the symbol, decided once for the whole icon
    // from its solid part, so every pixel of it (edges included) is treated
    // the same.
    //  1 = pale symbol on a coloured background: it takes the background colour
    //      (white phone on green -> green phone on dark)
    //  2 = black or grey symbol on a light background: it turns light
    //  0 = coloured symbol (red YouTube box, Gmail's M): keeps its colours
    int darkMode = 0;
    {
        float sl = 0, ss = 0, cnt = 0;
        for (int i = 0; i < N; i++) if (F[i] > 0.8f && A[i] > 0.5f) {
            rgb c = { R[i], G[i], B[i] }; sl += lum(c); ss += sat(c); cnt += 1;
        }
        if (cnt > 0) {
            float Lg = sl / cnt, Sg = ss / cnt;
            if (Lg > 0.55f && Sg < 0.18f && bgSat > 0.25f) darkMode = 1;
            else if (Lg < 0.30f && Sg < 0.30f && bgLum > 0.6f) darkMode = 2;
        }
    }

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
                if (busy) { outC = mixc(base, (rgb){ c.r * 0.78f, c.g * 0.78f, c.b * 0.78f }, 0.92f); break; }   // keep photo-like icons, dimmed
                // A symbol's soft edge pixels are part background colour; take that
                // out first, or a ring of the old background stays visible.
                rgb e = mixc(bgTop, bgBottom, smooth(0.08f, 0.92f, fy));
                float k = fmaxf(f, 0.3f);
                rgb pure = { clampf((c.r - e.r * (1 - f)) / k, 0, 1), clampf((c.g - e.g * (1 - f)) / k, 0, 1),
                             clampf((c.b - e.b * (1 - f)) / k, 0, 1) };
                rgb glyph = pure;
                if (darkMode == 1) glyph = mixc(accent, white, 0.25f * (1 - glyphLight));
                else if (darkMode == 2) glyph = (rgb){ 0.92f, 0.92f, 0.93f };
                outC = mixc(base, glyph, f);
                break;
            }
            case LG_CLEAR_LIGHT: case LG_CLEAR_DARK: {
                int dark = style == LG_CLEAR_DARK;
                rgb glass = dark ? (rgb){ 0.06f, 0.06f, 0.08f } : (rgb){ 0.93f, 0.95f, 0.98f };
                float glassA = dark ? 0.42f : 0.30f;
                rgb glyph = busy ? mixc((rgb){ 0.32f, 0.33f, 0.36f }, white, glyphLight)   // monochrome picture
                                 : mixc((rgb){ 0.86f, 0.87f, 0.90f }, white, glyphLight);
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
