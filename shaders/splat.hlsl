// Every mote is a pure function of (block, index, seed, time). One group = 512 motes of one block.
#include "common.hlsli"
struct Job { int2 cell; uint start; float invN; float clear, cap; };
StructuredBuffer<Job> jobs : register(t0);
Texture2D<float> occ : register(t1);
RWStructuredBuffer<uint> layer0 : register(u0);     // full res
RWStructuredBuffer<uint> layer1 : register(u1);     // 1/4
RWStructuredBuffer<uint> layer2 : register(u2);     // 1/16
static const float FIX = 4096;

// ---- street traffic ----
// Signals work in half-cycles of HALF seconds on a checkerboard: while a junction lets Z traffic
// through, its neighbours let X traffic through. In one half-cycle each queue pulls away one car
// at a time, drives exactly one block and brakes to a stop at the next red, which then turns
// green. So nothing overlaps, and crossing streams never share a junction.
// The first place in every kerb lane belongs to a car that turns right there (turnPath).
// tools/traffic.py mirrors this block and checks it for collisions.
static const float HALF = 18, LAG = 0.8, KERB_LAG = 1.4, MAX_LAG = 4.6, RAMP = 4, CAR_GAP = 10, STOP = 6; static const uint QUEUE = 4;
float stopHalfX(int i) { return (i & 63) == 33 ? 13.0 : roadHalfX(i); }   // 13 makes both halves of a bridge equally long
float laneCount(float h) { return h > 15 ? 4 : h > 10 ? 3 : 1; }
float laneOffset(float h, float ln) { return (ln + 0.5) / laneCount(h) * (h - 3); }
// fraction of the block covered. kind 0: stop to stop, 1: no stop at the end, 2: no stop at the start
float legProgress(float u, float lag, int kind, out float brake) {
    float vq = HALF / (HALF - lag - RAMP * 0.5);      // speed each car carries over mid-bridge, in blocks per half-cycle
    float D = HALF - MAX_LAG, x = max(u - lag, 0); brake = 0;
    if (kind == 1) { float v = 1 / (HALF - lag - RAMP * 0.5); return x < RAMP ? 0.5 * v / RAMP * x * x : v * (x - RAMP * 0.5); }
    if (kind == 2) { float t = u / HALF; brake = t > 0.7; return vq * t * (1 - t) * (1 - t) + t * t * (3 - 2 * t); }
    x = min(x, D); float v = 1 / (D - RAMP);
    brake = x <= 0 || x > D - RAMP;
    return x < RAMP ? 0.5 * v / RAMP * x * x : x < D - RAMP ? v * (x - RAMP * 0.5) : 1 - 0.5 * v / RAMP * (D - x) * (D - x);
}
// A right turn from one kerb lane into the next. Axes: f = heading before, r = heading after, origin = junction centre.
// own/into/next = half widths of the road left, the road joined and the next road across.
float2 turnPath(float u, float own, float into, float next, out float2 head, out float brake, out float turning) {
    const float R = 8, T1 = 5.2, T2 = 12, A = 1.15;
    float o1 = laneOffset(own, laneCount(own) - 1), o2 = laneOffset(into, laneCount(into) - 1);
    float L1 = into + STOP - o2 - R, arc = R * 1.5707963, L2 = PITCH - next - STOP - o1 - R;
    float s1 = 0.5 * A * T1 * T1, D = L1 + arc + L2 - s1, s;
    if (u < T1) { s = 0.5 * A * u * u; brake = u <= 0; }
    else { float x = min((u - T1) / T2, 1); s = s1 + D * (A * T1 * T2 / D * x * (1 - x) * (1 - x) + x * x * (3 - 2 * x)); brake = x > 0.62; }
    turning = s < L1 + arc;
    if (s < L1) { head = float2(1, 0); return float2(-into - STOP + s, o1); }
    if (s < L1 + arc) { float a = (s - L1) / R; head = float2(cos(a), sin(a)); return float2(-o2 - R + R * sin(a), o1 + R - R * cos(a)); }
    head = float2(0, 1); return float2(-o2, o1 + R + s - L1 - arc);
}

#define V_BIKE 0
#define V_CAR 1
#define V_VAN 2
#define V_BUS 3
#define V_TRUCK 4
#define V_PATROL 5
int vehicleType(float h) { return h < 0.14 ? V_BIKE : h < 0.66 ? V_CAR : h < 0.79 ? V_VAN : h < 0.87 ? V_BUS : h < 0.96 ? V_TRUCK : V_PATROL; }
float vehicleLength(int t) { return t == V_BIKE ? 2.2 : t == V_VAN ? 5.6 : t == V_BUS || t == V_TRUCK ? 7.8 : 4.4; }
float3 accent(float h) { return h < 0.4 ? pal[P_EDGE].rgb : h < 0.7 ? pal[P_COOL].rgb : h < 0.88 ? pal[P_TAIL].rgb : pal[P_EDGE].brg; }
// Lights of one vehicle. dir = heading, r = randoms. Adds the offset from its centre to p.
float3 vehicle(int type, float tone, float3 r, float3 ball, float3 dir, float3 view, float brake, inout float3 p) {
    float3 side = float3(-dir.z, 0, dir.x);
    float len = vehicleLength(type), facing = -dot(dir, normalize(view)), wide = type == V_BIKE ? 0.0 : type >= V_BUS && type < V_PATROL ? 1.05 : 0.8;
    float lat = (r.y < 0.5 ? -wide : wide) + ball.x * 0.2;
    if (r.x < 0.34) {
        p += dir * (len * 0.5 + 0.15 * ball.y) + side * lat;
        float3 c = pal[P_HEAD].rgb * saturate(0.45 + 0.9 * facing) * 2.4;
        if (r.x < 0.13) { p += dir * (1 + 11 * r.z); p.y -= 0.8; c *= 0.35 * (1 - r.z); }     // pool of light on the road
        return c * (type == V_BIKE ? 0.6 : 1);
    }
    if (r.x < 0.62) {
        p -= dir * (len * 0.5 + 0.15 * ball.y); p += side * lat;
        return pal[P_TAIL].rgb * saturate(0.5 - 0.9 * facing) * (1 + 1.6 * brake) * (type == V_BIKE ? 0.6 : 1);
    }
    float al = (r.z * 2 - 1) * len * 0.5;       // the body itself
    if (type == V_BUS) { p += dir * al + side * (r.y < 0.5 ? -1.2 : 1.2); p.y += 1.4 + 0.35 * ball.y; return pal[P_WARM].rgb * 1.6 * (frac(r.z * 6) > 0.18); }
    if (type == V_TRUCK) { p += dir * al + side * (r.y < 0.5 ? -1.2 : 1.2); p.y += 2.6; return float3(1, 0.45, 0.08) * (frac(r.z * 5) < 0.3) * 2.2; }
    if (type == V_PATROL) { bool l = r.y < 0.5; p += side * (l ? -0.5 : 0.5) + ball * 0.15; p.y += 1.2; return (l ? float3(1, 0.08, 0.08) : float3(0.1, 0.25, 1)) * 2.6 * smoothstep(-0.4, 0.8, osc(4.2, l ? 0 : 3.14159)); }
    p += dir * al * 0.9 + side * (r.y < 0.5 ? -0.95 : 0.95) * (type == V_BIKE ? 0.15 : 1); p.y -= 0.5;      // underglow
    return accent(tone) * (tone > 0.35 ? 0.9 : 0.25);
}
float3 paletteEdge(float t) { return lerp(pal[P_EDGE].rgb, pal[P_COOL].rgb, t); }
float3 garden(float h) { return lerp(pal[P_COOL].rgb * 0.5, float3(0.12, 0.75, 0.28), 0.65) * (0.35 + 0.65 * h); }

