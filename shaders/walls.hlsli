// What walls look like. Shared by the motes (structure.hlsl) and the per-pixel close-ups (wall.hlsl).
#include "common.hlsli"
float3 accent(float h) { return h < 0.4 ? pal[P_EDGE].rgb : h < 0.7 ? pal[P_COOL].rgb : h < 0.88 ? pal[P_TAIL].rgb : pal[P_EDGE].brg; }
float3 paletteEdge(float t) { return lerp(pal[P_EDGE].rgb, pal[P_COOL].rgb, t); }
float3 garden(float h) { return lerp(pal[P_COOL].rgb * 0.5, float3(0.12, 0.75, 0.28), 0.65) * (0.35 + 0.65 * h); }


// Point on the outside of a part. u, v in -1..1, face 0..3 (ignored on cylinders).
float3 skin(Part P, float u, float v, uint face, out float3 n) {
    if (P.round > 0.5) { float a = u * 3.14159265; n = P.ax * cos(a) + P.az * sin(a); return partPoint(P, float3(cos(a), v, sin(a))); }
    float s = face & 1 ? 1 : -1;
    if (face < 2) { n = P.az * s; return partPoint(P, float3(u, v, s)); }
    n = P.ax * s; return partPoint(P, float3(s, v, u));
}
uint3 detailKey(int2 cell, uint pk, uint face) { return uint3(asuint(cell.x) * 131u + pk * 8u + face, asuint(cell.y), seed + 5000u); }
// One letter of an alphabet nobody can read: a few strokes on a 3x3 lattice. f = 0..1 within its cell, y up.
float glyph(float2 f, uint id) {
    uint b = pcg3(uint3(id % 40u, 77, 5)).x >> 7; float2 q = (f - 0.18) / 0.64 * 2; if (any(q < -0.25) || any(q > 2.25)) return 0;
    float2 n = round(q), c = clamp(floor(q), 0, 1), d = abs(q - n), e = q - c; float on = 0; const float w = 0.17;
    if (d.y < w && (b >> (uint)(n.y * 2 + c.x) & 1)) on = 1;                                             // across
    if (d.x < w && (b >> (uint)(6 + n.x * 2 + c.y) & 1)) on = 1;                                         // up
    if ((b >> (uint)(12 + c.x + 2 * c.y) & 3) == 3 && abs(((uint)(c.x + c.y) & 1 ? 1 - e.y : e.y) - e.x) < w * 1.3) on = 1;      // slanting
    if ((b >> 17 & 1) && length(q - float2(1, 1)) < 0.3) on = 1;
    return on;
}
// Animated signage. Tall ones spell downwards; wide ones change between a word and a picture over a running ticker.
// uv 0..1, asp = width / height. Returns brightness.
float signage(float2 uv, float asp, uint3 k, float h) {
    float ph = (scroll(1.0 / 20) + h) * 2; uint page = (uint)floor(ph) % 2u; float turn = smoothstep(0, 1, saturate(frac(ph) * 5 - uv.y * 1.5));     // pages melt into each other
    if (asp < 0.6) { float n = max(2, round(0.9 / asp)), i = floor(uv.y * n); return 0.05 + glyph(float2(uv.x, frac(uv.y * n)), pcg3(k + uint3(0, 3, (uint)i)).x >> 9) * (0.8 + 0.2 * osc(0.5, i * 1.3 + h * 9)); }
    if (uv.y < 0.20) { float x = uv.x * asp / 0.17 + scroll(1.0 / 12) * 24; return uv.y > 0.175 ? 0.5 : 0.05 + 0.85 * glyph(float2(frac(x), uv.y / 0.17), pcg3(k + uint3(0, 9, (uint)x % 24u)).x >> 9) * (((uint)x % 24u) % 6u != 5u); }
    float2 v = float2(uv.x, (uv.y - 0.22) / 0.78); float w = asp / 0.78, n = max(1, round(w * 1.25)), small = n * 2.5;
    float word = v.y > 0.4 ? glyph(float2(frac(v.x * n), (v.y - 0.42) / 0.5), pcg3(k + uint3(1, 0, (uint)(v.x * n))).x >> 9) : v.y > 0.12 && v.y < 0.32 ? 0.6 * glyph(float2(frac(v.x * small), (v.y - 0.12) / 0.2), pcg3(k + uint3(2, 0, (uint)(v.x * small))).x >> 9) : 0;
    float2 g = float2(v.x * w, v.y) * 9, c = float2(min(g.x, 9 * w - g.x), g.y), f = abs(frac(g) - 0.5);      // a mirrored emblem inside a ring
    float2 o = (v - 0.5) * float2(w, 1) * 2; float ring = abs(length(o) - 0.86) < 0.05, pic = length(o) < 0.74 && max(f.x, f.y) < 0.44 && h3(k + uint3((uint)c.x, (uint)c.y, 31)).x > 0.48;
    return lerp(0.05, 1, page ? lerp(word, max(ring, pic), turn) : lerp(max(ring, pic), word, turn));
}

