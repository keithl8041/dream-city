// People and the small machinery of the city, for blocks near enough to see them: crowds, crossings, stalls, trees, parked
// cars, neon blades, glass lifts, window-cleaning rigs, delivery drones, and holograms over the parks.
#include "splat.hlsli"
static const float HALF = 18;       // as in traffic.hlsl

// Walking round a block. s = metres along the kerb, o = metres in from the road edge (negative = on the road).
struct Kerb { float2 p, t, n; float corner; };      // place, direction, outwards, metres to the nearest corner
Kerb kerb(float s, float2 lo, float2 hi, float o) {
    Kerb k; float2 a = lo + o, b = hi - o, d = b - a; s = frac(s / (2 * (d.x + d.y))) * 2 * (d.x + d.y);
    if (s < d.x) { k.p = float2(a.x + s, a.y); k.t = float2(1, 0); k.n = float2(0, -1); k.corner = min(s, d.x - s); return k; } s -= d.x;
    if (s < d.y) { k.p = float2(b.x, a.y + s); k.t = float2(0, 1); k.n = float2(1, 0); k.corner = min(s, d.y - s); return k; } s -= d.y;
    if (s < d.x) { k.p = float2(b.x - s, b.y); k.t = float2(-1, 0); k.n = float2(0, 1); k.corner = min(s, d.x - s); return k; } s -= d.x;
    k.p = float2(a.x, b.y - s); k.t = float2(0, -1); k.n = float2(-1, 0); k.corner = min(s, d.y - s); return k;
}
// One person standing at p. h = who they are, r = randoms. Returns light, moves p onto the figure.
float3 person(inout float3 p, float3 h, float3 r, float3 ball, float2 dir, float walking) {
    float y = r.x, step_ = sin(camPos.w * round((1.7 + 0.3 * h.x) * TWRAP / TAU * TAU) * (TAU / TWRAP) + h.y * 40);
    float3 coat = h.z < 0.35 ? lerp(pal[P_WARM].rgb, 1, 0.3) * 0.55 : h.z < 0.7 ? pal[P_MISTHIGH].rgb * 1.3 : accent(h.y) * 0.7;
    if (h.x < 0.13 && r.z < 0.5) { float an = r.y * TAU, rr = 0.75 * sqrt(r.x); p += float3(rr * cos(an), 2.25 - 0.35 * rr * rr, rr * sin(an)); return accent(frac(h.x * 50)) * (rr > 0.66 ? 2.2 : 0.9); }     // glowing umbrella
    if (y < 0.14) { p += float3(0, 1.62, 0) + ball * 0.13; return float3(1, 0.75, 0.6) * 0.8; }
    if (y < 0.18 && h.x > 0.75) { p += float3(dir.x * 0.3, 1.2, dir.y * 0.3) + ball * 0.06; return pal[P_COOL].rgb * 3; }       // reading something bright
    if (y < 0.62) { float an = r.y * TAU; p += float3(0.24 * cos(an), 0.85 + 0.62 * r.z, 0.2 * sin(an)); return coat * (0.6 + 0.6 * r.z); }
    float leg = r.y < 0.5 ? -1 : 1, sw = leg * step_ * 0.3 * walking * (1 - r.z); p += float3(dir.x * sw - dir.y * 0.1 * leg, 0.85 * r.z, dir.y * sw + dir.x * 0.1 * leg) + ball * 0.05; return coat * 0.35;
}
// Crossing a road of half width h, from the kerb where cars queue to the kerb where they leave. u = seconds into the
// green, stage 1 = second half of a wide road. Returns distance from the first kerb. tools/traffic.py mirrors this.
float crossing(float u, float h, float who, int stage) {
    bool wide = h > 15; float w = wide ? h : 2 * h, v = max(1.45, w / 12.6), from = wide ? 1.5 : h > 10 ? 3.5 : 4.5;
    return clamp((u - from - 0.9 * who) * v, 0, w) + (stage ? h : 0);
}

