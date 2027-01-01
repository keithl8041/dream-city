// What sticks out of walls and stands on roofs, for blocks near enough to see it. Nothing is stored: each mote picks a
// wall or roof, works out which balcony, pipe or solar panel it landed on, and finds its place on that.
#include "splat.hlsli"
static const float NEAR = 450, FAR = 850;       // fades out between these; mirrored in renderer.cpp

struct Elem { float3 c, h; };       // a box in wall space: metres along, up and out
Elem elem(float3 c, float3 h) { Elem e; e.c = c; e.h = h; return e; }
// A point on it. Edges catch the light, so they get a good share. n = facing (along, up, out).
float3 onElem(Elem e, float3 r, float3 r2, out float3 n, out float glint) {
    float3 s = r2 < 0.5 ? -1 : 1, q; if (r2.z > 0.25) s.z = 1;
    glint = r.x < 0.45;
    if (glint > 0) {
        float u = r.x / 0.45 * (e.h.x + e.h.y + e.h.z); q = s; n = float3(0, 0, 1);
        if (u < e.h.x) q.x = r.y * 2 - 1; else if (u < e.h.x + e.h.y) q.y = r.y * 2 - 1; else q.z = r.y * 2 - 1;
    } else {
        float3 a = float3(e.h.y * e.h.z, e.h.x * e.h.z, e.h.x * e.h.y); float u = (r.x - 0.45) / 0.55 * (a.x + a.y + a.z);
        q = float3(r.y, r.z, frac(r2.x * 2)) * 2 - 1;
        if (u < a.x) { q = float3(s.x, q.x, q.y); n = float3(s.x, 0, 0); } else if (u < a.x + a.y) { q = float3(q.x, s.y, q.y); n = float3(0, s.y, 0); } else { q.z = 1; n = float3(0, 0, 1); }
    }
    return e.c + q * e.h;
}