// A soft-edged box: 1 inside, 0 outside, blurred over b metres.
float softBox(float2 p, float2 h, float b) { float2 q = smoothstep(h + b, h - b, abs(p)); return q.x * q.y; }
// What shows through the frosted, tinted glass of a lit window: glows and vague shapes, never a clear view.
// f = where on the window (0..1 across and up), d = view ray in room axes (across, up, inwards), room = its size in
// metres. Averages about 1. Things further in slide a little as you pass, and are blurrier.
float3 interior(float2 f, float3 d, float3 room, float3 r, float3 r2, float3 light) {
    float2 s = clamp(d.xy / max(d.z, 0.35), -1.5, 1.5), o = f * room.xy, back = o + s * 2.6, mid = o + s * 1.1;
    float2 lamp = (back - float2(room.x * (0.25 + 0.5 * r2.x), room.y * (0.55 + 0.35 * r.z))) / float2(1.6, 1.1);
    float glow = exp(-dot(lamp, lamp)); float3 c = light * (0.16 + 0.16 * f.y + 1.15 * glow);          // one pool of light per room
    c *= 1 - 0.6 * softBox(back - float2(room.x * r2.y, 0.9), float2(0.7, 1.1), 0.7);                // a door or a cupboard
    c *= 1 - 0.7 * softBox(mid - float2(room.x * r2.x, 0.3), float2(0.9, 0.5), 0.4);                 // a desk or a sofa
    if (r2.z < 0.22) c += lerp(pal[P_COOL].rgb, accent(r2.x), 0.4) * (0.8 + 0.15 * osc(0.6, r2.y * 50)) * softBox(back - float2(room.x * (1 - r2.x), 1.7), float2(0.5, 0.3), 0.6);   // a screen somewhere
    if (r.z > 0.72) {                                    // now and then the hint of somebody, off to one side and drifting
        float2 b = mid - float2(room.x * (r.y < 0.5 ? 0.16 : 0.84) + 0.7 * osc(0.05 + 0.03 * r.y, r2.z * 60), 0);
        c *= 1 - 0.75 * max(softBox(b - float2(0, 0.6), float2(0.17, 0.8), 0.28), 1 - smoothstep(0.02, 0.38, length(b - float2(0, 1.62))));
    }
    if (r.x < 0.4) c = lerp(c, light * 0.3, 0.75 * smoothstep(-0.05, 0.05, f.y - 1 + 0.25 + 0.6 * r.y));                // blinds part way down
    return c * (0.6 + 0.5 * r2.y);                      // some glass is darker than the rest
}

// Up close walls are drawn per pixel, further off as motes. Returns 1 near, 0 far.
float closeUp(float away) { return (1 - smoothstep(170, 290, away)) * (1 - swell) * (1 - swell); }