// ---- holograms ----  q = position, metres from the middle of the base
float3 hologram(int kind, float3 a, float3 b, float3 ball, float ph, out float3 q) {
    float3 cA = pal[P_COOL].rgb, cB = pal[P_EDGE].rgb; float t = scroll(1.0 / 60) * TAU;
    if (kind == 0) {                                    // the world, with a ring of data round it
        float R = 13, th, y; float3 c = cA * 0.5;
        if (a.x < 0.22) { float an = b.x * TAU, rr = lerp(17, 20, a.y); q = float3(rr * cos(an), 3 * cos(an + 1), rr * sin(an)); c = cB * (0.3 + 1.6 * (h3(uint3((uint)(frac(b.x + scroll(1.0 / 40)) * 90), (uint)(a.y * 3), 5)).x > 0.5)); }
        else {
            if (a.x < 0.45) { th = floor(a.y * 12) / 12 * TAU; y = b.x * 2 - 1; } else if (a.x < 0.62) { th = a.y * TAU; y = sin((floor(b.x * 7) - 3) / 3.5 * 1.5707963); }
            else { th = a.y * TAU; y = b.x * 2 - 1; float n = sin(3 * th + 2 * y) + sin(5 * th - 4 * y + 1) + sin(2 * th + 7 * y + 2); c = lerp(cA, pal[P_WARM].rgb, 0.25) * (n > 0.5 ? 1.1 : 0.05); }
            float rr = R * sqrt(saturate(1 - y * y)), sp = th + t; q = float3(rr * cos(sp), R * y, rr * sin(sp));
        }
        q.y += 24; return c;
    }
    if (kind == 1) {                                    // a koi, swimming in a slow circle
        float s = a.y, l = (s - 0.45) * 30, rad = 3.9 * sqrt(saturate(sin(pow(s, 0.62) * 3.14159))) * (1 - 0.35 * s), an = b.x * TAU; float3 c; float2 cs = float2(rad * 0.75 * cos(an), rad * sin(an));
        bool patch_ = sin(s * 17 + ph * 9) + sin(an * 2 + s * 9 + ph * 5) > 0.5; c = patch_ ? float3(1, 0.3, 0.08) : lerp(pal[P_HEAD].rgb, 1, 0.5) * 0.75; c *= 0.45 + 0.9 * (frac(s * 26 + 0.5 * (uint)(b.x * 16)) < 0.3);
        if (a.x < 0.16) { float f = a.z; l = 15 + 8 * f; cs = float2(ball.x * 0.15, (b.y * 2 - 1) * (1 + 5 * f)); c = float3(1, 0.45, 0.2) * (0.35 + 0.8 * (frac(b.y * 9) < 0.3)); s = 1 + 0.3 * f; }        // tail
        else if (a.x < 0.27) { float f = a.z; l = -4 + 5 * f + 2 * b.y; cs = float2((b.z < 0.5 ? -1 : 1) * (2.3 + 5 * f), -1.5 - 1.5 * f); c = float3(1, 0.55, 0.3) * 0.6; s = 0.35; }      // fins
        else if (a.x < 0.34) { float f = a.z; l = -3 + 11 * b.y; cs = float2(0, 3.1 + 2.6 * f * (1 - b.y)); c = float3(1, 0.5, 0.25) * 0.7; s = 0.5; }
        float bendy = (0.4 + 2.4 * s * s) * osc(1.9, -s * 4.5), R = 25, ang = -t + (l * -0.9) / R; float rr = R + cs.x + bendy - 3 * s * s; q = float3(rr * cos(ang), 23 + cs.y + 2 * osc(0.3, 0), rr * sin(ang)); return c;
    }
    float beat = osc(1.1, 0), an = b.x * TAU;           // a jellyfish, pulsing
    if (a.x < 0.5) { float s = a.y, R = (11 + 1.3 * beat) * sin(s * 1.75), y = 10 * cos(s * 1.75) * (1 - 0.1 * beat); q = float3(R * cos(an), 30 + y, R * sin(an)); return lerp(cB, cA, s) * (0.25 + 1.2 * (frac(b.x * 16) < 0.12) + 0.9 * (s > 0.96)); }
    float i = floor(a.y * 14), s = a.z, R = 9.5 * (1 - 0.35 * s) * (i < 10 ? 1 : 0.35), a2 = i / 14 * TAU * 1.4 + 0.3 * sin(s * 5); float2 sway = s * 3 * float2(osc(0.9, i - s * 5), osc(0.75, i * 2 - s * 5));
    q = float3(R * cos(a2) + sway.x, 30 - 24 * s * (i < 10 ? 1 : 0.7), R * sin(a2) + sway.y) + ball * (i < 10 ? 0.12 : 0.7); return lerp(cA, cB, s) * (1 - 0.7 * s) * (0.6 + 1.4 * pow(frac(s * 2 + scroll(0.6) + i * 0.3), 6));
}