[numthreads(128, 1, 1)]
void main(uint3 gid : SV_GroupID, uint gi : SV_GroupIndex) {
    Mote m = begin(gid.x, gi, 0x4004u);
    int2 cell = m.cell; float3 a = m.a, b = m.b, g = m.g, ball = m.ball, e1 = m.e1;
    bool roof = a.x > 0.70; uint pk = pickPart(m.first, a.y, roof ? 3 : 2);
    PartRec R = parts[m.first + pk]; Part P = unpackPart(R); uint flags = R.f.x; float2 totals = asfloat(R.f.zw);
    if (totals[roof ? 1 : 0] <= 0) return;
    float3 p = 0, col = 0, r = h3(uint3(m.id, asuint(cell.x), asuint(cell.y) ^ 0x5555u)); float size = 0, energy;
    float3 steel = lerp(pal[P_MISTHIGH].rgb, paletteEdge(P.rnd.y * 0.7), 0.6), warm = lerp(pal[P_WARM].rgb, pal[P_COOL].rgb, smoothstep(0.35, 0.65, P.rnd.y) * 0.85);
    if (!roof) {
        // ---- walls ----
        uint face = (b.y * (P.h.x + P.h.z) < P.h.x ? 0 : 2) + (b.z < 0.5 ? 1 : 0), wall = wallOf(flags);
        float len = P.round > 0.5 ? TAU * P.h.x : 2 * (face < 2 ? P.h.x : P.h.z), H = 2 * P.h.y; if (P.round > 0.5) face = 0;
        energy = totals.x / 1100;
        float2 cnt = bays(P, len, H), c = float2(len, H) / cnt, uv = float2(a.z, b.x), w = min(floor(uv * cnt), cnt - 1);
        uint3 k = detailKey(cell, pk, face);
        float3 hc = h3(k + uint3(0, 0, (uint)w.x)), hw = h3(k + uint3(0, 0, 777u + (uint)w.x + (uint)w.y * 97u)), hf = h3(k + uint3(0, 9, 0));
        Elem E = elem(0, 0); float gain = 1; float3 tone = steel; float mx = (w.x + 0.5) * c.x, fy = w.y * c.y;
        if (e1.z > 0.86) {                              // on any wall: air conditioners, vents, junction boxes, service lamps
            float2 gs = float2(5.3, 4.1), gc = min(floor(uv * float2(len, H) / gs), floor(float2(len, H) / gs) - 1); float3 hg = h3(k + uint3(3, 0, (uint)gc.x + (uint)gc.y * 61u)), hh = h3(k + uint3(4, 0, (uint)gc.x + (uint)gc.y * 61u));
            E = elem(float3((gc + 0.2 + 0.6 * hg.yz) * gs, 0.35), float3(0.3 + 0.5 * hh.x, 0.25 + 0.3 * hh.y, 0.35)); E.c.y = max(1, round(E.c.y / c.y)) * c.y; gain = (hg.x < 0.4) * 1.2;
            if (r.z > 0.9) { E.h = 0.07; E.c.z = 0.8; tone = hh.z < 0.35 ? pal[P_TAIL].rgb : hh.z < 0.7 ? pal[P_WARM].rgb : float3(0.2, 1, 0.5); gain *= 7 * saturate(0.7 + 0.5 * osc(0.5, hh.x * 60)); }
        } else if (wall == W_MULLION) { E = elem(float3(w.x * c.x, H * 0.5, 0.15), float3(0.07, H * 0.5, 0.15)); gain = 0.8; E.c.y = uv.y * H; E.h.y = c.y * 0.5; }
        else if (wall == W_BALCONY) {                   // slab, glass front with a rail, and somebody's lamp or plants
            bool on = hc.x > 0.25; gain = on * 1.3;
            if (r.z < 0.5) E = elem(float3(mx, fy, 0.8), float3(c.x * 0.44, 0.1, 0.8));
            else if (r.z < 0.85) { E = elem(float3(mx, fy + 1.1, 1.58), float3(c.x * 0.44, 0.04, 0.04)); gain *= 0.8; }
            else if (hw.x < 0.3) { E = elem(float3(mx + (hw.y - 0.5) * c.x * 0.6, fy + 0.5, 1.1), 0.35); tone = garden(hw.z); }
            else if (hw.x > 0.8) { E = elem(float3(mx, fy + 2.4, 0.3), 0.12); tone = warm * 5; }
            else { E = elem(float3(mx, fy + 0.6, 1.58), float3(c.x * 0.44, 0.5, 0.01)); gain *= 0.35; }
        } else if (wall == W_FIN) { float every = hf.x < 0.5 ? 1 : 2, i = floor(w.x / every) * every; E = elem(float3(i * c.x, uv.y * H, 0.45 + 0.35 * hf.y), float3(0.09, c.y * 0.5, 0.45 + 0.35 * hf.y)); gain = 1.1; }
        else if (wall == W_LEDGE) { E = elem(float3(uv.x * len, fy, 0.35), float3(c.x * 0.5, hf.x < 0.5 ? 0.12 : 0.5, 0.35)); if (hf.y > 0.6 && ((uint)w.y & 7) == 7) { E.h = float3(c.x * 0.5, 0.6, 1.0); E.c.z = 1.0; tone = steel * 1.6; } }
        else if (wall == W_PIPE) {                      // risers with clamps, and a few cross runs
            float i = floor(uv.x * len / 2.1), on = h3(k + uint3(5, 0, (uint)i)).x, rr = 0.14 + 0.22 * h3(k + uint3(6, 0, (uint)i)).y;
            if (r.z < 0.72) { E = elem(float3((i + 0.5) * 2.1, uv.y * H, 0.5), float3(rr, c.y * 0.5, rr)); gain = (on < 0.45) * 1.7; if (abs(frac(uv.y * H / 4) - 0.5) < 0.05) { E.h.xz *= 1.6; gain *= 1.8; } }
            else { float y = (floor(uv.y * H / 9) + 0.5) * 9; E = elem(float3(uv.x * len, y, 0.8), float3(1, rr, rr)); gain = (h3(k + uint3(8, 0, (uint)(y))).x < 0.5) * 1.2; }
            tone = lerp(steel, pal[P_WARM].rgb, 0.25 * hf.x);
        } else if (wall == W_STAIR) {                   // zig-zag stairs up one strip, ledges elsewhere
            float x0 = (0.25 + 0.5 * hf.x) * len, up = frac(uv.y * cnt.y); bool strip = len > 9 && face == (uint)(P.rnd.x * 3.99) && r.z < 0.8;
            if (strip) {
                float dirn = ((uint)w.y & 1) ? 1 : -1, x = x0 + dirn * (up - 0.5) * 4.4; gain = 8 / len * 2.2; float sel = frac(r.z * 7);
                if (sel < 0.5) { float st = floor(up * 9) / 9; E = elem(float3(x0 + dirn * (st - 0.45) * 4.4, fy + st * c.y, 0.9), float3(0.25, 0.04, 0.5)); }
                else if (sel < 0.75) { E = elem(float3(x, fy + up * c.y + 1, e1.y < 0.5 ? 1.4 : 0.4), 0.05); }
                else if (sel < 0.93) E = elem(float3(x0 + dirn * 2.9, fy + c.y, 0.9), float3(0.7, 0.06, 0.6));
                else { E = elem(float3(x0 + dirn * 2.9, fy + c.y + 2.2, 0.2), 0.12); tone = pal[P_WARM].rgb * 5; }
            } else { E = elem(float3(uv.x * len, fy, 0.15), float3(c.x * 0.5, 0.1, 0.15)); gain = 0.7; }
        } else if (wall == W_BAY) {                     // pods clipped to the wall, every other one
            bool on = (((uint)w.x + (uint)w.y) & 1) && hw.x < 0.8; E = elem(float3(mx, fy + c.y * 0.5, 0.6 + 0.5 * hc.y), float3(c.x * 0.42, c.y * 0.40, 0.6 + 0.5 * hc.y)); gain = on * 1.5;
            if (r.z > 0.72) { E.c.z = 2 * E.h.z + 0.02; E.h = float3(c.x * 0.26, c.y * 0.2, 0.01); tone = warm * (hw.y < 0.45 ? 3.5 : 0.2); }
        } else if (wall == W_LOUVRE) { float s = (floor(uv.y * cnt.y * 3) + 0.5) * c.y / 3; E = elem(float3(mx, s, 0.4), float3(c.x * 0.46, 0.05, 0.3)); gain = hc.x < 0.55 ? 1.2 : 0.15; }
        else if (wall == W_CRATE) { float dp = 0.5 + 0.4 * hf.x; if (r.z < 0.5) E = elem(float3(w.x * c.x, uv.y * H, dp), float3(0.1, c.y * 0.5, dp)); else E = elem(float3(uv.x * len, fy, dp), float3(c.x * 0.5, 0.1, dp)); gain = 1.3; }
        else if (wall == W_CORE) {                      // a service shaft standing proud, ribbed, with a riser each side
            float x0 = len * (0.3 + 0.4 * hf.x), hwid = min(3.2, len * 0.16);
            if (r.z < 0.35) { E = elem(float3(x0, H * 0.5, 1.1), float3(hwid, H * 0.5, 1.1)); gain = 0.9; } else if (r.z < 0.6) { E = elem(float3(x0, fy, 1.15), float3(hwid + 0.15, 0.18, 1.25)); gain = 0.8; }
            else if (r.z < 0.7) { E = elem(float3(x0, uv.y * H, 2.25), float3(0.25, 0.8, 0.03)); tone = warm * 2.5; gain = 0.9; }
            else { E = elem(float3(w.x * c.x, uv.y * H, 0.12), float3(0.06, c.y * 0.5, 0.12)); gain = 0.8; }
        } else if (wall == W_PLATE) {
            float2 gs = float2(3.1, 2.3) * (1 + hf.x), gc = floor(uv * float2(len, H) / gs); float3 hg = h3(k + uint3(9, 0, (uint)gc.x + (uint)gc.y * 61u)); float big = hg.x < 0.3 ? 0.35 : 0.1;
            E = elem(float3((gc + 0.5) * gs, big), float3(gs * 0.46, big)); gain = 0.5 + 0.9 * hg.y; if (hg.z > 0.93) tone = accent(hg.y) * 1.6;
        } else gain = 0;
        float3 n; float glint; float3 q = onElem(E, float3(frac(r.x * 3), e1.xy), float3(frac(r.y * 5), frac(r.x * 11), frac(r.y * 17)), n, glint);
        if (gain <= 0 || q.y < -0.5 || q.y > H + 1.2) return;
        float3 nrm; p = skin(P, clamp(q.x / len, -0.05, 1.05) * 2 - 1, q.y / H * 2 - 1, face, nrm);
        float3 across = P.round > 0.5 ? float3(-nrm.z, 0, nrm.x) : face < 2 ? P.ax : P.az, N = normalize(across * n.x + float3(0, n.y, 0) + nrm * n.z);
        p += nrm * q.z;
        float shade = 0.35 + 0.65 * saturate(dot(N, float3(-0.62, 0.45, 0.64)) * 0.5 + 0.5);
        if (dot(nrm, cellToView(cell, p)) > 0) return;  // the far side of the building
        col = tone * gain * (glint > 0 ? 1.15 : 0.5 * shade) * 0.8;
        if (r.z <= 0.72) col *= 1 - (glint < 1 ? 0.95 : 0.6) * closeUp(length(cellToView(cell, p)));       // near ones are solid (relief.hlsl)
        if (n.y < 0) col += warm * gain * 0.10;         // undersides catch the light of the windows below
    } else {
        // ---- roofs ---- x, z in metres from the middle, y above the roof
        uint type = roofOf(flags); float2 hs = P.h.xz * P.taper * (P.round > 0.5 ? 0.7 : 0.94); float S = min(hs.x, hs.y); energy = totals.y / 800;
        float3 h = h3(uint3(asuint(cell.x), asuint(cell.y), seed + 6000u + pk)), q = 0; float2 f = (float2(a.z, b.x) * 2 - 1) * hs; float an = b.y * TAU, gain = 1, sel = b.z; float3 tone = steel;
        if (S < 3.5) type = R_FANS;
        if (e1.z > 0.88) {                              // parapet and rail round every roof
            float2 s = float2(r.x < 0.5 ? -1 : 1, r.y < 0.5 ? -1 : 1) * hs; q = float3(r.z * (hs.x + hs.y) < hs.x ? float2(f.x, s.y) : float2(s.x, f.y), 0).xzy; q.y = e1.x < 0.5 ? 0.3 : 1.1; gain = 0.8;
            if (P.round > 0.5) { float R0 = P.h.x * P.taper * 0.98; q.xz = R0 * float2(cos(an), sin(an)); }
        } else if (type == R_HELIPAD) {
            float R0 = min(S * 0.8, 9);
            if (sel < 0.3) { q = float3(cos(an) * R0, 0.9, sin(an) * R0); gain = 0.9; }
            else if (sel < 0.45) { float j = floor(r.x * 12) / 12 * TAU; q = float3(cos(j) * R0, 1.1, sin(j) * R0) + ball * 0.12; tone = lerp(pal[P_TAIL].rgb, float3(0.2, 1, 0.5), 0.5 + 0.5 * osc(0.7, j)); gain = 1.8; }
            else if (sel < 0.6) { float2 l = r.x < 0.4 ? float2(-0.28, r.y * 2 - 1) : r.x < 0.8 ? float2(0.28, r.y * 2 - 1) : float2((r.y * 2 - 1) * 0.28, 0); l.y *= r.x < 0.8 ? 0.42 : 1; q = float3(l.x * R0 + ball.x * 0.15, 0.9, l.y * R0 + ball.y * 0.15); tone = pal[P_HEAD].rgb; gain = 0.9; }
            else if (sel < 0.75) { float rr = R0 * sqrt(r.x); q = float3(cos(an) * rr, 0.85, sin(an) * rr); gain = 0.25; }
            else {                                      // a craft drops in, waits, and leaves
                float t = frac(scroll(1.0 / 75) + h.x), away = t < 0.25 ? 1 - smoothstep(0, 0.25, t) : t < 0.6 ? 0 : smoothstep(0.6, 0.88, t); float hd = h.y * TAU; float3 d = float3(cos(hd), 0, sin(hd));
                q = d * 120 * away * away * (t < 0.5 ? -1 : 1) + float3(0, 2 + 55 * away, 0); gain = 9 * (1 - smoothstep(0.8, 1, away)) * giveWay(float3(P.c.x + q.x, P.c.y + P.h.y + q.y, P.c.z + q.z));
                float3 at = q; tone = vehicle(h.z < 0.4 ? V_PATROL : V_VAN, h.y, e1, ball * 0.6, d, cellToView(cell, P.c + q), 0, q); q = at + (q - at) * 1.3;
            }
        } else if (type == R_FANS) {                    // turning fans in their housings
            float2 n = max(1, floor(hs * 2 / 5)), i = min(floor((f / hs * 0.5 + 0.5) * n), n - 1), c = ((i + 0.5) / n * 2 - 1) * hs; float rr = min(1.8, S * 0.6);
            float3 hh = h3(uint3((uint)i.x + 9u * (uint)i.y, asuint(cell.x), asuint(cell.y) + pk)); gain = hh.x < 0.65;
            if (sel < 0.4) q = float3(c.x + rr * cos(an), e1.x < 0.5 ? 0.2 : 1.3, c.y + rr * sin(an));
            else if (sel < 0.8) { float j = floor(r.x * 5) / 5 * TAU + TAU * scroll(hh.y < 0.5 ? 0.35 : -0.22) + hh.z * 6; float t = rr * 0.92 * r.y; q = float3(c.x + t * cos(j) - 0.22 * ball.x * sin(j), 1.1, c.y + t * sin(j) + 0.22 * ball.x * cos(j)); gain *= 0.9; }
            else { q = float3(c.x + (r.x * 2 - 1) * rr * 1.1, 1.3 * r.z, c.y + (e1.y < 0.5 ? -1 : 1) * rr * 1.1); gain *= 0.4; }
        } else if (type == R_DISH) {                    // a dish searching the sky
            float R0 = min(S * 0.55, 6), az = h.x * TAU + 1.4 * osc(0.05, h.y * 40), el = 0.7 + 0.2 * osc(0.037, h.z * 40); float3 d = float3(cos(az) * cos(el), sin(el), sin(az) * cos(el)), u = normalize(cross(d, float3(0, 1, 0))), v = cross(u, d), o = float3(0, R0 * 0.9 + 1, 0);
            float t = sel < 0.35 ? 1 : sqrt(r.x); if (sel > 0.35 && sel < 0.6) { if (r.y < 0.5) t = ceil(t * 4) / 4; else an = floor(an * 2) / 2; }
            if (sel < 0.8) { q = o + R0 * (t * (u * cos(an) + v * sin(an)) + d * 0.35 * t * t); gain = sel < 0.35 ? 1.1 : sel < 0.6 ? 0.7 : 0.35; }
            else if (sel < 0.9) { q = o + d * R0 * 0.8 * r.x + 0.1 * ball; if (r.x > 0.93) { tone = pal[P_TAIL].rgb; gain = 9; } }
            else { float j = floor(r.x * 3) / 3 * TAU; q = lerp(float3(R0 * 0.5 * cos(j), 0, R0 * 0.5 * sin(j)), o, r.y); }
        } else if (type == R_POOL) {                    // lit water, loungers, lamps
            float2 pl = hs * float2(0.55, 0.4); bool rim = (flags & F_RIM) != 0; if (rim) pl = float2(hs.x * 0.6, hs.y * 0.09); float2 c = rim ? float2(0, hs.y * 0.86) : 0; float2 u = float2(a.z, b.x) * 2 - 1;
            if (sel < 0.6) { q = float3(c.x + u.x * pl.x, 0.4, c.y + u.y * pl.y); float wv = sin(q.x * 2.1 + 3 * osc(0.11, 0) + sin(q.z * 1.7 + 2 * osc(0.17, 1))) ; tone = lerp(float3(0.05, 0.6, 0.8), pal[P_COOL].rgb, 0.3) * (0.5 + 0.9 * wv * wv); gain = 0.9; }
            else if (sel < 0.78) { float2 s = float2(r.x < 0.5 ? -1 : 1, r.y < 0.5 ? -1 : 1); q = float3(c + pl * (r.z < 0.5 ? float2(u.x, s.y) : float2(s.x, u.y)), 0.5).xzy; tone = pal[P_HEAD].rgb; gain = 0.7; }
            else if (sel < 0.93) { float i = (floor(r.x * 7) + 0.5) / 7 * 2 - 1; q = float3(c.x + i * pl.x + ball.x * 0.35, 0.6 + 0.3 * (r.y > 0.7), c.y + (pl.y + 1.6) * (e1.x < 0.5 && !rim ? -1 : 1) * (rim ? -1 : 1) + ball.y * 0.9); tone = warm; gain = 0.6; }
            else { float2 s = float2(r.x < 0.5 ? -1 : 1, r.y < 0.5 ? -1 : 1); q = float3(c + s * (pl + 0.8), 2.4).xzy + ball * 0.15; tone = pal[P_WARM].rgb; gain = 3; }
        } else if (type == R_SOLAR) {                   // tilted rows
            float rows = max(1, floor(hs.y * 2 / 3.2)), i = min(floor(b.x * rows), rows - 1), t = r.x, x = f.x * 0.92; float z = ((i + 0.5) / rows * 2 - 1) * hs.y; if (sel < 0.35) { if (r.y < 0.5) t = round(t); else x = round(x / 1.6) * 1.6; } 
            q = float3(x, 0.5 + 1.3 * t, z + (t - 0.5) * 2); tone = lerp(float3(0.12, 0.25, 0.9), pal[P_COOL].rgb, 0.4); gain = sel < 0.35 ? 1.1 : 0.35 + 1.4 * pow(saturate(1 - abs(frac(x / 30 + z / 40 - scroll(0.03)) - 0.5) * 12), 2);
        } else if (type == R_TANK) {
            float i = r.x < 0.5 ? -1 : 1, R0 = min(S * 0.3, 2.6); float2 c = float2(i * hs.x * 0.4, -i * hs.y * 0.3); float hb = sel < 0.35 ? (e1.x < 0.5 ? 3 : 7) : 3 + 4 * r.y;
            if (sel < 0.7) { q = float3(c.x + R0 * cos(an), hb, c.y + R0 * sin(an)); gain = sel < 0.35 ? 1 : 0.5 * (0.3 + (frac(an / TAU * 14) < 0.3)); tone = lerp(steel, pal[P_WARM].rgb, 0.3); }
            else if (sel < 0.85) { float t = r.y; q = float3(c.x + R0 * t * cos(an), 7 + 1.6 * (1 - t), c.y + R0 * t * sin(an)); gain = 0.5; }
            else { float j = (floor(r.y * 4) + 0.5) * 1.5707963; q = float3(c.x + R0 * 0.85 * cos(j), 3 * r.z, c.y + R0 * 0.85 * sin(j)); gain = 0.8; }
        } else if (type == R_BAR) {                     // strings of bulbs over tables, and the people at them
            float lines = 5, i = floor(r.x * lines), t = a.z; float x = (t * 2 - 1) * hs.x * 0.85, z = ((i + 0.5) / lines * 2 - 1) * hs.y * 0.85;
            if (sel < 0.5) { float tb = (floor(t * 12) + 0.5) / 12; q = float3((tb * 2 - 1) * hs.x * 0.85, 4.2 - 4.8 * tb * (1 - tb), z) + ball * 0.1; tone = lerp(pal[P_WARM].rgb, accent(h.y), (frac(tb * 6) < 0.5) * 0.5); gain = 2.4; }
            else if (sel < 0.6) { q = float3(x, 4.2 - 4.8 * t * (1 - t), z); gain = 0.3; }
            else if (sel < 0.9) { float3 hh = h3(uint3((uint)(r.y * 26), asuint(cell.x) + pk, asuint(cell.y))); float2 c = (hh.xy * 2 - 1) * hs * 0.8 + 0.5 * float2(osc(0.05, hh.z * 60), osc(0.04, hh.x * 60)); q = float3(c.x + ball.x * 0.2, 1.7 * e1.x, c.y + ball.y * 0.2); tone = lerp(warm, accent(hh.z), 0.5); gain = 0.7; }
            else { q = float3((e1.x < 0.5 ? -1 : 1) * hs.x * 0.9, 2.6 * r.z, f.y * 0.35); tone = accent(h.y); gain = 1.6; }
        } else {                                        // R_GARDEN: trees, hedges, lit paths
            float3 tr = h3(uint3((uint)(r.x * 14), asuint(cell.x) + pk * 7u, asuint(cell.y))); bool rim = (flags & F_RIM) != 0; float2 c = (tr.xy * 2 - 1) * hs * 0.85; if (rim) c = tr.z < 0.5 ? float2(c.x, (tr.y < 0.5 ? -1 : 1) * hs.y * 0.92) : float2((tr.x < 0.5 ? -1 : 1) * hs.x * 0.92, c.y);
            float cr = rim ? 0.9 : 1.1 + 1.4 * tr.z; float3 o = normalize(ball + 1e-4);
            if (sel < 0.62) { q = float3(c.x, 1.5 + cr, c.y) + o * cr * (0.75 + 0.25 * r.y); tone = garden(0.3 + 0.7 * saturate(o.y * 0.5 + 0.5)); gain = 1.0; }
            else if (sel < 0.7) { q = float3(c.x, 1.7 * r.y, c.y); gain = 0.4; }
            else if (sel < 0.9) { q = float3(f.x, 0.3, f.y); tone = garden(r.z); gain = 0.25; }
            else { q = float3(c.x + cr, 0.5, c.y + cr) + ball * 0.12; tone = pal[P_WARM].rgb; gain = 3; }
        }
        p = float3(P.c.x, P.c.y + P.h.y + q.y, P.c.z) + P.ax * q.x + P.az * q.z; col = tone * gain * 0.55;
    }
    float dist = length(cellToView(cell, p));           // from afar it is only a hint, so the windows and dark gaps still carry the view
    col *= energy * R.e.w * (1 - smoothstep(NEAR, FAR, dist)) * lerp(1, roof ? 0.45 : 0.22, smoothstep(120, 380, dist));
    splat(m, p, col, size, condense());
}
