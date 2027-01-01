// Shared by everything drawn as motes. Every mote is a pure function of (block, index, seed, time).
// One thread group = one job = a run of motes belonging to one block.
#include "common.hlsli"
struct Job { uint cell, start; float energy; uint pad; };      // energy = light carried by each mote
StructuredBuffer<Job> jobs : register(t0);
Texture2D<float> occ : register(t1);
StructuredBuffer<Cell> cells : register(t2);
StructuredBuffer<PartRec> parts : register(t3);
StructuredBuffer<float2> cdf : register(t4);
RWStructuredBuffer<uint> layer0 : register(u0);     // full res
RWStructuredBuffer<uint> layer1 : register(u1);     // 1/4
RWStructuredBuffer<uint> layer2 : register(u2);     // 1/16
static const float FIX = 4096;

struct Mote { int2 cell; uint id, first; float energy; float3 a, b, g, ball, e1; };    // first = the block's first part; the rest are randoms
Mote begin(uint group, uint gi, uint salt) {
    Job job = jobs[group]; Cell C = cells[job.cell]; setPath(C);
    Mote m; m.cell = C.id; m.id = job.start + gi; m.first = job.cell * SLOTS; m.energy = job.energy;
    uint3 key = uint3(asuint(m.cell.x) * 73856093u ^ asuint(m.cell.y), m.id, seed + salt);
    m.a = h3(key); m.b = h3(key ^ 0x9E3779B9u); m.g = h3(key + 0x51ED270Bu); m.ball = m.g * 2 - 1; m.e1 = h3(key + 0x2545F491u);
    return m;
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

// Add one mote at p (block space). size = extra world-space softness, cond = how gathered its building is.
void splat(Mote m, float3 p, float3 col, float size, float cond) {
    float3 a = m.a, b = m.b, g = m.g;
    float loose = pow(saturate(1 - cond), 1.4);
    float3 wander = float3(osc(0.16, g.x * 50), 0.4 + 0.7 * b.z + 0.3 * osc(0.13, g.y * 50), osc(0.19, g.z * 50));
    p += wander * loose * 42 * (0.3 + a.y);
    p += 0.08 * saturate(length(cellToView(m.cell, p)) / 300 - 0.15) * float3(osc(0.5, a.y * 90), osc(0.43, a.z * 90), osc(0.57, b.z * 90));
    size += loose * (0.4 + 2.2 * b.y);
    col = lerp(col, dot(col, 0.33) * pal[P_COOL].rgb * 0.5 + col * 0.12, loose);     // dispersed light cools and dims

    float3 v = bend(cellToView(m.cell, p));
    float z = dot(v, camFwd.xyz);
    if (z < 12 || dot(col, 1) < 1e-4) return;
    float2 ndc = float2(dot(v, camRight.xyz) / camRight.w, -dot(v, camUp.xyz) / camUp.w) / z;
    float2 px = (ndc * 0.5 + 0.5) * res;

    // occlusion is soft: hidden motes still whisper through
    float2 oc = ndc * 0.5 + 0.5;
    if (any(oc < 0) || any(oc >= 1)) { oc = saturate(oc); }
    uint ow, oh; occ.GetDimensions(ow, oh);
    float oz = camFwd.w / max(occ[min(uint2(oc * float2(ow, oh)), uint2(ow, oh) - 1)], 1e-6);
    float vis = lerp(1, 0.02 * saturate(oz / 250 - 0.2), saturate((z - oz - 1.2 - z * 0.004) / 3));

    // thin lens: softness in pixels from focus distance and mote size
    float coc = 0.3 + abs(1 - lerp(420, 170, lowPass) / z) * 0.5 + max(0, lerp(120, 30, lowPass) / z - 0.9) * 4 + size * focalPx / z * 0.5;
    coc *= res.y / 1440 ; coc += swell * 1.5;
    float2 j = float2(g.y, frac(b.z * 571.0 + a.z * 313.0));
    float2 disk = sqrt(j.x) * float2(cos(j.y * TAU), sin(j.y * TAU));
    px += disk * coc + (h3(uint3(m.id, frameId, 3)).xy - 0.5);

    float fade = smoothstep(12, lerp(70, 26, lowPass), z) * (1 - smoothstep(1500, 2150, length(v.xz)));
    float3 e = col * vis * fade * m.energy * focalPx * focalPx / (z * z) * FIX;

    float lr = coc + (b.y - 0.5) * 2;       // dithered choice of layer
    uint sh = lr > 14 ? 4 : lr > 4.5 ? 2 : 0;
    int2 ip = int2(floor(px)) >> sh;
    int2 dim = (int2(res) + (1 << sh) - 1) >> sh;
    if (any(ip < 0) || any(ip >= dim)) return;
    e /= float(1u << (2 * sh));
    uint3 q = uint3(e + h3(uint3(m.id, frameId, 9)));         // stochastic rounding
    uint at = (ip.y * dim.x + ip.x) * 3;
    if (sh == 0)      { InterlockedAdd(layer0[at], q.x); InterlockedAdd(layer0[at + 1], q.y); InterlockedAdd(layer0[at + 2], q.z); }
    else if (sh == 2) { InterlockedAdd(layer1[at], q.x); InterlockedAdd(layer1[at + 1], q.y); InterlockedAdd(layer1[at + 2], q.z); }
    else              { InterlockedAdd(layer2[at], q.x); InterlockedAdd(layer2[at + 1], q.y); InterlockedAdd(layer2[at + 2], q.z); }
}