uint3 windowKey(int2 cell, uint pk, uint face) { return uint3(asuint(cell.x) * 131u + pk * 8u + face, asuint(cell.y), seed); }
// How much of its bay a window fills.
float2 windowFill(Part P) { return P.rnd.x > 0.72 ? float2(0.45, 0.9) : P.rnd.x > 0.45 ? float2(0.94, 0.42) : float2(0.6, 0.55); }
float3 windowTint(Part P) { return lerp(pal[P_WARM].rgb, pal[P_COOL].rgb, smoothstep(0.35, 0.65, P.rnd.y) * 0.85); }
// Light from window w (of cnt) at q (0..1 over the whole face), seen along at from the camera.
float3 windowLight(Part P, int2 cell, uint pk, uint face, float2 w, float2 cnt, float2 q, float2 size, float3 nrm, float3 at) {
    uint3 wk = windowKey(cell, pk, face); uint id = (uint)w.x + (uint)w.y * 97u;
    float3 wr = h3(wk + uint3(0, 0, id)), wcol = windowTint(P);
    float colr = h3(wk + uint3(0, 0, 5000u + (uint)w.x)).x, rowr = h3(wk + uint3(0, 0, 9000u + (uint)w.y)).x;
    float style = P.rnd.x, on = wr.x * 0.9;     // scattered windows / lit columns / lit floors
    if (style > 0.72) on = colr * 0.8 + wr.x * 0.22; else if (style > 0.45) on = rowr * 0.8 + wr.x * 0.22;
    float lit = smoothstep(0.56, 0.62, on + 0.10 * P.rnd.z + 0.05 * osc(0.2, wr.y * 60) - (P.win == 2 ? 0.22 : 0));
    if (wr.z > 0.88) wcol = lerp(pal[P_WARM].rgb, pal[P_COOL].rgb, 1 - smoothstep(0.35, 0.65, P.rnd.y));
    float3 seen = wcol; float away = length(at);
    if (P.win == 1 && away < 300 && lit > 0) {
        float3 across = P.round > 0.5 ? float3(-nrm.z, 0, nrm.x) : face < 2 ? P.ax : P.az, up = cross(P.az, P.ax), d = at / away;
        seen = lerp(interior(saturate(q * cnt - w), float3(dot(d, across), dot(d, up), max(-dot(d, nrm), 0.02)), float3(size / cnt, 5), h3(wk + uint3(7, 0, id)), h3(wk + uint3(11, 0, id)), wcol), wcol, smoothstep(170, 300, away));
    }
    return seen * lit * (0.55 + 2.0 * wr.y * wr.y) * 1.9;
}
// The relief of a wall as light and shade, for when it is too far off to draw properly.
float relief(uint wall, float2 bay, float3 h) {
    if (wall == W_FIN || wall == W_CORE || wall == W_PIPE || wall == W_MULLION) return 0.55 + 1.5 * (bay.x < 0.3);
    if (wall == W_LEDGE || wall == W_LOUVRE || wall == W_BALCONY) return 0.55 + 1.5 * (bay.y < 0.3);
    if (wall == W_CRATE || wall == W_BAY) return 0.5 + 1.1 * (min(bay.x, bay.y) < 0.25);
    return wall == W_PLATE ? 0.5 + h.x : 1;
}
// Open bays in a hull, lit from within, with marker lights round each mouth.
float3 hangarLight(Part P, float2 uv, float len, float H) {
    float n = max(1, floor(len / 15)), i = floor(uv.x * n); float2 m = float2(abs(frac(uv.x * n) - 0.5) * len / n, uv.y * H), h = float2(len / n * 0.36, H * 0.74); float e = min(h.x - m.x, min(m.y - H * 0.12, h.y + H * 0.12 - m.y));
    float3 w = lerp(pal[P_WARM].rgb, pal[P_HEAD].rgb, 0.35);
    if (e < 0) return e > -0.35 ? pal[P_COOL].rgb * 1.6 * (frac((m.x + m.y) * 0.5 - scroll(0.5)) < 0.5) : 0.02 * pal[P_EDGE].rgb;
    float up = (m.y - H * 0.12) / (H * 0.74); return w * (0.25 + 1.5 * up * up + 1.1 * exp(-3 * e)) * (1 - 0.7 * softBox(float2(m.x - 1.2, m.y - H * 0.25), float2(2.2, 0.9), 0.3));     // a parked craft as a silhouette
}
float3 paintOf(Part P) { float h = P.rnd.z; return (h < 0.2 ? float3(0.9, 0.25, 0.1) : h < 0.4 ? float3(0.1, 0.4, 0.85) : h < 0.55 ? float3(0.85, 0.6, 0.1) : h < 0.7 ? float3(0.1, 0.6, 0.4) : h < 0.85 ? float3(0.6, 0.62, 0.65) : float3(0.55, 0.12, 0.3)) * (0.6 + 0.6 * P.rnd.x); }
bool screenFace(Part P, uint flags, uint face) { return (flags & F_SCREEN) && face == (P.rnd.z > 0.5 ? 2u : 1u); }
float3 screenLight(Part P, int2 cell, uint pk, float2 su, float asp) {      // su 0..1 over the screen
    return accent(P.rnd.y * 1.3) * signage(su, asp, uint3(asuint(cell.x) * 17u + (pk & 3), asuint(cell.y), seed + 700u), P.rnd.y) * 1.5;
}