// Point on the outside of a part. u, v in -1..1, face 0..3 (ignored on cylinders).
float3 skin(Part P, float u, float v, uint face, out float3 n) {
    if (P.round > 0.5) { float a = u * 3.14159265; n = P.ax * cos(a) + P.az * sin(a); return partPoint(P, float3(cos(a), v, sin(a))); }
    float s = face & 1 ? 1 : -1;
    if (face < 2) { n = P.az * s; return partPoint(P, float3(u, v, s)); }
    n = P.ax * s; return partPoint(P, float3(s, v, u));
}
// Animated abstract signage: mirrored glyphs over scrolling bars. uv 0..1, returns brightness.
float signage(float2 uv, float asp, uint3 k, float h) {
    float ph = scroll(1.0 / 20) + h, page = floor(ph * 2); float wipe = saturate(frac(ph * 2) * 14 - uv.y * 2);
    float2 g = float2(uv.x * asp, uv.y) * 7; float w = 7 * asp;
    float2 c = float2(min(g.x, w - g.x), g.y);              // mirror left/right
    if (uv.y < 0.24) return h3(k + uint3((uint)(g.x * 1.5 + 40 + floor(scroll(1.0 / 12) * 60)), (uint)(uv.y * 16), 9)).x > 0.5 ? 0.7 * wipe : 0.05;
    bool on = h3(k + uint3((uint)c.x, (uint)c.y, 31 + (uint)page % 2u)).x > 0.52; float2 f = abs(frac(g) - 0.5);
    return on && max(f.x, f.y) < 0.43 ? wipe : 0.06;
}