[numthreads(128, 1, 1)]
void main(uint3 gid : SV_GroupID, uint gi : SV_GroupIndex) {
    Mote m = begin(gid.x, gi, 20485u);
    int2 cell = m.cell; float3 a = m.a, b = m.b, g = m.g, ball = m.ball, e1 = m.e1; if (isRiver(cell.x)) return;
    int mt = megaType(cell), bt = mt >= 0 ? -1 : blockType(cell); bool park = bt == B_PARK, lots = bt == B_LOTS;
    float2 lo = float2(roadHalfX(cell.x), roadHalfZ(cell.y)), hi = PITCH - float2(roadHalfX(cell.x + 1), roadHalfZ(cell.y + 1)), sz = hi - lo; float round_ = 2 * (sz.x + sz.y);
    float3 p = 0, col = 0, r = h3(uint3(m.id, asuint(cell.x), asuint(cell.y) ^ 0x7777u)), me = cellHash(cell, 120); float size = 0, far_ = 1, pick = a.x; uint3 K = uint3(asuint(cell.x), asuint(cell.y), seed + 9000u);
    if (park && pick > 0.34) {
        float3 q; col = hologram((int)(me.x * 3), float3(r.x, a.y, a.z), b, ball, me.y, q); far_ = 0;
        if (e1.x < 0.05) { float t = e1.y; q = lerp(float3(0, 1, 0), float3(q.x, 14, q.z), t); col = pal[P_COOL].rgb * 0.25; }         // projector beams
        p = float3(blockMid(cell).x, 0, blockMid(cell).y) + q.xyz; col *= (0.75 + 0.25 * sin(p.y * 5 - scroll(0.4) * TAU)) * 1.5; if (me.z > 0.75) return;
    } else if (pick < 0.34) {                           // ---- people out walking ----
        float dens = bt == B_OLD ? 0.95 : lots ? 0.75 : bt == B_INDUSTRY ? 0.25 : 0.6; uint i = (uint)(a.y * 72); float3 h = h3(K + uint3(0, 0, i)), h2 = h3(K + uint3(0, 0, 100 + i)); if (h2.x > dens) return;
        float dirn = h.x < 0.5 ? 1 : -1, off = 0.6 + 1.0 * h2.y; Kerb k = kerb((h.y + dirn * scroll((1.1 + 0.5 * h2.z) / round_)) * round_, lo, hi, off);
        p = float3(k.p.x, 0, k.p.y); col = person(p, float3(frac(h.x * 7), h.z, h2.z), r, ball, k.t * dirn, 1);
    } else if (pick < 0.42) {                           // ---- people crossing, when their light allows ----
        uint c = (uint)(a.y * 4) & 3, i = (uint)(a.z * 9); bool overX = c < 2, end = c & 1; int2 jn = cell + int2(overX && end, !overX && end);     // overX = across the road that runs along X
        if ((jn.x & 63) >= 32 && (jn.x & 63) <= 34) return;
        float h = overX ? lo.y : lo.x, side = overX ? (end ? hi.x - 1.05 : lo.x + 1.05) : (end ? hi.y - 1.05 : lo.y + 1.05), qs = overX ? (end ? 1 : -1) : (end ? -1 : 1);
        int n = (int)signal.x + jn.x + jn.y + (overX ? 0 : 1); bool go = (n & 1) == 0; int group_ = (n >> 1) & 2047, stage = h > 15 ? (int)(b.x * 2) : 0; float u = signal.y;
        float3 w = h3(K + uint3(c * 16 + i, 7, (uint)(group_ - stage + (go ? 0 : 1 - stage)) & 2047u)), fixed_ = h3(K + uint3(c * 16 + i, 8, 0)); if (w.x > 0.7) return;
        float d, along = (fixed_.x - 0.5) * 0.9, fade = 1, walking = 1;
        if (go) { d = crossing(u, h, w.y, stage); walking = d > 0.01 && d < (h > 15 ? h * (stage + 1) : 2 * h) - 0.01 && abs(d - h * stage) > 0.01; if (h < 15 || stage) { float e = d - 2 * h; if (e >= -0.01) fade = 1 - smoothstep(14.5, 17.5, u); } }
        else if (stage) { d = h; walking = 0; }         // pausing midway
        else { float arrive = 2 + 12 * w.z, t = saturate((u - arrive) / 4); fade = smoothstep(0, 0.3, t); d = -1.4 * (1 - t); walking = t < 1; }
        float z = qs * (h + 0.35) - qs * (d + 0.7 * saturate(d / h * 0.5)); float2 q = overX ? float2(side + along, z) : float2(z, side + along); p = float3(q.x, 0, q.y);
        col = person(p, float3(w.y, w.z, fixed_.y), r, ball, overX ? float2(0, -qs) : float2(-qs, 0), walking) * fade * 1.2;
    } else if (pick < 0.54) {                           // ---- stalls in the old town, trees along the avenues ----
        bool stalls = bt == B_OLD || (bt == B_HOMES && me.x < 0.4); float gap = stalls ? 5 : 11, slot = floor(a.y * round_ / gap); float3 h = h3(K + uint3(1, 0, (uint)slot)); Kerb k = kerb((slot + 0.5) * gap, lo, hi, stalls ? 2.5 : 2.2); if (k.corner < 3) return;
        float3 t3 = float3(k.t.x, 0, k.t.y), n3 = float3(k.n.x, 0, k.n.y); p = float3(k.p.x, 0, k.p.y);
        if (stalls) {
            if (h.x > 0.55) return; float x = (r.x * 2 - 1) * 1.8, z = r.y; float3 tint = accent(h.y);
            if (r.z < 0.5) { p += t3 * x + n3 * (-0.8 + 1.7 * z) + float3(0, 2.9 - 0.6 * z, 0); col = lerp(tint, 1, 0.8 * (frac((x + 1.8) / 0.72) < 0.5)) * 0.9; }                         // striped awning
            else if (r.z < 0.72) { p += t3 * x + n3 * (-0.2 + 0.7 * z) + float3(0, 0.95, 0); float3 v = h3(K + uint3(2, (uint)(x * 4 + 9), (uint)slot)); col = (v.x < 0.5 ? pal[P_WARM].rgb : v.x < 0.75 ? garden(1) : accent(v.y)) * (0.6 + v.z); }        // goods
            else if (r.z < 0.84) { p += t3 * (floor(r.x * 3) - 1) * 1.2 + float3(0, 2.15, 0) + ball * 0.13; col = pal[P_WARM].rgb * 5; }
            else { p += t3 * (r.x < 0.5 ? -1.8 : 1.8) + n3 * 0.8 + float3(0, 2.3 * z, 0); col = 0.4; }
        } else {
            if (h.x > 0.8 || bt == B_INDUSTRY) return; float rr = 1.4 + 0.8 * h.y; float3 o = normalize(ball + 1e-4);
            if (r.z < 0.8) { p += float3(0, 3.4 + rr, 0) + o * rr * (0.7 + 0.3 * r.x); col = garden(0.25 + 0.75 * saturate(o.y * 0.5 + 0.5)) * 0.9; }
            else if (r.z < 0.9) { p += float3(0, 3.4 * r.x, 0) + ball * 0.1; col = pal[P_WARM].rgb * 0.3; }
            else if (h.z < 0.5) { float q = r.x * TAU * 3; p += float3(rr * sin(r.x * 3.14) * cos(q), 3.4 + rr - rr * cos(r.x * 3.14), rr * sin(r.x * 3.14) * sin(q)); col = pal[P_WARM].rgb * 2.2 * (frac(r.x * 40) < 0.3); }       // fairy lights
        }
    } else if (pick < 0.61) {                           // ---- parked cars ----
        float slot = floor(a.y * round_ / 6.2); float3 h = h3(K + uint3(3, 0, (uint)slot)); Kerb k = kerb((slot + 0.5) * 6.2, lo, hi, -1.25); if (k.corner < 17 || h.x > 0.55) return;
        float3 t3 = float3(k.t.x, 0, k.t.y), n3 = float3(k.n.x, 0, k.n.y), l = float3(r.x * 2 - 1, r.y, r.z * 2 - 1); float cab = r.y > 0.5; if (e1.x < 0.6) { if (e1.y < 0.4) l.z = l.z < 0 ? -1 : 1; else if (e1.y < 0.7) l.x = l.x < 0 ? -1 : 1; else l.y = 1; }
        p = float3(k.p.x, 0.25, k.p.y) + t3 * l.x * (l.y > 0.5 ? 1.1 : 2.1) + n3 * l.z * 0.85 + float3(0, 1.25 * l.y, 0); col = lerp(pal[P_MISTHIGH].rgb, accent(h.y), 0.6) * (l.y > 0.5 ? 0.35 : 0.6); if (h.z < 0.12 && abs(l.x) > 0.9) col = float3(1, 0.5, 0.05) * 2.5 * smoothstep(0, 0.5, osc(4.5, h.y * 9));
    } else if (pick < 0.73) {                           // ---- neon blades standing out from the buildings ----
        if (mt >= 0 || bt == B_INDUSTRY || bt == B_DOME) return; float gap = bt == B_OLD ? 9 : 15, slot = floor(a.y * round_ / gap); float3 h = h3(K + uint3(4, 0, (uint)slot)); Kerb k = kerb((slot + 0.5 + 0.3 * (h.z - 0.5)) * gap, lo, hi, 2.9); if (k.corner < 6 || h.x > (bt == B_OLD ? 0.7 : 0.4)) return;
        float H = 5 + 6 * h.y, W = 1.5, y0 = bt == B_OLD ? 4 : 5.5; float2 uv = r.xy; p = float3(k.p.x, y0 + uv.y * H, k.p.y) + float3(k.n.x, 0, k.n.y) * (uv.x * W + 0.1); bool rim = r.z < 0.25;
        if (rim) { float s = e1.y; if (e1.x < 0.8) p = float3(k.p.x, y0 + s * H, k.p.y) + float3(k.n.x, 0, k.n.y) * (e1.z < 0.5 ? 0.1 : W + 0.1); else p = float3(k.p.x, y0 + (e1.z < 0.5 ? 0 : H), k.p.y) + float3(k.n.x, 0, k.n.y) * (s * W + 0.1); }
        bool flip = dot(cellToView(cell, p), float3(k.t.x, 0, k.t.y)) * (k.n.x + k.n.y) * (k.t.x != 0 ? -1 : 1) > 0; if (flip) uv.x = 1 - uv.x; far_ = 0.5;
        col = rim ? accent(frac(h.y * 7)) * 1.2 : accent(h.y) * 2.6 * signage(uv, W / H, K + uint3(5, 0, (uint)slot), h.z);
    } else if (pick < 0.90 && lots) {                   // ---- glass lifts and window-cleaning rigs on the taller towers ----
        uint lot = (uint)(a.y * 4) & 3; PartRec R = parts[m.first + lot]; Part P = unpackPart(R); if (P.h.y < 14 || (R.f.x & F_SITE)) return; bool lift = pick < 0.83; float H = 2 * P.h.y; float3 h = h3(K + uint3(6, lot, lift)), n; if (h.x > 0.75) return;
        uint face = (uint)(h.y * 4) & 3; if (!lift) face ^= 1; float len = P.round > 0.5 ? TAU * P.h.x : 2 * (face < 2 ? P.h.x : P.h.z), u = (h.z - 0.5) * 1.1; float y; far_ = 0.5;
        float ts = scroll(1.0 / 90) * 6, sg = floor(ts), f = smoothstep(0.15, 0.75, ts - sg); float y0 = h3(K + uint3(7, lot, (uint)sg)).x, y1 = h3(K + uint3(7, lot, ((uint)sg + 1) % 6)).x;
        if (lift) {
            y = lerp(y0, y1, f) * (H - 5) + 2.5; float3 q = skin(P, u, 0, face, n), ac = normalize(cross(n, float3(0, 1, 0)));
            if (r.z < 0.3) { p = skin(P, u, r.x * 2 - 1, face, n) + n * 0.5 + ac * (r.y < 0.5 ? -1.2 : 1.2); col = paletteEdge(0.5) * 0.5; }
            else { q = skin(P, u, y / H * 2 - 1, face, n); float3 l = float3(r.xy * 2 - 1, e1.x); if (e1.y < 0.5) { if (e1.z < 0.5) l.x = l.x < 0 ? -1 : 1; else l.y = l.y < 0 ? -1 : 1; } p = q + ac * l.x * 1.1 + float3(0, 1.6 * l.y, 0) + n * (0.5 + 1.5 * l.z); col = lerp(pal[P_WARM].rgb, pal[P_HEAD].rgb, 0.4) * (e1.y < 0.5 ? 2.2 : 1.1); }
        } else {
            y = H - 4 - (H - 10) * (0.5 + 0.5 * osc(0.025, h.x * 60)); float3 q = skin(P, u * 0.8, y / H * 2 - 1, face, n), ac = normalize(cross(n, float3(0, 1, 0))); q += n * 1.6;
            if (r.z < 0.25) { p = skin(P, u * 0.8, lerp(y / H * 2 - 1, 1, r.x), face, n) + n * 1.6 + ac * (r.y < 0.5 ? -2.3 : 2.3); col = paletteEdge(0.3) * 0.35; }
            else if (r.z < 0.6) { float3 l = float3(r.x * 2 - 1, r.y < 0.5 ? 0 : 1.1, e1.x < 0.5 ? -0.5 : 0.5); p = q + ac * l.x * 2.6 + float3(0, l.y, 0) + n * l.z; col = float3(1, 0.55, 0.1) * 0.8; }
            else if (r.z < 0.7) { p = q + ac * (r.x < 0.5 ? -2.6 : 2.6) + float3(0, 1.3, 0) + ball * 0.12; col = pal[P_WARM].rgb * 5; }
            else { float who = e1.z < 0.5 ? -1 : 1; p = q + ac * (who * 1.2 + 0.4 * osc(0.4, who)); col = person(p, float3(0.5, 0.2, who > 0 ? 0.2 : 0.3), r.yxz, ball, 0, 0) * 1.3; }
        }
    } else if (lots) {                                  // ---- delivery drones between rooftops ----
        uint i = (uint)(a.y * 4), la = i & 3, lb = (la + 1 + (i & 1)) & 3; Part A = unpackPart(parts[m.first + la]), B = unpackPart(parts[m.first + lb]); if (A.h.y <= 0 || B.h.y <= 0) return; float3 h = h3(K + uint3(8, 0, i));
        float t = frac(h.x + scroll(1.0 / (50 + 10 * floor(3 * h.y)))) * 2; bool back = t > 1; t = frac(t); float3 o = float3(A.c.x, A.top + 3, A.c.z), d = float3(B.c.x, B.top + 3, B.c.z); if (back) { float3 x = o; o = d; d = x; }
        float top = max(o.y, d.y) + 7 + 3 * h.z; float up = smoothstep(0.08, 0.3, t), go = smoothstep(0.27, 0.73, t), dn = smoothstep(0.7, 0.92, t); p = float3(lerp(o.x, d.x, go), lerp(lerp(o.y, top, up), d.y, dn), lerp(o.z, d.z, go)); far_ = 0.5;
        float3 f = float3(d.x - o.x, 0, d.z - o.z); f /= max(length(f), 1e-3); float3 s = float3(-f.z, 0, f.x); float2 q = float2(r.x < 0.5 ? -1 : 1, r.y < 0.5 ? -1 : 1);
        if (r.z < 0.5) { float an = e1.x * TAU; p += (f * q.x + s * q.y) * 0.9 + float3(0.55 * cos(an), 0.3, 0.55 * sin(an)); col = pal[P_COOL].rgb * 0.9; }
        else if (r.z < 0.7) { p += (f * q.x + s * q.y) * 0.9 + ball * 0.1; col = (q.x > 0 ? float3(0.2, 1, 0.5) : pal[P_TAIL].rgb) * 4; }
        else if (r.z < 0.85) { p += ball * 0.35; col = pal[P_HEAD].rgb; } else if (!back) { p += ball * float3(0.5, 0.4, 0.5) - float3(0, 0.9, 0); col = pal[P_WARM].rgb * 1.5; }
        col *= 0.75;
    } else return;
    float dist = length(cellToView(cell, p)); col *= far_ == 0 ? 1 - smoothstep(700, 1050, dist) : far_ < 1 ? 1 - smoothstep(420, 680, dist) : 1 - smoothstep(300, 560, dist);
    splat(m, p, col, size, 1);
}