[numthreads(512, 1, 1)]
void main(uint3 gid : SV_GroupID, uint gi : SV_GroupIndex) {
    Job job = jobs[gid.x];
    int2 cell = job.cell; gClear = job.clear; gCap = job.cap;
    uint id = job.start + gi;
    uint3 key = uint3(asuint(cell.x) * 73856093u ^ asuint(cell.y), id, seed);
    float3 a = h3(key), b = h3(key ^ 0x9E3779B9u), g = h3(key + 0x51ED270Bu);
    float3 ball = g * 2 - 1;
    float3 e1 = h3(key + 0x2545F491u);

    int mt = megaType(cell); bool river = isRiver(cell.x), bridge = river && boulevard(cell.y);
    int bt = blockType(cell), bv = blockVariant(cell);
    Lot L = (Lot)0; uint lot = (uint)(b.x * 4) & 3; float sub = frac(b.x * 4);
    bool lots = mt < 0 && !river && bt == B_LOTS;
    if (lots) L = getLot(cell, lot);
    bool park = mt < 0 && !river && bt == B_PARK;
    float district = 0.65 + 0.7 * smoothstep(0.35, 0.8, cellNoise(cell, 2, 5) + 0.25 * osc(0.05, cellNoise(cell, 3, 6) * 12));

    float3 p = 0, col = 0; float cond = 1, size = 0;     // size = extra world-space softness
    float cat = a.x;
    bool water = false;
    if (river) { water = cat < 0.70 || cat >= 0.82; if (water) cat = cat > 0.975 ? 0.99 : 0.9; }
    else if (park && cat < 0.70) cat = 0.85;
    int nCyc = (int)signal.x; float cyc = signal.y;

    if (cat < 0.70) {
        // ---- buildings ----
        Part P; float n; uint pk;       // n = how many parts share this block's motes
        float area;
        if (lots) {
            Part t0 = lotPart(L, 0), t1 = lotPart(L, 1), t2 = lotPart(L, 2);
            float3 ar = 2 * float3((t0.h.x + t0.h.z) * t0.h.y, (t1.h.x + t1.h.z) * t1.h.y, (t2.h.x + t2.h.z) * t2.h.y);
            area = dot(ar, 1); float pick = a.y * area; n = 4;
            if (pick < ar.x) { P = t0; pk = lot; } else if (pick < ar.x + ar.y) { P = t1; pk = lot + 4; } else { P = t2; pk = lot + 8; }
        } else {
            n = mt >= 0 ? megaParts(mt) : blockParts(bt, bv); pk = min((uint)(a.y * n), (uint)n - 1);
            if (mt >= 0) P = megaPart(cell, mt, pk); else P = blockPart(cell, bt, bv, pk);
            area = 2 * (P.h.x + P.h.z) * P.h.y;
        }
        float energy = area / 1700 * n / 4;
        float tint = smoothstep(0.35, 0.65, P.rnd.y);
        float3 wcol = lerp(pal[P_WARM].rgb, pal[P_COOL].rgb, tint * 0.85);
        uint face = (b.y * (P.h.x + P.h.z) < P.h.x ? 0 : 2) + (b.z < 0.5 ? 1 : 0);
        float len = P.round > 0.5 ? TAU * P.h.x : 2 * (face < 2 ? P.h.x : P.h.z), H = 2 * P.h.y;
        if (P.round > 0.5) face = 0;
        float2 uv01 = float2(a.z, e1.x); float3 nrm; p = skin(P, uv01.x * 2 - 1, uv01.y * 2 - 1, face, nrm);
        float shade = 0.3 + 0.7 * saturate(dot(nrm, float3(-0.62, 0.3, 0.73)) * 0.5 + 0.5);   // gives the volumes a lit and a dark side
        bool metal = mt < 0 && (bt == B_INDUSTRY);

        // giant screens on some corporate and landmark walls
        uint3 sk = uint3(asuint(cell.x) * 17u + lot, asuint(cell.y), seed + 700u);
        bool screen = lots && pk < 4 && !L.site && !L.round && L.H > 34 && L.rnd.x > 0.62 && face == (L.rnd.z > 0.5 ? 2u : 1u);

        if (cat < 0.36 && P.win > 0) {                  // windows
            float2 cnt = max(1, floor(float2(len / (P.win == 2 ? 5.5 : 3.4), H / 3.7)));
            float2 w = min(floor(uv01 * cnt), cnt - 1);
            uint3 wk = uint3(asuint(cell.x) * 131u + pk * 8u + face, asuint(cell.y), seed);
            float3 wr = h3(wk + uint3(0, 0, (uint)w.x + (uint)w.y * 97u));
            float colr = h3(wk + uint3(0, 0, 5000u + (uint)w.x)).x, rowr = h3(wk + uint3(0, 0, 9000u + (uint)w.y)).x;
            float style = P.rnd.x, on = wr.x * 0.9;     // scattered windows / lit columns / lit floors
            if (style > 0.72) on = colr * 0.8 + wr.x * 0.22; else if (style > 0.45) on = rowr * 0.8 + wr.x * 0.22;
            float lit = smoothstep(0.56, 0.62, on + 0.10 * P.rnd.z + 0.05 * osc(0.2, wr.y * 60) - (P.win == 2 ? 0.22 : 0));
            float2 fill = style > 0.72 ? float2(0.45, 0.9) : style > 0.45 ? float2(0.94, 0.42) : float2(0.6, 0.55);
            float2 q = (w + 0.5 + (e1.yz - 0.5) * fill) / cnt;
            if (wr.z > 0.88) wcol = lerp(pal[P_WARM].rgb, pal[P_COOL].rgb, 1 - tint);
            col = wcol * lit * (0.55 + 2.0 * wr.y * wr.y) * 1.9;
            if (P.win == 3) {                           // neon sign
                float v = signage(uv01, len / H, wk, P.rnd.z); q = uv01; col = accent(P.rnd.z) * v * 3.2; energy = max(energy, 0.3);
            } else if (P.win == 4) {                    // glasshouse: greenery within
                float an = b.y * TAU, rr = sqrt(b.z); p = partPoint(P, float3(cos(an) * rr, 1, sin(an) * rr)); p.y *= 0.55 * e1.y;
                col = garden(e1.y) * 0.9 + pal[P_WARM].rgb * (e1.z > 0.94) * 2.5;
            }
            if (P.win != 4) p = skin(P, q.x * 2 - 1, q.y * 2 - 1, face, nrm);
            if (screen) {
                float2 su = float2(uv01.x, (uv01.y - 0.5) / 0.42);
                if (q.y > 0.48 && q.y < 0.94) {
                    p = skin(P, su.x * 1.7 - 0.85, lerp(0.02, 0.84, frac(su.y)), face, nrm) + nrm * 0.8;
                    col = accent(P.rnd.y * 1.3) * signage(float2(su.x, frac(su.y)), len * 0.85 / (H * 0.41), sk, L.rnd.y) * 1.5;
                }
            }
            col += lerp(pal[P_EDGE].rgb, wcol, 0.4) * 0.04 * shade;
        } else if (cat < 0.47) {                        // walls and roofs: faint solid fill
            if (e1.z < 0.24) {                          // roofs carry plant rooms, skylights and the odd garden
                float2 rf = uv01 * 2 - 1, span = float2(P.h.x, P.h.z) / 2.6;
                if (P.round > 0.5) rf = sqrt(uv01.x) * float2(cos(uv01.y * TAU), sin(uv01.y * TAU));
                p = partPoint(P, float3(rf.x, 1, rf.y)); shade = 0.8;
                float2 tc = (rf * 0.5 + 0.5) * span, in_ = abs(frac(tc) - 0.5);
                float3 tr = h3(uint3((uint)tc.x + 64u * (uint)tc.y, pk + asuint(cell.x) * 32u, asuint(cell.y) + seed));
                if (tr.x < 0.3 && max(in_.x, in_.y) < 0.36 && P.taper > 0.3 && min(P.h.x, P.h.z) > 3) { p.y += 1 + 3 * tr.y; shade = tr.z > 0.75 ? 5.5 : 1.9; }
            } else if (P.win == 0 && !P.lat) shade *= 1.5 * (0.55 + 0.45 * step(0.12, frac(uv01.y * H / 4)));      // plated hulls and tanks
            col = lerp(pal[P_MISTHIGH].rgb, paletteEdge(tint), metal ? 0.25 : 0.6) * shade * shade * 1.15 * (0.55 + 0.45 * uv01.y);
            if (mt < 0 && bt == B_HOMES && e1.z < 0.24) col = lerp(col, garden(b.x) * 0.9, 0.75);               // planted terraces
            if (P.win == 4 || (lots && L.site)) col *= 0.12;
        } else if (cat < 0.62) {
            bool lattice = P.lat > 0 && b.x * 7 % 1 < 0.6; float total;
            if (lattice) {                              // exposed structure: every line here is a load path
                float t = a.z, faces = P.round > 0.5 ? 1 : 4; float2 q = 0; float s = e1.y < 0.5 ? 1 : -1;
                if (P.lat == 1) {                       // diagrid
                    float nn = max(3, round(len / 9)), m = max(1, round(H / (len / nn) / 1.6));
                    q = float2(frac((floor(e1.x * nn) + s * t * m) / nn), t); total = nn * 2 * sqrt(H * H + len * len * m * m / (nn * nn)) * faces;
                } else if (P.lat == 2) {                // storey-high X braces between belts
                    float m = max(1, round(H / len)), j = floor(e1.x * m);
                    q = e1.z < 0.7 ? float2(s > 0 ? t : 1 - t, (j + frac(t)) / m) : float2(t, j / m); total = m * len * 3.8 * faces;
                } else {                                // bare frame: columns and slabs
                    float nc = max(2, round(len / 6)), nf = max(2, round(H / 5)); float lc = nc * H, lf = nf * len;
                    q = e1.z * (lc + lf) < lc ? float2(floor(e1.x * (nc + 1)) / nc, t) : float2(t, floor(e1.x * (nf + 1)) / nf); total = (lc + lf) * faces;
                }
                p = skin(P, q.x * 2 - 1, q.y * 2 - 1, face, nrm) + nrm * 0.35;
                float flow = pow(frac(p.y / 140 - scroll(0.05) + P.rnd.z), 8);
                col = paletteEdge(P.rnd.y * 0.7) * (0.28 + 0.8 * flow) * (P.lat == 3 ? 0.55 : 1);
            } else {                                    // outlines
                float lv = (P.round > 0.5 ? 0.0 : 4.0) * H, lh = P.round > 0.5 ? TAU * P.h.x : 4 * (P.h.x + P.h.z);
                bool under = mt >= 0; total = lv + lh * (under ? 2 : 1); float sel = b.y * total, t = a.z * 2 - 1, yy = sel < lv + lh ? 1 : -1;
                float2 s = float2(b.z < 0.5 ? -1 : 1, e1.y < 0.5 ? -1 : 1);
                if (P.round > 0.5) p = partPoint(P, float3(cos(t * 3.14159265), yy, sin(t * 3.14159265)));
                else if (sel < lv) p = partPoint(P, float3(s.x, t, s.y));
                else p = partPoint(P, e1.z * (P.h.x + P.h.z) < P.h.x ? float3(t, yy, s.y) : float3(s.x, yy, t));
                float wave = frac(p.y / 110 - scroll(0.07) + P.rnd.z);
                col = paletteEdge(P.rnd.y * 0.7) * (0.55 + 1.5 * pow(wave, 6)) * (mt >= 0 ? 0.26 : lerp(0.14, 0.45, smoothstep(18, 75, P.top)) * (0.4 + 1.1 * P.rnd.x));
                if (metal) col *= 0.7;
                if (P.lat > 0) col *= 1.3;
            }
            energy = total / 280 * n / 4;
        } else if (mt >= 0) {                           // landmark machinery, and craft circling them
            energy = 3; float2 m = blockMid(cell); float3 r0 = cellHash(cell, 50), q0 = cellHash(cell, 51);
            bool floats = mt == M_DIAMOND || mt == M_RING; float an = b.y * TAU;
            if (b.x < 0.62 && floats) {                 // field column: rings of force climbing from emitter to hull
                float top = 101, t = a.z; energy = 7;
                if (e1.x < 0.55) { float j = frac(floor(t * 7) / 7 + scroll(0.08)); float rr = lerp(23, 9, smoothstep(0, 1, j)) ; p = float3(m.x + rr * cos(an), 9 + (top - 9) * j, m.y + rr * sin(an)) + ball * 0.3; col = pal[P_EDGE].rgb * 1.5 * smoothstep(0, 0.1, j) * (1 - smoothstep(0.92, 1, j)); }
                else if (e1.x < 0.75) { float rr = 5 * sqrt(a.y); p = float3(m.x + rr * cos(an), 8 + (top - 8) * t, m.y + rr * sin(an)); col = pal[P_COOL].rgb * 0.35; size = 0.4; }
                else if (e1.x < 0.88) { float j = floor(a.y * 12) / 12 * TAU; p = float3(m.x + cos(j) * lerp(24, 20, t), 8 * t, m.y + sin(j) * lerp(24, 20, t)) + ball * 0.3; col = pal[P_EDGE].rgb * 1.6; }    // emitter coils
                else { float j = floor(a.y * 4) * 1.5707963 + 0.785, sag = 4 * t * (1 - t); p = float3(m.x + cos(j) * lerp(33, 9, t), lerp(1, top, t) - 9 * sag, m.y + sin(j) * lerp(33, 9, t)); col = paletteEdge(0.6) * 0.5; }    // tethers
            } else if (b.x < 0.62 && mt == M_CANTILEVER) {      // stays from the mast to the tip of every block, in balanced pairs
                uint k = 1 + (uint)(a.y * 10); Part B = megaPart(cell, mt, k); float3 tip = partPoint(B, float3((k & 1) ? 0.9 : 0.9, 1, e1.y < 0.5 ? -0.8 : 0.8));
                float3 o = float3(tip.x - m.x, 0, tip.z - m.y), far_ = tip + normalize(B.c - float3(m.x, B.c.y, m.y)) * 4; far_.y = tip.y;
                p = lerp(far_, float3(m.x, tip.y + 42, m.y), a.z); col = paletteEdge(0.3) * 0.8;
            } else if (b.x < 0.62 && mt == M_ELEVATOR) {        // tether to orbit, climbers riding it
                float t = a.z * a.z; energy = 34;
                if (e1.x < 0.6) { p = float3(m.x, 139 + 1700 * t, m.y) + ball * 0.5; col = paletteEdge(0.2) * (0.5 + 2.5 * pow(frac(p.y / 420 - scroll(0.14)), 12)); }
                else { float j = floor(a.y * 5), up = ((uint)j & 1) ? 1 : -1, y = frac(j / 5 + up * scroll(1.0 / 60)); p = float3(m.x + up * 3.4 + ball.x * 2, 145 + 1600 * y + 5 * ball.y, m.y + ball.z * 2); col = lerp(pal[P_HEAD].rgb, pal[P_TAIL].rgb, 0.5 - 0.5 * up) * 1.6; }
            } else if (b.x < 0.62 && mt == M_LAUNCH) {
                float3 ls = launchState(cell); float2 o = m + float2(-10, -8); float base = 8 + ls.x; energy = 6;
                float burn = smoothstep(-1.5, 1.5, ls.z) * (ls.z < 29);
                if (burn > 0 && e1.x < 0.8) {
                    if (e1.x < 0.45) { float t = a.z, l = min(base + 4, 95); float rr = (1.5 + 7 * t) * sqrt(a.y); p = float3(o.x + rr * cos(an), base - l * t, o.y + rr * sin(an)); col = lerp(float3(1.0, 0.85, 0.6), float3(1, 0.32, 0.06), t) * 5 * (1 - t) * burn; }
                    else { float age = a.z * max(ls.z, 0.01), rr = 9 * sqrt(age * 14) * (0.5 + 0.5 * a.y); p = float3(o.x + rr * cos(an), 3 + 16 * b.z * a.y * sqrt(age) * 0.7, o.y + rr * sin(an)); col = lerp(pal[P_MISTHIGH].rgb, float3(1, 0.6, 0.35), 0.35) * burn * 0.9; size = 4; }
                } else if (ls.z < 0) {                  // venting, floodlights
                    if (e1.x < 0.5) { float t = a.z; p = float3(o.x - 5 - 16 * t, 50 - 14 * t + 4 * ball.y * t, o.y + 7 * ball.z * t); col = pal[P_MISTHIGH].rgb * (1 - t) * ls.y * 0.9; size = 1; }
                    else { float j = floor(a.y * 4); float3 f = float3(o.x + (((uint)j & 1) ? 21 : -21), 40, o.y + (j > 1 ? 21 : -21)); p = lerp(f, float3(o.x, 20 + 50 * e1.y, o.y), a.z) + ball * 3 * a.z; col = pal[P_HEAD].rgb * 0.5 * (1 - a.z); size = 0.5; }
                }
            } else if (b.x < 0.72) {                    // searchlights
                float j = floor(a.y * 2), sw = osc(0.10 + 0.03 * j, q0.x * 50 + j * 3), az_ = q0.y * TAU + j * 2.4 + 0.9 * osc(0.06, q0.z * 40 + j); float t = sqrt(a.z);
                float3 d = normalize(float3(cos(az_) * 0.7, 0.9 + 0.35 * sw, sin(az_) * 0.7)), sd = normalize(cross(d, float3(0, 0, 1)));
                float l = 420 * t, rr = l * 0.03 * sqrt(e1.y); p = float3(m.x, P.top, m.y) + d * l + rr * (cos(an) * sd + sin(an) * cross(sd, d)); col = pal[P_HEAD].rgb * 0.5 * (1 - t) * (1 - t); size = 0.5;
            } else {                                    // craft in the pattern
                float lane = floor(a.y * 5), craft = floor(a.z * 12), sg = ((uint)lane & 1) ? 1 : -1;
                float ang = TAU * ((craft + 0.35 * sin(craft * 7 + lane)) / 12 + sg * scroll(0.011 + 0.003 * lane)), rr = 62 + 13 * lane;
                p = float3(48 + rr * cos(ang), 70 + 52 * lane + 6 * sin(ang * 2 + lane), 48 + rr * sin(ang));
                float3 d = float3(-sin(ang), 0, cos(ang)) * sg;
                col = vehicle(V_CAR, frac(craft * 0.37 + lane * 0.21), e1, ball, d, cellToView(cell, p), 0, p) * 1.5;
            }
        } else if (lots && L.site && L.H > 0) {         // tower crane over a building site
            float hgt = L.H + 16, t = a.z, ang = L.rnd.z * TAU + 1.3 * osc(0.05, L.q.x * 30); float3 d = float3(cos(ang), 0, sin(ang)); energy = 0.5;
            if (e1.x < 0.4) { p = float3(L.c.x, hgt * t, L.c.y) + float3(e1.y < 0.5 ? -0.8 : 0.8, 0, e1.z < 0.5 ? -0.8 : 0.8); }
            else if (e1.x < 0.8) p = float3(L.c.x, hgt + (e1.y < 0.5 ? 0 : 1.8), L.c.y) + d * lerp(-11, 32, t);
            else if (e1.x < 0.9) p = lerp(float3(L.c.x, hgt + 9, L.c.y), float3(L.c.x, hgt + 1, L.c.y) + d * (e1.y < 0.5 ? -11 : 28), t);
            else p = float3(L.c.x, hgt - 22 * t, L.c.y) + d * (17 + 8 * osc(0.11, L.q.y * 20));
            col = lerp(float3(1, 0.55, 0.1), pal[P_WARM].rgb, 0.4) * 0.9; if (e1.x > 0.795 && e1.x < 0.81) { p = float3(L.c.x, hgt + 9, L.c.y) + ball * 0.5; col = pal[P_TAIL].rgb * (8 + 6 * osc(0.9, L.q.z * 30)); }
        } else if (lots) {
            float3 o = float3(L.c.x, 0, L.c.y);
            if (e1.x < 0.45) {                          // glazed skybridges tying neighbours together
                Lot M = getLot(cell, lot ^ 1u); float y = floor(0.55 * min(L.H, M.H) / 3.7) * 3.7; energy = 0.5;
                if (y > 22 && L.q.y > 0.35) { float t = a.z; p = float3(lerp(L.c.x, M.c.x, t), y + (e1.y < 0.5 ? 0 : 3), lerp(L.c.y, M.c.y, t) + (e1.z < 0.5 ? -1.6 : 1.6)); col = e1.y > 0.8 ? pal[P_WARM].rgb : paletteEdge(0.4) * 0.8; }
            } else if (P.top > 70 && P.rnd.x > 0.3) { float mm = b.y; p = float3(o.x, P.top + 18 * mm, o.z) + ball * 0.25; col = paletteEdge(0.5) * 0.25 + (mm > 0.93) * pal[P_TAIL].rgb * (9 + 7 * osc(0.9, P.rnd.z * 30)); energy = 0.6; }
            else { p = partPoint(P, float3(a.z * 2 - 1, 1, b.y * 2 - 1)); col = paletteEdge(0.5) * 0.3; }
        } else {                                        // steam, flares and greenery from the other districts
            float t = a.z; energy = 1;
            if (bt == B_INDUSTRY) {
                uint k = bv % 3 == 0 && e1.y < 0.6 ? (e1.z < 0.5 ? 3 : 7) : 20 + (uint)(e1.z * 4); P = blockPart(cell, bt, bv, k); float w = P.h.x * P.taper;
                bool flare = k >= 20 && h3(uint3(asuint(cell.x), asuint(cell.y), k)).x < 0.22; float an = b.y * TAU, rr = sqrt(a.y) * (w + (flare ? 1.5 * t : 15 * t));
                p = float3(P.c.x + rr * cos(an) + (flare ? 3 : 22) * t * t, P.c.y + P.h.y + (flare ? 11 : k < 20 ? 62 : 34) * t, P.c.z + rr * sin(an) + 4 * t * osc(0.3, t * 9));
                col = flare ? lerp(float3(1, 0.75, 0.35), float3(1, 0.22, 0.04), t) * 0.9 * (1 - t) : lerp(pal[P_MISTHIGH].rgb, pal[P_WARM].rgb, 0.15) * (1 - t) * (1 - t) * (k < 20 ? 1.6 : 0.5);
                size = flare ? 0.2 : 1 + 3 * t;
            } else if (bt == B_HOMES) { p = partPoint(P, float3(uv01.x * 2 - 1, 1, uv01.y * 2 - 1)); p.y += 1.5 * b.x; col = garden(b.x) * 0.8; if (P.round > 0.5) col *= 0.2; }
            else { float2 c = float2(a.y, floor(a.z * 9) / 9 + 0.05); p = float3(c.x * 70 + 13, 9 + 5 * frac(c.y * 7.7) - 6 * frac(c.x * 4) * (1 - frac(c.x * 4)), c.y * PITCH); col = accent(frac(c.y * 5.3)) * (frac(c.x * 40) < 0.35) * 1.6; energy = 0.5; }     // strings of lanterns
        }
        col *= energy * district;
        if (mt == M_LAUNCH && pk < 5 && cat < 0.62) col *= launchState(cell).y;
        cond = condense();
        if (cat >= 0.62) cond = max(cond, 0.9);
    } else if (cat < 0.82) {
        // ---- things that move ----
        float pick = b.y; int lz = lineZ(cell.x), lx = lineX(cell.y);
        bool onZ = lz != L_NONE && pick < 0.34, onX = !onZ && lx != L_NONE && pick > 0.66; int kind = onZ ? lz : onX ? lx : L_NONE;
        int lineNo = onZ ? cell.x : cell.y, axis = onZ ? cell.y : cell.x; float Y = lineY(kind, onZ);
        float3 dir; float brake = 0;
        if (kind == L_FLYOVER) {                        // free flowing, one speed per lane
            uint li = (uint)(a.y * 4) & 3; bool fwd = frac(a.y * 4) < 0.5; uint ti = li + (fwd ? 4 : 0);
            float s = a.z * 6 - traffic[ti].y; int slot = (axis * 6 + (int)floor(s) - (int)traffic[ti].x) & 4095;
            float3 cr = h3(uint3((uint)slot, asuint(lineNo) * 2u + onZ, 64u + ti + seed));
            float along = (floor(s) + 0.35 + 0.3 * cr.x + traffic[ti].y) * 16, off = (fwd ? 1 : -1) * (1.3 + li * 1.95) * (onZ ? -1 : 1);
            dir = (onZ ? float3(0, 0, 1) : float3(1, 0, 0)) * (fwd ? 1 : -1);
            p = onZ ? float3(off, Y + 0.9, along) : float3(along, Y + 0.9, off);
            col = vehicle(vehicleType(frac(cr.z * 7)), cr.z, e1, ball * 0.7, dir, cellToView(cell, p), 0, p) * (cr.y < 0.42) * 3.4;
        } else if (kind != L_NONE) {                    // trains, monorails, maglev, tube pods
            // Each track has its own speed; each train its own length, place in the timetable and habit of
            // easing off or pushing on. The slots are long enough that they can never catch one another.
            float tr = a.y < 0.5 ? -1 : 1; bool tube = kind == L_TUBE, mag = kind == L_MAGLEV, hang = kind == L_HANGING;
            uint v = (uint)(h3(uint3(asuint(lineNo), onZ, seed + (tr < 0 ? 610u : 611u))).x * 3) + (tube ? 5 : mag ? 4 : hang ? 0 : 1);
            float2 ph = trains[v].xy; float rel = ((axis & 15) + a.z) / 16 - tr * ph.y; int slot = (axis >> 4) + (int)floor(rel) - (int)(tr * ph.x);
            uint3 tk = uint3((uint)(slot & 4095), asuint(lineNo) * 2u + onZ, seed + (tr < 0 ? 613u : 614u)); float3 tr3 = h3(tk), tr4 = h3(tk + uint3(0, 0, 50));
            float s = frac(rel) * 16 * PITCH; if (tr < 0) s = 16 * PITCH - s;
            float lng = tube ? 14 : mag ? 27 * (2 + floor(tr4.y * 6)) : hang ? 20.6 * (1 + floor(tr4.y * 3)) : 18.4 * (2 + floor(tr4.y * tr4.y * 7));
            float f = s - 150 - 950 * tr4.x - 100 * osc(0.06 + 0.05 * tr4.z, tr3.z * 50);       // runs from tail to nose
            bool on = tr3.x < 0.62; if (tube && tr4.y > 0.6) f = f < 70 ? f : f - 45;            // some pods travel in pairs
            on = on && f > 0 && f < lng;
            float carL = mag ? 27 : hang ? 20.6 : 18.4, carr = frac(f / carL), nose = saturate((lng - f) / (mag ? 16 : 3)) * saturate(f / (mag ? 16 : 3));
            float wy = e1.x, hw = (mag ? 1.5 : 1.25) * lerp(0.35, 1, nose), y = (hang ? -4.2 : 0.4) + 3.1 * wy * lerp(0.5, 1, nose);
            float3 q = float3(tr * (hang ? 2.2 : 1.55) + (e1.y < 0.5 ? -hw : hw), Y + y, a.z * PITCH); bool glaz = wy > 0.45 && wy < 0.8;
            float3 liv = accent(tr3.y);
            col = glaz ? lerp(pal[P_WARM].rgb, pal[P_HEAD].rgb, 0.5) * 9 * (frac(f / 2.3) > 0.2) : liv * (wy < 0.12 ? (mag ? 13 : 4) : 1.6);
            col *= on * (carr > 0.045 || mag);
            if (on && lng - f < 1.5) col += pal[P_HEAD].rgb * 9; if (on && f < 1.5) col += pal[P_TAIL].rgb * 9;
            if (tube) { q.x = tr * 1.4 + ball.x * 0.9; q.y = Y + 0.8 * ball.y; col = pal[P_HEAD].rgb * on * 22 * (0.3 + 0.7 * f / lng); }
            p = onZ ? q : q.zyx;
        } else {                                        // streets
            uint pickT = (uint)(e1.x * 1009) % 5; float3 rr = float3(frac(e1.x * 5), e1.yz);
            bool alongZ = b.z < 0.55 && (cell.x & 63) != 33;
            float half_ = alongZ ? roadHalfX(cell.x) : roadHalfZ(cell.y), lanes = laneCount(half_);
            if (!river && a.y < (lanes > 1 ? 0.14 : 0.3)) {      // right-turners, working round this block one corner at a time
                uint c = (uint)(a.z * 4) & 3; int par = (cell.x + cell.y) & 1; bool moving = ((nCyc + par) & 1) == 0; int m = (nCyc + par) >> 1;
                float X0 = roadHalfX(cell.x), X1 = roadHalfX(cell.x + 1), Z0 = roadHalfZ(cell.y), Z1 = roadHalfZ(cell.y + 1);
                float3 w = c == 0 ? float3(X1, Z1, X0) : c == 1 ? float3(Z1, X0, Z0) : c == 2 ? float3(X0, Z0, X1) : float3(Z0, X1, Z1);
                float2 hd; float turning; float2 q = turnPath(moving ? cyc : HALF, w.x, w.y, w.z, hd, brake, turning);
                float3 F = c == 0 ? float3(0, 0, 1) : c == 1 ? float3(-1, 0, 0) : c == 2 ? float3(0, 0, -1) : float3(1, 0, 0), Rr = float3(-F.z, 0, F.x);
                float3 cr = h3(uint3(asuint(cell.x), asuint(cell.y), seed + 800u + ((c - (uint)m) & 3u)));
                dir = F * hd.x + Rr * hd.y; p = float3((c == 0 || c == 3) ? PITCH : 0, 1, c < 2 ? PITCH : 0) + F * q.x + Rr * q.y;
                int type = vehicleType(cr.y * 0.79);        // bikes, cars and vans
                float3 base = p; col = vehicle(type, cr.z, rr, ball * 0.7, dir, cellToView(cell, p), brake, p) * (cr.x < 0.6) * 1.3;
                if (turning && rr.x > 0.62 && frac(rr.z * 17) < 0.5) { p = base + dir * (rr.y < 0.5 ? 2.1 : -2.1) + Rr * hd.x * 0.9 - F * hd.y * 0.9 + ball * 0.12; col = float3(1, 0.5, 0.05) * 3.5 * (cr.x < 0.6) * smoothstep(-0.2, 0.5, osc(8, 0)); }    // indicator
            } else {                                    // straight on: queue, pull away, cruise, brake, stop
                int ln0 = alongZ ? cell.x : cell.y, ax = alongZ ? cell.y : cell.x;
                float ln = min(floor(e1.y * lanes), lanes - 1), q = min(floor(a.z * QUEUE), QUEUE - 1.0); rr.y = frac(e1.y * lanes * 7);
                int sd = b.x < 0.5 ? -1 : 1, k = ax + 1;    // k = the junction this platoon leaves from in this half-cycle
                if (((ln0 + k + nCyc) & 1) != (alongZ ? 0 : 1)) k--;
                int k2 = k + sd; bool kerb = ln == lanes - 1; float spot = q + kerb;
                float h0 = alongZ ? roadHalfZ(k) : stopHalfX(k), h1 = alongZ ? roadHalfZ(k2) : stopHalfX(k2);
                int knd = alongZ ? 0 : (k2 & 63) == 33 ? 1 : (k & 63) == 33 ? 2 : 0;       // nobody stops mid-bridge
                float from = (k - ax) * PITCH - sd * (h0 + STOP + spot * CAR_GAP), to = (k2 - ax) * PITCH - sd * (h1 + STOP + spot * CAR_GAP);
                float along = lerp(from, to, legProgress(cyc, LAG * spot + (kerb ? KERB_LAG : 0), knd, brake));
                uint car = (uint)((k - sd * nCyc) & 4095);  // stays with the same car as it moves on
                float3 cr = h3(uint3(car * 8u + (uint)q, asuint(ln0) * 2u + alongZ, (uint)ln * 2u + (sd > 0) + seed + 300u));
                float off = laneOffset(half_, ln) * (alongZ ? -sd : sd);         // keep right
                dir = (alongZ ? float3(0, 0, 1) : float3(1, 0, 0)) * sd;
                p = alongZ ? float3(off, 1, along) : float3(along, 1, off);
                bool inTunnel = !alongZ && !boulevard(cell.y) && abs(((cell.x & 63) - 33) * PITCH + along) < 82;  // small roads duck under the river
                col = vehicle(vehicleType(frac(cr.z * 7)), cr.z, rr, ball * 0.7, dir, cellToView(cell, p), brake, p) * (cr.y < (lanes > 1 ? 0.45 : 0.34)) * !inTunnel * (lanes > 1 ? 3.6 : 1.5);
            }
        }
        size = 0.06;
    } else if (water && cat < 0.985) {
        // ---- river, boats and bridges ----
        float lx = a.y * PITCH, x = ((cell.x & 63) - 33) * PITCH + lx;     // x from mid river, -96..96
        float xl = -96 + 23, xr = 96 - 11, kind = b.x;
        if (bridge && kind < 0.5) {
            bool big = lineX(cell.y) != L_NONE; float FLYX_Y = lineY(lineX(cell.y), false); float zs = (b.y < 0.5 ? -1 : 1) * (big ? 9.0 : 12.0), ax = abs(x), sel = b.z, y = 0;
            float3 steel = paletteEdge(0.2); float bright = 1;
            bool arch = !big && cellHash(int2(cell.x >> 6, cell.y), 91).x < 0.4;
            float deck = big ? FLYX_Y : 0;
            if (sel < 0.25) { y = deck - 0.4; bright = 0.7; if (frac(lx / 12) < 0.08) { y += 1; bright = 5; } }       // deck edge and lamps
            else if (big) {                             // one great pylon, fans of stays
                if (sel < 0.45) { if ((cell.x & 63) == 33) lx = ball.x * 0.9; else lx = PITCH + ball.x * 0.9; y = lerp(WATER_Y, 150, a.z); zs *= 1 - 0.75 * saturate((y - 30) / 120); bright = 1.3; }
                else { float i = floor(a.z * 10), f = e1.x; float side = (cell.x & 63) == 33 ? 1 : -1; x = side * f * (i + 1) * 9; lx = x - ((cell.x & 63) - 33) * PITCH; y = lerp(146 - 6 * (9 - i), deck, f); zs *= lerp(0.3, 1, f); bright = 0.9; }
            } else if (arch) {
                float cy = 52 * (1 - (x / 92) * (x / 92));
                if (sel < 0.62) { y = cy + ball.x * 0.7; bright = 1.5; } else { lx = (floor(lx / 8) + 0.5) * 8; x = ((cell.x & 63) - 33) * PITCH + lx; y = 52 * (1 - (x / 92) * (x / 92)) * a.z; bright = 0.5; }
            } else {                                    // suspension bridge
                float cy = ax < 52 ? 6 + 62 * (ax / 52) * (ax / 52) : 68 * saturate(1 - (ax - 52) / 42);
                if (sel < 0.5) { y = cy + ball.x * 0.3; bright = 1.3; }
                else if (sel < 0.72) { lx = (floor(lx / 6) + 0.5) * 6; ax = abs(((cell.x & 63) - 33) * PITCH + lx); cy = ax < 52 ? 6 + 62 * (ax / 52) * (ax / 52) : 68 * saturate(1 - (ax - 52) / 42); y = cy * a.z; bright = 0.4; }
                else { lx = ((cell.x & 63) == 33 ? 52 : PITCH - 52) + (e1.y < 0.5 ? -1.6 : 1.6); y = lerp(WATER_Y, 76, a.z); bright = 1.6; if (e1.z < 0.25) { zs *= ball.y; y = e1.x < 0.5 ? 40 : 74; } }
            }
            p = float3(lx, y, zs) + ball * 0.12; col = steel * bright * 1.5;
        } else if (kind > 0.93) {                       // boats, keeping right, slow
            float sd = b.y < 0.5 ? -1 : 1, s = a.z - sd * signal.w; int slot = (cell.y + (int)floor(s) - (int)(sd * signal.z)) & 4095;
            float3 br = h3(uint3((uint)slot, asuint(cell.x >> 6), sd > 0 ? 71u : 72u));
            float want = -sd * (16 + 30 * br.z), ln = 9 + 14 * br.y; float2 hull = float2((e1.x - 0.5) * 5, (e1.y - 0.5) * 2 * ln);
            hull.x *= saturate((ln - abs(hull.y)) / 6);
            p = float3(want - ((cell.x & 63) - 33) * PITCH + hull.x, WATER_Y + 1 + 3.5 * e1.z * (abs(hull.y) < ln * 0.5), (floor(s) + 0.5 + sd * signal.w) * PITCH + hull.y);
            col = lerp(pal[P_WARM].rgb, pal[P_HEAD].rgb, br.x) * (br.x < 0.6) * 0.9;
        } else if (kind > 0.86) {                       // embankment lights
            bool left = (cell.x & 63) == 32; float z = a.z * PITCH; float lamp = frac(z / 12);
            p = float3(left ? 23 : 85, lamp < 0.1 ? 4 : 0, z) + ball * 0.3; col = lamp < 0.1 ? pal[P_WARM].rgb * 5 : pal[P_EDGE].rgb * 0.8;
        } else {
            x = lerp(xl, xr, ((cell.x & 63) - 32 + a.y) * 0.5); lx = x - ((cell.x & 63) - 33) * PITCH;
            float fl = ((cell.y & 31) + a.z) / 32, str = sin(x * 0.16 + 2.2 * sin(fl * TAU * 6 + x * 0.03) + 3 * sin(fl * TAU * 2));
            float run = frac(fl * 16 - scroll(0.05) + 0.25 * sin(x * 0.07) + b.y * 0.1);
            p = float3(lx, WATER_Y + 0.5, a.z * PITCH); size = 0.5;
            col = paletteEdge(0.5 - 0.5 * str) * (0.10 + 1.3 * pow(saturate(str), 4) * (0.25 + run * run));
        }
    } else if (cat < 0.955) {
        // ---- ground ----
        int lz = lineZ(cell.x), lx = lineX(cell.y);
        if (park && a.x < 0.70) {           // park: canopies of light round a pond
            float3 tr = h3(uint3((uint)(g.x * 22), asuint(cell.x), asuint(cell.y) + seed));
            p = float3(0, 1, 0); p.xz = 26 + 46 * tr.xy + ball.yz * (3 + 3 * tr.z); p.y = 3 + 7 * b.z;
            col = lerp(pal[P_MISTHIGH].rgb, pal[P_COOL].rgb, b.z) * 0.24;
        } else if (b.x < 0.35 && (lz != L_NONE || lx != L_NONE)) {      // decks, beams, tubes and what holds them up
            bool alongZ = lz != L_NONE && (lx == L_NONE || b.y < 0.5); int kind = alongZ ? lz : lx;
            float w = lineHalf(kind, alongZ), y = lineY(kind, alongZ), al = a.z * PITCH, o = (e1.x < 0.5 ? -1 : 1) * w; bool road = kind == L_FLYOVER;
            col = paletteEdge(0.3) * (road ? 0.9 : 0.45);
            if (kind == L_TUBE) {                       // glass tube with accelerator rings
                float an = e1.y * TAU; o = 3.2 * cos(an); float yy = y + 3.2 * sin(an);
                if (b.z < 0.2) { al = (floor(a.z * 4) + 0.5) * 24 + ball.y * 0.5; o = ball.x * 0.5; yy = (y - 3) * e1.y; }
                else if (b.z < 0.75) { al = (floor(a.z * 8) + 0.5) * 12 + ball.y * 0.2; col = pal[P_COOL].rgb * (0.5 + 2.5 * pow(frac((al / PITCH + (cell.y & 3)) * 0.25 - scroll(0.21)), 8)); }
                else col *= 0.35;
                y = yy;
            } else if (b.z < 0.3) {                     // pillars; gantries for the hanging line
                al = (floor(a.z * 4) + 0.5) * 24 + ball.y * 0.8; float t = e1.y;
                if (kind == L_HANGING) { bool arm = e1.z < 0.35; o = arm ? (t * 2 - 1) * 6 : (b.x < 0.17 ? -6 : 6) * lerp(1.25, 1, t); y = arm ? y + 2.5 : (y + 2.5) * t; }
                else if (kind == L_MAGLEV) { o = (e1.x < 0.5 ? -1 : 1) * lerp(6, 1.5, t); y *= t; }
                else { o = ball.x * 0.8; y *= t; }
                col *= 0.9;
            } else if (b.z < 0.45 && road) { al = (floor(a.z * 6) + 0.5) * 16 + ball.y * 0.4; y += 3; col = pal[P_WARM].rgb * 3; }
            else if (kind == L_HANGING) { o = ball.x * 0.8; y += e1.z < 0.5 ? 0 : 2; }
            else { y += e1.z < 0.5 ? 0.5 : -1; if (kind == L_MAGLEV) col = pal[P_EDGE].rgb * (0.4 + 2 * pow(frac(((cell.x & 7) + a.z) * 0.125 - scroll(0.09)), 14)); }
            p = alongZ ? float3(o, y, al) : float3(al, y, o);
        } else {
            bool alongZ = b.y < 0.55;
            float half_ = alongZ ? roadHalfX(cell.x) : roadHalfZ(cell.y), al = a.z * PITCH, side = b.x * 977 % 1 < 0.5 ? -1 : 1;
            float cross_ = alongZ ? roadHalfZ(cell.y) : roadHalfX(cell.x);
            float sel = b.z;
            if (sel < 0.25) {                           // lamp posts
                al = (floor(a.z * 4) + 0.5) * 24; float2 o = ball.xy * 0.6;
                p = float3(side * half_ + o.x, 7 + o.y, al + ball.z * 0.6); col = pal[P_WARM].rgb * 2.0;
            } else if (sel < 0.37) {                    // traffic signals, telling the truth
                bool go = ((cell.x + cell.y + (int)signal.x) & 1) == (alongZ ? 0 : 1);
                float3 c = !go ? float3(1, 0.06, 0.04) : signal.y > HALF - 3.5 ? float3(1, 0.55, 0.05) : float3(0.1, 1, 0.45);
                p = float3(side * (half_ + 0.5), 6, (e1.y < 0.5 ? -1 : 1) * (cross_ + 1.5)) + ball * 0.45; col = c * 1.3;
            } else if (sel < 0.72) {                    // kerbs, stop lines and lane dashes
                if (e1.x < 0.6) p = float3(side * half_, 0.3, al);
                else if (e1.x < 0.7) p = float3((e1.y * 2 - 1) * half_, 0.2, e1.z < 0.5 ? cross_ + 3 : -cross_ - 3);
                else { p = float3(half_ > 10 ? floor(e1.y * 5 - 2) * half_ * 0.25 : 0, 0.2, al); col = -0.15 * pal[P_EDGE].rgb * (frac(al / 8) < 0.5); }
                col += pal[P_EDGE].rgb * 0.38; col = max(col, 0);
                if (abs(p.z) < cross_ || p.z > PITCH - (alongZ ? roadHalfZ(cell.y + 1) : roadHalfX(cell.x + 1))) col = 0;   // open junctions
            } else if (sel < 0.78 && !park) {                // vending, kiosks, steam grates at the kerb
                float3 kr = h3(uint3((uint)(a.z * 9), asuint(cell.x) * 2u + alongZ, asuint(cell.y) + seed + 41u));
                p = float3(side * (half_ + 1.6) + ball.x * 0.6, 1.2 + ball.y, (floor(a.z * 9) + kr.x) / 9 * PITCH + ball.z * 1.5); col = accent(kr.y) * (kr.z < 0.5) * 1.6;
            } else {                                    // road surface, pulses running beneath
                int lineNo = alongZ ? cell.x : cell.y, run = alongZ ? cell.y : cell.x;
                float3 lr = h3(uint3(asuint(lineNo), alongZ, seed + 55u));
                float ph = frac((((run & 15) + a.z) / 16.0) * (lr.x < 0.5 ? 1 : -1) - scroll(0.045 + 0.03 * lr.y) + lr.z);
                float pulse = pow(ph, 24) * (lr.y > 0.6);
                p = float3((e1.y * 2 - 1) * half_, 0.2, al); col = pal[P_WARM].rgb * 0.07 + pal[P_EDGE].rgb * pulse * 2.0;
            }
            if (!alongZ) p = p.zyx;
        }
        col *= 1.5;
    } else if (b.x < 0.40 && ((cell.x & 3) == 0 || boulevard(cell.y))) {
        // ---- sky lanes: craft stacked above the avenues, well clear of the towers ----
        bool alongZ = (cell.x & 3) == 0 && (!boulevard(cell.y) || b.y < 0.5); int lineNo = alongZ ? cell.x : cell.y, axis = alongZ ? cell.y : cell.x;
        uint li = (uint)(a.y * 4) & 3; bool fwd = frac(a.y * 4) < 0.5; uint ti = li + (fwd ? 4 : 0);
        float s = a.z * 6 - traffic[ti].y; int slot = (axis * 6 + (int)floor(s) - (int)traffic[ti].x) & 4095;
        float3 cr = h3(uint3((uint)slot, asuint(lineNo) * 2u + alongZ, 90u + ti + seed)), lr = h3(uint3(asuint(lineNo), alongZ, seed + 91u));
        float along = (floor(s) + 0.5 + traffic[ti].y) * 16, off = (fwd ? 1 : -1) * (5 + 3.5 * li) * (alongZ ? -1 : 1), y = (alongZ ? 72 : 112) + 22 * lr.x + 7 * li + 2 * osc(0.2, cr.x * 40);
        float3 dir = (alongZ ? float3(0, 0, 1) : float3(1, 0, 0)) * (fwd ? 1 : -1); p = alongZ ? float3(off, y, along) : float3(along, y, off);
        col = vehicle(cr.z > 0.93 ? V_PATROL : cr.z > 0.8 ? V_VAN : V_CAR, frac(cr.z * 9), e1, ball * 0.8, dir, cellToView(cell, p), 0, p) * (cr.y < 0.3) * 10; size = 0.1;
    } else if (b.x > 0.72 && ((cell.x & 15) == 8 || river)) {
        // ---- airships cruising along the avenues and the river, screens aglow ----
        float tr = (cell.x & 31) == 8 ? 1 : -1, rel = ((cell.y & 7) + a.z) / 8 - tr * frac((fmod(signal.z, 8) + signal.w) / 8); int slot = (cell.y >> 3) + (int)floor(rel) - (int)(tr * floor(signal.z / 8));
        float z = (frac(rel) - 0.5) * 8 * PITCH, t = z / 42, rr = 10.5 * sqrt(max(1 - t * t, 0)) * (tr * t < 0 ? 0.85 + 0.15 * (1 - abs(t)) : 1); float3 sr = h3(uint3((uint)(slot & 511), asuint(cell.x >> 1), seed + 95u));
        bool on = abs(t) < 1 && sr.x < 0.34; float an = b.y * TAU, y = 178 + 30 * sr.y; float2 c = float2(cos(an), sin(an));
        p = float3((river ? ((cell.x & 63) == 33 ? 0 : PITCH) : 0) + rr * c.x, y + rr * c.y, a.z * PITCH); col = paletteEdge(0.4) * (0.25 + 1.3 * (frac(an / TAU * 10) < 0.06));
        if (abs(c.x) > 0.55 && abs(t) < 0.55) col = accent(sr.z) * 3.5 * signage(float2(t * 0.9 * sign(c.x) + 0.5, c.y * 0.6 + 0.5), 3.2, uint3(asuint(cell.x), (uint)slot & 511u, seed), sr.z);
        else if (c.y < -0.97 && abs(t) < 0.25) { p.y -= 2.5; col = pal[P_WARM].rgb * 9; }
        col *= on * 60;
    } else {
        // ---- flocks of light spiralling up off a rooftop ----
        float3 f = cellHash(cell, 77);
        float life = frac(scroll(0.022) + f.y);
        float on = (f.x < 0.14) * smoothstep(0, 0.12, life) * (1 - smoothstep(0.6, 1, life));
        float strand = g.x, t = saturate(life * 1.3 - strand * 0.3);
        float ang = f.z * TAU + t * 9 + strand * 5, rad = 8 + 55 * t;
        p = float3(48 + cos(ang) * rad, 30 + 190 * t, 48 + sin(ang) * rad) + ball * ball * ball * (10 + 60 * t) + 6 * float3(osc(0.21, b.x * 60), osc(0.17, b.y * 60), osc(0.19, b.z * 60));
        col = lerp(pal[P_HEAD].rgb, pal[P_EDGE].rgb, b.y) * on * 1.6; size = 0.5;
        // other blocks contribute faint drifting dust instead
        if (f.x >= 0.14) { p = float3(a.y * 96, 20 + 170 * b.y, a.z * 96) + 12 * float3(osc(0.06, b.z * 50), osc(0.05, g.x * 50), osc(0.07, g.y * 50)); col = pal[P_MISTHIGH].rgb * 0.10; size = 1; }
    }

    if (mt >= 0) col *= 0.2;        // these blocks carry 5x the motes (kMegaGain)

    // ---- dispersal: motes wander off when their building is not fully gathered ----
    float loose = pow(saturate(1 - cond), 1.4);
    float3 wander = float3(osc(0.16, g.x * 50), 0.4 + 0.7 * b.z + 0.3 * osc(0.13, g.y * 50), osc(0.19, g.z * 50));
    p += wander * loose * 42 * (0.3 + a.y);
    p += 0.08 * float3(osc(0.5, a.y * 90), osc(0.43, a.z * 90), osc(0.57, b.z * 90));
    size += loose * (0.4 + 2.2 * b.y);
    col = lerp(col, dot(col, 0.33) * pal[P_COOL].rgb * 0.5 + col * 0.12, loose);     // dispersed light cools and dims

    float3 v = bend(cellToView(cell, p));
    float z = dot(v, camFwd.xyz);
    if (z < 12 || dot(col, 1) < 1e-4) return;
    float2 ndc = float2(dot(v, camRight.xyz) / camRight.w, -dot(v, camUp.xyz) / camUp.w) / z;
    float2 px = (ndc * 0.5 + 0.5) * res;

    // occlusion is soft: hidden motes still whisper through
    float2 oc = ndc * 0.5 + 0.5;
    if (any(oc < 0) || any(oc >= 1)) { oc = saturate(oc); }
    uint ow, oh; occ.GetDimensions(ow, oh);
    float oz = camFwd.w / max(occ[min(uint2(oc * float2(ow, oh)), uint2(ow, oh) - 1)], 1e-6);
    float vis = lerp(1, 0.02, saturate((z - oz - 1.2 - z * 0.004) / 3));

    // thin lens: softness in pixels from focus distance and mote size
    float coc = 0.3 + abs(1 - 420 / z) * 0.5 + max(0, 120 / z - 0.9) * 4 + size * focalPx / z * 0.5;
    coc *= res.y / 1440 ; coc += swell * 1.5;
    float2 j = float2(g.y, frac(b.z * 571.0 + a.z * 313.0));
    float2 disk = sqrt(j.x) * float2(cos(j.y * TAU), sin(j.y * TAU));
    px += disk * coc + (h3(uint3(id, frameId, 3)).xy - 0.5);

    float fade = smoothstep(12, 70, z) * (1 - smoothstep(1500, 2150, length(v.xz)));
    float3 e = col * vis * fade * job.invN * focalPx * focalPx / (z * z) * FIX;

    float lr = coc + (b.y - 0.5) * 2;       // dithered choice of layer
    uint sh = lr > 14 ? 4 : lr > 4.5 ? 2 : 0;
    int2 ip = int2(floor(px)) >> sh;
    int2 dim = (int2(res) + (1 << sh) - 1) >> sh;
    if (any(ip < 0) || any(ip >= dim)) return;
    e /= float(1u << (2 * sh));
    uint3 q = uint3(e + h3(uint3(id, frameId, 9)));         // stochastic rounding
    uint at = (ip.y * dim.x + ip.x) * 3;
    if (sh == 0)      { InterlockedAdd(layer0[at], q.x); InterlockedAdd(layer0[at + 1], q.y); InterlockedAdd(layer0[at + 2], q.z); }
    else if (sh == 2) { InterlockedAdd(layer1[at], q.x); InterlockedAdd(layer1[at + 1], q.y); InterlockedAdd(layer1[at + 2], q.z); }
    else              { InterlockedAdd(layer2[at], q.x); InterlockedAdd(layer2[at + 1], q.y); InterlockedAdd(layer2[at + 2], q.z); }
}
