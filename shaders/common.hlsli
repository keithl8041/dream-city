// Shared constants, hashing/noise and the procedural city layout.
// World units are metres. Camera travels along +X, Y is up. Everything is relative to
// the camera's current block (camCell) so precision never degrades.
cbuffer Frame : register(b0) {
    float4 camRight;            // xyz, w = tan(half horizontal fov)
    float4 camUp;               // xyz, w = tan(half vertical fov)
    float4 camFwd;              // xyz, w = near plane
    float4 camPos;              // xyz relative to camCell origin, w = time wrapped to TWRAP
    float4 prevRight, prevUp, prevFwd, prevPos;
    int2   camCell; uint seed; uint frameId;
    float2 res; float2 worldWrap;   // camCell origin in metres, modulo NOISE_WRAP
    float  swell, dt, intro, focalPx;
    float  histKeep, hueRate, lowPass, pad0;    // lowPass = 1 during a low pass between the towers
    float4 pal[8];              // see P_* below
    float4 traffic[8];          // x = whole car slots travelled (mod 4096), y = fraction
    float4 signal;              // x = signal half-cycle number (mod 4096), y = seconds into it, z/w = boat slots
    float4 trains[8];           // eight track speeds: x = whole 16-block slots travelled, y = fraction
};
cbuffer PassInfo : register(b1) { float2 srcSize; float2 dstSize; };

#define P_SKY 0
#define P_MISTLOW 1             // w = density
#define P_MISTHIGH 2            // w = brightness
#define P_WARM 3
#define P_COOL 4
#define P_EDGE 5
#define P_HEAD 6
#define P_TAIL 7

static const float PITCH = 96.0;    // block spacing
static const float TWRAP = 1800.0;
static const float TAU = 6.2831853;

uint3 pcg3(uint3 v) {
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return v;
}
float3 h3(uint3 v) { return (pcg3(v) >> 8) * (1.0 / 16777216.0); }
float3 cellHash(int2 c, uint k) { return h3(uint3(asuint(c.x), asuint(c.y), seed + k * 7919u)); }

// Oscillators/scrollers whose rates are rounded so they loop seamlessly at TWRAP.
float osc(float w, float ph) { return sin(camPos.w * round(w * TWRAP / TAU) * (TAU / TWRAP) + ph); }
float scroll(float cyclesPerSec) { return frac(camPos.w * round(cyclesPerSec * TWRAP) / TWRAP); }

float cellNoise(int2 c, int sh, uint k) {   // smooth noise over blocks
    int2 b = c >> sh; float2 f = (c - (b << sh)) / float(1 << sh); f = f * f * (3 - 2 * f);
    return lerp(lerp(cellHash(b, k).x, cellHash(b + int2(1, 0), k).x, f.x),
                lerp(cellHash(b + int2(0, 1), k).x, cellHash(b + 1, k).x, f.x), f.y);
}

// ---- city layout ----
// Road lines sit on block boundaries: line i runs along Z at x = i*PITCH, line j along X at z = j*PITCH.
bool isRiver(int cx) { return (cx & 63) == 32 || (cx & 63) == 33; }     // two blocks wide, flowing along Z
bool boulevard(int j) { return (uint)j % 5u == 0; }         // wide X roads; these bridge the river
float roadHalfX(int i) { return (i & 63) == 33 ? 0.0 : (i & 3) == 0 ? 19.0 : 7.0; }     // no road in mid river
float roadHalfZ(int j) { return boulevard(j) ? 12.0 : 6.0; }

// Elevated lines. Every level has its own height, so nothing crosses on the flat.
#define L_NONE 0
#define L_FLYOVER 1
#define L_TRAIN 2       // commuter train on a viaduct
#define L_HANGING 3     // suspended monorail, cars hang under the beam
#define L_TUBE 4        // vacuum tube with pods
#define L_MAGLEV 5      // long, fast, high
// Only some avenues and boulevards carry one, in no particular pattern.
int lineZ(int i) {
    if ((i & 3) != 0) return L_NONE;
    float r = cellHash(int2(i, 0), 90).x; return r < 0.46 ? L_NONE : r < 0.62 ? L_FLYOVER : r < 0.76 ? L_TRAIN : r < 0.89 ? L_HANGING : L_TUBE;
}
int lineX(int j) {
    if (!boulevard(j)) return L_NONE;
    float r = cellHash(int2(0, j), 91).x; return r < 0.45 ? L_NONE : r < 0.72 ? L_FLYOVER : L_MAGLEV;
}
float lineY(int kind, bool alongZ) { return kind == L_TRAIN ? 12.0 : kind == L_HANGING ? 21.0 : kind == L_TUBE ? 10.0 : kind == L_MAGLEV ? 34.0 : alongZ ? 15.0 : 27.0; }
float lineHalf(int kind, bool alongZ) { return kind == L_FLYOVER ? (alongZ ? 9.0 : 8.0) : kind == L_TUBE ? 3.2 : kind == L_HANGING ? 2.4 : 2.8; }
static const float WATER_Y = -9;

// Everything built is a set of oriented, optionally tapered boxes or cylinders.
struct Part {
    float3 c, h, ax, az; float taper, top; float3 rnd;
    float round;    // 1 = cylinder of radius h.x
    int lat;        // exposed structure: 0 none, 1 diagrid, 2 mega-bracing, 3 bare frame
    int win;        // 0 blank, 1 offices, 2 sparse industrial, 3 neon sign, 4 glasshouse, 5 hangar bays, 6 painted freight
    bool solid;
};
float3 partPoint(Part p, float3 l) {        // l in -1..1
    float s = lerp(1, p.taper, l.y * 0.5 + 0.5);
    return p.c + p.ax * (l.x * p.h.x * s) + cross(p.az, p.ax) * (l.y * p.h.y) + p.az * (l.z * p.h.z * s);
}
Part box(float3 c, float3 h, float yaw) {
    Part p; p.c = c; p.h = h; p.taper = 1; p.top = 0; p.rnd = 0; p.round = 0; p.lat = 0; p.win = 1; p.solid = true;
    p.ax = float3(cos(yaw), 0, sin(yaw)); p.az = float3(-sin(yaw), 0, cos(yaw)); return p;
}
Part cyl(float3 c, float r, float hh, float taper) { Part p = box(c, float3(r, hh, r), 0); p.round = 1; p.taper = taper; return p; }

static const uint NPARTS = 24;

// Wall and roof types, drawn in detail up close (detail.hlsl) and hinted at from afar (structure.hlsl).
#define W_NONE 0
#define W_MULLION 1
#define W_BALCONY 2
#define W_FIN 3
#define W_LEDGE 4
#define W_PIPE 5
#define W_STAIR 6
#define W_BAY 7
#define W_LOUVRE 8
#define W_CRATE 9       // brise-soleil
#define W_CORE 10       // service shafts
#define W_PLATE 11
#define R_NONE 0
#define R_HELIPAD 1
#define R_FANS 2
#define R_DISH 3
#define R_POOL 4
#define R_SOLAR 5
#define R_TANK 6
#define R_BAR 7
#define R_GARDEN 8

// ---- landmarks: one per 4x4 blocks, most of the time. Placement is mirrored by megaAt() in renderer.cpp ----
#define M_TWIST 0
#define M_DIAMOND 1
#define M_RING 2
#define M_HELIX 3
#define M_CANTILEVER 4
#define M_SPHERE 5
#define M_ARCH 6
#define M_ELEVATOR 7
#define M_PYRAMID 8
#define M_LAUNCH 9
#define M_HYPER 10
// rare places: you come across one every few minutes
#define M_PORT 11       // only on the river bank
#define M_STADIUM 12
#define M_FAIR 13
#define M_DOCK 14       // a starship being built
// One visible block, and where the flight path crosses it. Set per block before asking about its layout:
// the path is kept clear of anything tall.
struct Cell { int2 id; float3 path; uint pad; };    // path = lowest and highest z (from the block's origin), lowest height
static float3 gPath; static float gClear;           // gClear = metres from the block's middle to the path
void setPath(Cell c) { gPath = c.path; gClear = max(0, max(c.path.x - 48, 48 - c.path.y)); }
int megaType(int2 cell) {
    uint3 u = pcg3(uint3(asuint(cell.x >> 2), asuint(cell.y >> 2), seed + 324679u)) >> 8;
    bool on = (uint)(cell.x & 3) == (u.x & 3) && (uint)(cell.y & 3) == (u.y & 3) && (u.z & 255) < 225 && !isRiver(cell.x);
    if (!on) return -1;
    uint r = (u.z >> 8) % 100u;
    bool bank = (cell.x & 63) == 31 || (cell.x & 63) == 34, rare = r >= 96 && r < 99;
    if (gClear <= (!bank && !rare && r >= 14 && (r - 14) % 9u == 2 ? 122.0 : 87.0)) return -1;     // all of this is mirrored by megaAt()
    if (bank && (u.x >> 8) % 10u < 8) return M_PORT;
    if (rare && !bank) return M_STADIUM + (r - 96);
    if (r < 4) return M_ELEVATOR;
    if (r < 14) return M_LAUNCH;
    r = (r - 14) % 9u; return r < 7 ? (int)r : r == 7 ? M_PYRAMID : M_HYPER;
}
uint megaParts(int t) {        // at most FIXED
    static const uint n[15] = {38, 40, 44, 51, 32, 50, 41, 52, 34, 36, 50, 58, 60, 35, 45}; return n[t];
}
float2 blockMid(int2 cell) {
    return (float2(roadHalfX(cell.x), roadHalfZ(cell.y)) + PITCH - float2(roadHalfX(cell.x + 1), roadHalfZ(cell.y + 1))) * 0.5;
}
// Launch pads run a three minute cycle. x = rocket height above the pad, y = visibility, z = seconds since ignition
float3 launchState(int2 cell) {
    float s = frac(scroll(1.0 / 180) + cellHash(cell, 52).x) * 180, t = s - 150;
    return float3(t > 2 ? 5.5 * (t - 2) * (t - 2) : 0, smoothstep(22, 45, s), t);
}

static uint gWall, gRoof;       // wall and roof type of the landmark part just made, set by megaPart()
void dress(uint wall, uint roof) { gWall = wall; gRoof = roof; }
Part bar(float3 c, float3 along, float3 side, float3 h) { Part p = box(c, h, 0); p.ax = along; p.az = side; p.win = 0; return p; }     // any orientation
Part slab(float3 c, float3 h, float yaw) { Part p = box(c, h, yaw); p.win = 0; return p; }
Part disc(float3 c, float r, float hh) { Part p = cyl(c, r, hh, 1); p.win = 0; return p; }

// Landmarks are machines: whatever is heavy is visibly carried, or visibly floats.
Part megaPart(int2 cell, int type, uint k) {
    float3 r = cellHash(cell, 50), q = cellHash(cell, 51);
    float2 m = blockMid(cell); float f = (k + 0.5) / 24.0, yaw0 = floor(r.y * 2) * 1.5707963, sg = q.x < 0.5 ? -1 : 1, H;
    Part p = box(0, 0, 0); dress(W_NONE, R_NONE);
    if (type == M_TWIST) {          // diagrid tube, heaviest at the base, with plant levels between collars and an open crown
        H = 300 + 130 * r.x; float turn = sg * (1.0 + 1.2 * r.z);
        if (k < 24) {
            float w = 26 * (1 - 0.6 * f); bool plant = k % 6 == 5 && k < 23; if (plant) w *= 0.84;
            p = box(float3(m.x, H * f, m.y), float3(w, H / 48, w), turn * f); p.lat = 1; if (plant) { p.win = 0; dress(W_LOUVRE, 0); } else dress(W_FIN, k == 23 ? R_HELIPAD : 0);
        } else if (k < 30) { uint s = 6 * ((k - 24) >> 1) + 5 + (k & 1); float g = s / 24.0, w = 26 * (1 - 0.6 * g) * 1.07; p = slab(float3(m.x, H * g, m.y), float3(w, 0.8, w), turn * g); }
        else if (k < 34) { float a = (k - 30) * 1.5707963 + 0.785 + turn, w = 26 * 0.4 * 1.3; p = slab(float3(m.x + w * cos(a), H + 9, m.y + w * sin(a)), float3(2.2, 15, 0.7), a); p.taper = 0.35; }
        else if (k == 34) p = disc(float3(m.x, H + 15, m.y), 11, 0.6);
        else if (k == 35) { p = cyl(float3(m.x, H + 26, m.y), 1.1, 26, 0.1); p.win = 0; }
        else if (k == 36) { p = box(float3(m.x, 4.5, m.y), float3(33, 4.5, 33), 0); dress(W_LEDGE, R_GARDEN); }
        else { p = box(float3(m.x, 12, m.y), float3(28.5, 3, 28.5), 0); dress(W_CRATE, R_POOL); }
        p.top = H;
    } else if (type == M_DIAMOND) { // floats: ground emitter, receiver plate, plated hull with hangars round its waist
        float y0 = 5 * osc(0.12, q.y * 9), yaw = 0.785 * r.z + camPos.w * (TAU * 6 / TWRAP) * sg;
        if (k == 23) { p = cyl(float3(m.x, 4, m.y), 25, 4, 0.8); p.win = 0; }
        else if (k == 22) { p = cyl(float3(m.x, 101 + y0, m.y), 9, 2.5, 1.5); p.win = 0; }
        else if (k < 22) {
            float g = (k + 0.5) / 22.0, g0 = k / 22.0, g1 = (k + 1) / 22.0, w = g < 0.66 ? lerp(5, 44, g / 0.66) : lerp(44, 8, (g - 0.66) / 0.34);
            p = box(float3(m.x, 108 + 185 * g + y0, m.y), float3(w, 185 / 44.0 * (k % 4 == 3 ? 0.6 : 0.94), w), yaw);
            if (k == 13 || k == 14 || k == 9) p.win = 5; else if (k % 4 == 3 || k < 3) { p.win = 0; dress(W_PLATE, 0); } else dress(k & 1 ? W_PLATE : W_FIN, 0);
            if (k % 4 == 3) p.h.xz *= 0.93;
        } else if (k < 28) { float a = yaw + (k - 24) * 1.5707963; float3 d = float3(cos(a), 0, sin(a)); p = slab(float3(m.x, 108 + 185 * 0.64 + y0 - 4.4, m.y) + d * 50, float3(8, 0.8, 5), a); }     // landing stages
        else if (k < 32) { float a = yaw + (k - 28) * 1.5707963 + 0.785; float3 d = float3(cos(a), 0, sin(a)); p = slab(float3(m.x, 108 + 185 * 0.60 + y0, m.y) + d * 57, float3(4.5, 17, 0.7), a); p.taper = 0.7; }    // stabiliser vanes
        else if (k == 32) p = disc(float3(m.x, 120 + y0, m.y), 15, 0.9);
        else if (k == 33) p = disc(float3(m.x, 150 + y0, m.y), 30, 0.9);
        else if (k == 34) { p = cyl(float3(m.x, 296 + y0, m.y), 7, 3.5, 0.4); }
        else if (k == 35) { p = cyl(float3(m.x, 318 + y0, m.y), 0.8, 19, 0.1); p.win = 0; }
        else { float a = (k - 36) * 1.5707963 + 0.785; p = slab(float3(m.x + 30 * cos(a), 7, m.y + 30 * sin(a)), float3(2.5, 7, 4), a); p.taper = 0.6; }       // emitter yokes
        p.top = 300;
    } else if (type == M_RING) {    // a wheel above an emitter: habitat ring, outboard modules, spokes and hub
        float R = 72 + 18 * r.x, yw = yaw0 + 0.25 * osc(0.06, q.y * 9); float3 o = float3(cos(yw), 0, sin(yw)), n = float3(-sin(yw), 0, cos(yw)), mid = float3(m.x, 118 + R + 4 * osc(0.1, q.z * 9), m.y);
        if (k == 22) { p = cyl(float3(m.x, 5, m.y), 27, 5, 0.75); p.win = 0; p.top = 10; }
        else if (k < 22) {
            float a = (k + 0.5) / 22.0 * TAU; p = bar(mid + (cos(a) * o + float3(0, sin(a), 0)) * R, -sin(a) * o + float3(0, cos(a), 0), n, float3(R * 0.1436, 7, 11));
            if (k % 4 == 3) { p.h.y = 5.5; p.h.z = 9; dress(W_PLATE, 0); } else { p.win = 1; dress(W_LEDGE, 0); } p.top = 250;
        } else if (k < 34) { float a = (2 * (k - 23) + 0.5) / 22.0 * TAU; p = bar(mid + (cos(a) * o + float3(0, sin(a), 0)) * (R + 10), -sin(a) * o + float3(0, cos(a), 0), n, float3(6, 3.2, 7)); p.win = k & 1 ? 1 : 5; dress(k & 1 ? W_BAY : 0, 0); }
        else if (k < 40) { float a = (k - 34) / 6.0 * TAU + 0.26; float3 d = cos(a) * o + float3(0, sin(a), 0); p = bar(mid + d * (R + 6) * 0.5, d, n, float3((R - 20) * 0.5, 1.3, 1.6)); p.lat = 2; }
        else if (k == 40) { p = bar(mid, o, cross(o, n), float3(14, 7, 14)); p.round = 1; p.win = 1; }
        else if (k == 41) { p = bar(mid, o, cross(o, n), float3(6, 17, 6)); p.round = 1; }
        else { p = bar(mid + n * (k == 42 ? 17 : -17), o, cross(o, n), float3(10, 1, 10)); p.round = 1; }
        p.top = max(p.top, 250);
    } else if (type == M_HELIX) {   // two inhabited strands tied to a central core by struts and floor plates
        H = 300 + 90 * r.x; float tw = (3.6 + 1.5 * r.z) * sg;
        if (k < 18 || (k >= 29 && k < 47)) {
            uint i = k < 18 ? k : k - 29, s = i & 1; float g = ((i >> 1) + 0.5) / 9.0, a = g * tw + s * 3.1415927;
            if (k < 18) { p = box(float3(m.x + 19 * cos(a), H * g, m.y + 19 * sin(a)), float3(9, H / 18 * 0.98, 10), a); dress(s ? W_BALCONY : W_BAY, i > 15 ? R_GARDEN : 0); }
            else { p = slab(float3(m.x + 9 * cos(a), H * g - H / 18 * 0.9, m.y + 9 * sin(a)), float3(8, 1.1, 2.2), a); p.lat = 2; }
        } else if (k == 18) { p = cyl(float3(m.x, H * 0.52, m.y), 7, H * 0.52, 0.7); p.lat = 1; }
        else if (k < 29) { float j = k - 19; bool plant = (k - 19) % 4 == 2; p = disc(float3(m.x, H * (j + 1) / 11, m.y), plant ? 21 : 25, plant ? 3.2 : 0.9); if (plant) dress(W_LOUVRE, 0); }
        else if (k == 47) p = disc(float3(m.x, H * 1.04, m.y), 13, 1.2);
        else if (k == 48) { p = cyl(float3(m.x, H * 1.04 + 20, m.y), 0.9, 20, 0.1); p.win = 0; }
        else if (k == 49) { p = cyl(float3(m.x, 4, m.y), 33, 4, 1); dress(W_MULLION, R_POOL); }
        else { p = cyl(float3(m.x, 11, m.y), 28, 3, 0.9); dress(W_CRATE, R_GARDEN); }
        p.top = H;
    } else if (type == M_CANTILEVER) {  // blocks hung off a braced core in balanced pairs, each on its own truss
        H = 330;
        if (k == 0) { p = box(float3(m.x, H * 0.5, m.y), float3(7.5, H * 0.5, 7.5), yaw0); p.lat = 2; p.taper = 0.8; }
        else if (k == 11) { p = cyl(float3(m.x, H + 22, m.y), 1.6, 22, 0.2); p.win = 0; }
        else if (k == 12) { p = box(float3(m.x, 7, m.y), float3(28, 7, 28), yaw0); p.taper = 0.85; dress(W_LEDGE, R_GARDEN); }
        else if (k < 23) {
            uint i = k < 11 ? k : k - 12, pr = (i - 1) >> 1; float side = (i & 1) ? 1 : -1, ang = yaw0 + (pr & 1) * 1.5707963;
            float2 d = float2(cos(ang), sin(ang)) * side * (21 - pr);
            p = box(float3(m.x + d.x, 48 + pr * 58 + ((i & 1) ? 0 : 7), m.y + d.y), float3(15 - pr * 0.8, 13 + 5 * frac(r.x * 9 + i * 0.37), 15 - pr), ang);
            if (k > 12) { p.c.y -= p.h.y + 3; p.h = float3(p.h.x * 0.97, 3, p.h.z * 0.9); p.win = 0; p.lat = 2; p.solid = false; }
            else { uint s = (i * 5 + (uint)(q.z * 8)) % 4; dress(s == 0 ? W_BALCONY : s == 1 ? W_CRATE : s == 2 ? W_BAY : W_FIN, s == 0 ? R_GARDEN : s == 1 ? R_HELIPAD : s == 2 ? R_POOL : R_BAR); }
        } else if (k < 28) p = slab(float3(m.x, 48 + (k - 23) * 58 + 22, m.y), float3(10.5, 1.2, 10.5), yaw0);
        else { float a = yaw0 + (k - 28) * 1.5707963 + 0.785; p = slab(float3(m.x + 9.6 * cos(a), 165, m.y + 9.6 * sin(a)), float3(0.6, 165, 0.6), a); }        // lift rails
        p.top = H;
    } else if (type == M_SPHERE) {  // geodesic globe on a flared stem, with decks and a docking ring
        const float R = 47;
        if (k < 18) {
            float g0 = k / 9.0 - 1, g1 = (k + 1) / 9.0 - 1, r0 = max(R * sqrt(saturate(1 - g0 * g0)), 7), r1 = max(R * sqrt(saturate(1 - g1 * g1)), 7);
            p = cyl(float3(m.x, 228 + (g0 + g1) * 0.5 * R, m.y), r0, R / 18, r1 / r0); p.lat = k % 3 == 2 ? 0 : 1;
            if (k == 8 || k == 9) p.win = 5; else if (k % 3 == 1) { p.win = 0; dress(W_PLATE, 0); } else dress(W_MULLION, 0);
        } else if (k == 18) { p = cyl(float3(m.x, 96, m.y), 15, 96, 0.42); p.lat = 1; }
        else if (k == 19) { p = cyl(float3(m.x, 6, m.y), 32, 6, 0.9); dress(W_LEDGE, R_GARDEN); }
        else if (k == 20) { p = cyl(float3(m.x, 16, m.y), 23, 4, 0.8); dress(W_CRATE, R_SOLAR); }
        else if (k < 24) { float g = k == 21 ? -0.55 : k == 22 ? 0.45 : 0.78; p = disc(float3(m.x, 228 + g * R, m.y), R * sqrt(1 - g * g) + 4, 0.6); }
        else if (k < 40) { float a = (k - 24) / 16.0 * TAU; p = slab(float3(m.x + 59 * cos(a), 228, m.y + 59 * sin(a)), float3(2.6, 1.9, 59 * 0.2), a); p.win = k & 1 ? 1 : 0; }
        else if (k < 44) { float a = (k - 40) * 1.5707963; p = slab(float3(m.x + 52 * cos(a), 228, m.y + 52 * sin(a)), float3(5.5, 1.1, 1.5), a); }
        else if (k < 48) { float a = (k - 44) * 1.5707963 + 0.785; p = slab(float3(m.x + 15 * cos(a), 92, m.y + 15 * sin(a)), float3(1.5, 92, 1.5), a); p.lat = 3; }
        else if (k == 48) { p = cyl(float3(m.x, 297, m.y), 0.9, 20, 0.1); p.win = 0; }
        else p = cyl(float3(m.x, 276, m.y), 9, 2.5, 0.8);
        p.top = 330;
    } else if (type == M_ARCH) {    // catenary twins: pure compression, tied by bridges, an observatory as the keystone
        H = 290 + 80 * r.x; float yw = yaw0 + 0.4 * (r.z - 0.5); float2 d = float2(cos(yw), sin(yw)); p.top = H;
        if (k < 20) {
            float s = k & 1 ? 1 : -1, g = ((k >> 1) + 0.5) / 10.0, lean = 34 * (1 - g * g) * s; bool plant = (k >> 1) % 4 == 3;
            p = box(float3(m.x + d.x * lean, H * g, m.y + d.y * lean), float3(13 - 6 * g, H / 20 * (plant ? 0.8 : 1), 18 - 8 * g), yw); p.lat = 2;
            if (plant) { p.win = 0; dress(W_LOUVRE, 0); } else dress(k & 1 ? W_FIN : W_BALCONY, R_NONE);
        } else if (k < 23 || (k >= 26 && k < 29)) { bool under = k >= 26; float g = 0.28 + 0.22 * (under ? k - 26 : k - 20); p = box(float3(m.x, H * g - (under ? 5.6 : 0), m.y), float3(34 * (1 - g * g), under ? 2.4 : 3.2, 6), yw); if (under) { p.win = 0; p.lat = 2; p.solid = false; } else dress(W_MULLION, R_GARDEN); }
        else if (k == 23) { p = box(float3(m.x, 4, m.y), float3(33, 4, 26), yw); dress(W_LEDGE, R_POOL); }
        else if (k == 24) { p = cyl(float3(m.x, H + 4, m.y), 14, 4, 1.15); dress(W_LEDGE, R_DISH); }
        else if (k == 25) { p = cyl(float3(m.x, H + 26, m.y), 1, 18, 0.1); p.win = 0; }
        else if (k < 37) { uint i = k - 29; float s = i & 1 ? 1 : -1, g = ((i >> 1) + 1) * 0.2, lean = 34 * (1 - g * g) * s; p = slab(float3(m.x + d.x * lean, H * g, m.y + d.y * lean), float3(14.6 - 6 * g, 0.8, 19.6 - 8 * g), yw); }
        else { float s = k & 1 ? 1 : -1; p = slab(float3(m.x, 13, m.y) + float3(-d.y, 0, d.x) * (k < 39 ? 22 : -22) + float3(d.x, 0, d.y) * s * 9, float3(1.3, 13, 1.3), yw); }     // portal columns
        p.top = H;
    } else if (type == M_ELEVATOR) {    // space elevator anchor station: decks, buttresses, docks and freight
        if (k < 5) { p = cyl(float3(m.x, 14 + 25 * k, m.y), 34 - 6.2 * k, 12.5, 0.84); p.lat = k & 1; dress(k == 0 ? W_CORE : k & 1 ? W_MULLION : W_PLATE, 0); if (k == 2) p.win = 5; }
        else if (k < 9) { float a = (k - 5) * 1.5707963 + 0.785; p = box(float3(m.x + 38 * cos(a), 36, m.y + 38 * sin(a)), float3(4.5, 36, 4.5), a); p.taper = 0.5; p.lat = 2; dress(W_STAIR, 0); }
        else if (k < 13) { float a = (k - 9) * 1.5707963 + 0.785; p = slab(float3(m.x + 23 * cos(a), 42, m.y + 23 * sin(a)), float3(15, 1.5, 2), a); }
        else if (k < 18) p = disc(float3(m.x, 26.5 + 25 * (k - 13), m.y), 36 - 6.2 * (k - 13), 0.7);
        else if (k < 30) { uint i = k - 18; float a = i * (TAU / 6) + (i < 6 ? 0 : 0.52), y = i < 6 ? 64 : 92, rr = i < 6 ? 30 : 22; bool up = false; p = disc(float3(m.x + rr * cos(a), y, m.y + rr * sin(a)), 4.6, 0.5); dress(0, R_HELIPAD); }     // landing discs on arms
        else if (k < 36) { float a = (k - 30) * (TAU / 6); p = slab(float3(m.x + 23 * cos(a), 63, m.y + 23 * sin(a)), float3(7, 0.6, 0.9), a); }
        else if (k < 48) { uint i = k - 36; float2 s = float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1); float j = i >> 2; p = box(float3(m.x + s.x * (25 + 2.9 * j), 1.3 + (j == 1 ? 2.6 : 0), m.y + s.y * 33), float3(1.25, 1.3, 3.1), 0); p.win = 6; }
        else if (k == 48) { p = cyl(float3(m.x, 134, m.y), 8, 8, 0.75); p.win = 0; dress(W_PLATE, 0); }
        else { float a = (k - 49) * (TAU / 3); p = slab(float3(m.x + 6 * cos(a), 150, m.y + 6 * sin(a)), float3(0.7, 12, 1.6), a); p.taper = 0.5; }
        p.top = 139;
    } else if (type == M_PYRAMID) { // the corporation
        if (k < 5) { float w = 36 - 5.6 * k; p = box(float3(m.x, 17 + 34 * k, m.y), float3(w, 16.5, w), 0); p.taper = 0.86; dress(k == 0 ? W_CORE : k == 1 ? W_FIN : k == 2 ? W_CRATE : k == 3 ? W_LOUVRE : W_MULLION, k & 1 ? R_BAR : R_GARDEN); }
        else if (k < 9) { float2 s = float2(k & 1 ? 1 : -1, k > 6 ? 1 : -1) * 33; p = box(float3(m.x + s.x, 52, m.y + s.y), float3(3.6, 52, 3.6), 0); p.taper = 0.6; p.lat = 2; dress(W_PIPE, 0); }
        else if (k == 9) { p = box(float3(m.x, 180, m.y), float3(9, 10, 9), 0); p.taper = 1.9; dress(W_MULLION, R_HELIPAD); }
        else if (k == 10) { p = cyl(float3(m.x, 210, m.y), 1.5, 20, 0.2); p.win = 0; }
        else if (k < 16) { float i = k - 11, w = (36 - 5.6 * i) * 0.86 + 1.4; p = slab(float3(m.x, 33.5 + 34 * i, m.y), float3(w, 0.8, w), 0); }
        else if (k < 20) { float2 s = float2(k & 1 ? 1 : -1, k > 17 ? 1 : -1) * 33; p = disc(float3(m.x + s.x, 105, m.y + s.y), 4.4, 1.2); }
        else if (k < 28) { uint i = k - 20; float x = ((i >> 1) - 1.5) * 9; p = slab(float3(m.x + x, 11, m.y + (i & 1 ? 1 : -1) * 37), float3(0.9, 11, 0.9), 0); }        // colonnades
        else if (k < 30) p = slab(float3(m.x, 22.7, m.y + (k & 1 ? 1 : -1) * 36), float3(17, 0.9, 3), 0);
        else { uint i = k - 30; p = slab(float3(m.x + (i & 1 ? 1 : -1) * 26, 60 + 34 * (i >> 1), m.y), float3(9, 0.9, 1.6), 0); }      // gantries between tiers
        p.top = 230;
    } else if (type == M_LAUNCH) {
        float3 ls = launchState(cell); float2 o = m + float2(-10, -8); float y = 8 + ls.x;
        if (k < 5) {
            if (k == 0) p = cyl(float3(o.x, y + 24, o.y), 4.6, 24, 1);
            else if (k == 1) p = cyl(float3(o.x, y + 59, o.y), 4.6, 10.5, 1);
            else if (k == 2) p = cyl(float3(o.x, y + 76, o.y), 4.6, 6.5, 0.1);
            else p = cyl(float3(o.x, y + 17, o.y + (k == 3 ? 7.6 : -7.6)), 2.8, 17, 0.75);
            p.win = 0; if (ls.y < 0.5) p.solid = false;
        }
        else if (k == 5) { p = box(float3(o.x + 15, 50, o.y), float3(4, 50, 4), 0); p.lat = 2; p.win = 0; p.solid = false; }
        else if (k < 9) { float open = smoothstep(-6, 0, ls.z) * 1.3; p = slab(float3(o.x + 8 + 5 * open, 32 + 22 * (k - 6), o.y + 4 * open), float3(4.5, 0.9, 1.1), open); }
        else if (k == 9) { p = slab(float3(o.x, 4, o.y), float3(19, 4, 17), 0); p.taper = 0.85; dress(W_CORE, 0); }
        else if (k < 14) { float2 s = float2(k & 1 ? 1 : -1, k > 11 ? 1 : -1); p = cyl(float3(o.x + s.x * 21, 56, o.y + s.y * 21), 0.9, 56, 0.3); p.win = 0; }
        else if (k < 18) { p = cyl(float3(m.x - 24 + 13 * (k - 14), 6, m.y + 29), 5.4, 6, 0.9); p.win = 2; dress(W_PIPE, 0); }
        else if (k == 18) { p = box(float3(m.x + 24, 40, m.y + 12), float3(10, 40, 12), 0); p.win = 2; dress(W_CORE, R_DISH); }
        else if (k < 28) p = slab(float3(o.x + 15, 10 + 10.5 * (k - 19), o.y), float3(5.4, 0.4, 5.4), 0);            // service levels
        else if (k < 30) p = slab(float3(o.x, 9, o.y + (k & 1 ? 12 : -12)), float3(15, 1, 1.8), 0);                      // crawler tracks
        else if (k == 30) { p = box(float3(m.x + 25, 4, m.y - 20), float3(8, 4, 9), 0); p.taper = 0.8; dress(W_LEDGE, R_DISH); }
        else if (k == 31) { p = slab(float3(o.x + 15, 103, o.y), float3(1, 3, 1), 0); }
        else if (k == 32) p = slab(float3(o.x + 9, 105, o.y), float3(13, 0.7, 0.9), 0);                                       // hammerhead crane
        else p = slab(float3(m.x - 24 + 13 * (k - 33) + 6.5, 9, m.y + 29), float3(3, 0.5, 0.5), 0);
        p.top = 110;
    } else if (type == M_PORT) {    // container port: a yard, two ship-to-shore cranes reaching over the avenue, and a ship alongside
        float s = (cell.x & 63) == 31 ? 1 : -1, ship = s > 0 ? 127 : -19, wet = s > 0 ? 74 : 11, land = s > 0 ? 58 : 27;
        if (k < 30) { uint i = k % 15, lev = k / 15; float3 t = cellHash(cell, 430 + k), u = cellHash(cell, 430 + i); if (t.x > (lev ? 0.45 : 0.92) || (lev && u.x > 0.92)) return p; p = box(float3(land - s * (10 + 5.5 * (i % 5)), 1.3 + 2.65 * lev, m.y + ((i / 5) - 1.0) * 19 - 2), float3(1.25, 1.3, 6.1), 0); p.win = 6; }
        else if (k < 42) { uint i = k - 30; p = box(float3(ship + ((i % 3) - 1.0) * 3.2, WATER_Y + 10.4 + 2.65 * ((i * 7 + (uint)(q.x * 3)) % 3), m.y - 17 + 12.8 * (i / 3)), float3(1.25, 1.3, 6), 0); p.h.y *= 1; p.win = 6; }
        else if (k == 42) { p = slab(float3(ship, WATER_Y + 4.5, m.y), float3(6, 4.5, 32), 0); dress(W_PLATE, 0); }
        else if (k == 43) { p = slab(float3(ship, WATER_Y + 5, m.y - 32), float3(4.2, 5, 4.2), 0.785); }
        else if (k == 44) { p = box(float3(ship, WATER_Y + 16, m.y + 29), float3(5, 7, 2.6), 0); dress(W_LEDGE, R_DISH); }
        else if (k == 45) { p = cyl(float3(ship, WATER_Y + 25, m.y + 29.5), 1.3, 3, 0.8); p.win = 0; }
        else if (k < 56) {
            uint c = (k - 46) / 5, i = (k - 46) % 5; float z = m.y + (c ? 15 : -15) + 6 * osc(0.03, c * 2.0 + q.y * 9), x0 = s > 0 ? 45 : 41, x1 = ship + s * 9;
            if (i < 2) { p = slab(float3(i ? wet : land, 19, z), float3(0.8, 19, 5), 0); p.lat = 3; p.solid = false; }
            else if (i == 2) p = slab(float3((x0 + x1) * 0.5, 39, z), float3(abs(x1 - x0) * 0.5, 1.1, 1.4), 0);
            else if (i == 3) { p = slab(float3(wet, 47, z), float3(0.7, 7, 1.2), 0); p.taper = 0.4; }
            else { p = box(float3(land, 42, z), float3(3.5, 2, 2), 0); p.win = 1; }
        } else if (k == 56) { p = box(float3(m.x - s * 27, 7, m.y + 30), float3(6, 7, 6), 0); p.win = 2; dress(W_CORE, R_SOLAR); }
        else { p = box(float3(m.x - s * 27, 15, m.y - 30), float3(2.5, 15, 2.5), 0); p.taper = 1.2; dress(W_LEDGE, R_DISH); }
        p.top = 46;
    } else if (type == M_STADIUM) { // three steps of seats, a ring of roof, four floodlight masts
        if (k < 48) { uint t = k >> 4; float a = ((k & 15) + 0.5) / 16 * TAU; float2 rr = float2(21.5 + 5 * t, 24 + 5 * t); float3 d = float3(cos(a), 0, sin(a)); float h = t == 0 ? 2 : t == 1 ? 4.5 : 7.5; p = box(float3(m.x + rr.x * d.x, h, m.y + rr.y * d.z), float3(2.5, h, rr.y * 0.2), a); if (t < 2) p.win = 0; else dress(W_FIN, 0); }
        else if (k < 56) { float a = (k - 47.5) / 8 * TAU; float3 d = float3(cos(a), 0, sin(a)), in_ = normalize(d + float3(0, 0.18, 0)); p = bar(float3(m.x + 29 * d.x, 20, m.y + 31.5 * d.z), in_, float3(-d.z, 0, d.x), float3(6, 0.35, 12)); p.lat = 1; }
        else { float a = (k - 56) * 1.5707963 + 0.785; p = slab(float3(m.x + 40 * cos(a), 21, m.y + 42 * sin(a)), float3(0.7, 21, 0.7), a); p.lat = 2; }
        p.top = 42;
    } else if (type == M_FAIR) {    // big wheel, carousel, drop tower, tents and stalls; the lights and rides are in effects.hlsl
        if (k < 4) { float sx = k & 1 ? 1 : -1, sz = k & 2 ? 1 : -1; float3 top = float3(m.x, 30, m.y - 16 + sz * 2.6), foot = float3(m.x + sx * 12, 0, m.y - 16 + sz * 4), d = normalize(top - foot); p = bar((top + foot) * 0.5, d, normalize(cross(d, float3(1, 0, 0))), float3(length(top - foot) * 0.5, 0.5, 0.5)); }
        else if (k == 4) { p = bar(float3(m.x, 30, m.y - 16), float3(1, 0, 0), float3(0, -1, 0), float3(1.8, 3.2, 1.8)); p.round = 1; }
        else if (k < 17) { uint i = (k - 5) >> 1; bool roof = (k - 5) & 1; float a = i * 1.047 + 0.4; float3 t = cellHash(cell, 450 + i); float R = 3.2 + 2 * t.x; p = disc(float3(m.x + 23 * cos(a), roof ? 5.4 : 1.7, m.y + 15 + 17 * sin(a)), roof ? R * 1.12 : R, roof ? 2 : 1.7); if (roof) p.taper = 0.06; }
        else if (k == 17) p = disc(float3(m.x, 0.6, m.y + 15), 8.5, 0.6);
        else if (k == 18) { p = disc(float3(m.x, 8, m.y + 15), 9.4, 2); p.taper = 0.1; }
        else if (k == 19) p = disc(float3(m.x, 3.6, m.y + 15), 1.3, 2.6);
        else if (k == 20) { p = slab(float3(m.x + 28, 24, m.y - 27), float3(1.1, 24, 1.1), 0); p.lat = 2; }
        else { uint i = k - 21; float sx = i & 1 ? 1 : -1; p = box(float3(m.x + sx * 33, 1.8, m.y - 30 + 11 * (i >> 1)), float3(1.5, 1.8, 3.4), 0); p.win = 3; }
        p.top = 56;
    } else if (type == M_DOCK) {    // a starship on the slip, gantries over it
        #define HULL(z, rad, half_) bar(float3(m.x, 15, m.y + (z)), float3(1, 0, 0), float3(0, -1, 0), float3(rad, half_, rad)); p.round = 1
        if (k == 0) { p = HULL(28, 6.5, 6); p.taper = 0.12; }
        else if (k == 1) { p = HULL(15, 6.5, 7); p.win = 1; }
        else if (k == 2) { p = HULL(7, 8, 1); }
        else if (k == 3) { p = HULL(-4, 9, 10); dress(W_PLATE, 0); }
        else if (k == 4) { p = HULL(-15, 10, 1); }
        else if (k == 5) { p = HULL(-20, 7.5, 4); dress(W_PIPE, 0); }
        else if (k == 6) { p = HULL(-26.5, 10.5, 2.5); dress(W_PLATE, 0); }
        else if (k < 11) { float a = (k - 7) * 1.5707963 + 0.785; p = bar(float3(m.x + 5.6 * cos(a), 15 + 5.6 * sin(a), m.y - 31.5), float3(1, 0, 0), float3(0, -1, 0), float3(3.4, 2.5, 3.4)); p.round = 1; p.taper = 0.5; }
        else if (k < 14) { float a = (k - 11) * (TAU / 3) + 1.5707963; float3 d = float3(cos(a), sin(a), 0); p = bar(float3(m.x, 15, m.y - 20) + d * 12, d, float3(0, 0, 1), float3(6, 0.5, 5)); p.taper = 1; }
        else if (k == 14) { p = box(float3(m.x, 25, m.y + 0), float3(2.6, 2, 6), 0); dress(W_LEDGE, 0); }
        else if (k < 27) { uint g = (k - 15) / 3, i = (k - 15) % 3; float z = m.y - 27 + 18 * g; if (i < 2) { p = slab(float3(m.x + (i ? 17 : -17), 17, z), float3(1.2, 17, 1.6), 0); p.lat = 2; } else { p = slab(float3(m.x, 35, z), float3(18.5, 1.3, 1.6), 0); p.lat = 2; } }      // gantries
        else if (k < 33) { uint i = k - 27; p = slab(float3(m.x + (i & 1 ? 14.5 : -14.5), 8 + 9 * (i >> 1), m.y), float3(1.6, 0.3, 28), 0); }            // walkways
        else if (k < 35) p = slab(float3(m.x + (k & 1 ? 20 : -20), 2, m.y), float3(1.6, 2, 33), 0);
        else if (k < 41) p = slab(float3(m.x, 2.6, m.y - 25 + 10 * (k - 35)), float3(5, 2.6, 1), 0);                                                       // cradle
        else { uint i = k - 41; p = box(float3(m.x + (i & 1 ? 29 : -29), 5 + 4 * (i >> 1), m.y - 22 + 21 * (i >> 1)), float3(5, 5 + 4 * (i >> 1), 8), 0); p.win = 2; dress(i & 1 ? W_CORE : W_PIPE, i & 2 ? R_FANS : R_SOLAR); }
        p.top = 38;
    } else {                        // hyperboloid: a waisted tube spun from straight members
        H = 310 + 70 * r.x;
        #define WAIST(g) (29 * sqrt(0.28 + 2.1 * ((g) - 0.6) * ((g) - 0.6)))
        if (k < 24) { float w0 = WAIST(k / 24.0), w1 = WAIST((k + 1) / 24.0); bool plant = k == 7 || k == 15; p = cyl(float3(m.x, H * f, m.y), w0, H / 48, w1 / w0); p.lat = 1; if (plant) { p.win = 0; dress(W_LOUVRE, 0); } else dress(k % 3 ? W_MULLION : W_LEDGE, 0); }
        else if (k < 31) { float g = (k - 23) / 8.0; p = disc(float3(m.x, H * g, m.y), WAIST(g) + 1.8, 0.7); }
        else if (k == 31) { p = disc(float3(m.x, H + 1, m.y), WAIST(1.0) + 3, 1); dress(0, R_HELIPAD); }
        else if (k == 32) { p = cyl(float3(m.x, H + 24, m.y), 1, 22, 0.1); p.win = 0; }
        else if (k == 33) { p = cyl(float3(m.x, 4, m.y), 34, 4, 1); dress(W_CRATE, R_POOL); }
        else if (k < 42) { float a = (k - 34) / 8.0 * TAU; p = slab(float3(m.x + 31 * cos(a), 13, m.y + 31 * sin(a)), float3(3.4, 13, 0.8), a); p.taper = 0.3; }     // root buttresses
        else { float a = (k - 42) / 8.0 * TAU, w = WAIST(1.0); p = slab(float3(m.x + w * cos(a), H + 8, m.y + w * sin(a)), float3(0.6, 9, 1.4), a); p.taper = 0.4; }
        p.top = H;
    }
    p.rnd = p.win == 6 ? cellHash(cell, 400 + k) : float3(r.z, q.y, q.z);
    return p;
}

// ---- ordinary blocks ----
#define B_LOTS 0        // corporate towers
#define B_OLD 1         // dense low-rise with rooftop clutter and neon
#define B_INDUSTRY 2
#define B_HOMES 3
#define B_PARK 4
#define B_DOME 5
int blockType(int2 cell) {
    float3 a = cellHash(cell, 1), j = cellHash(cell, 2);
    if (a.z < 0.045) return B_PARK;
    if (a.z < 0.075) return B_DOME;
    if (a.z > 0.86) return B_LOTS;
    float r = cellHash((cell + int2(j.x * 3, j.y * 3)) >> 3, 3).x;      // districts, with ragged borders
    return r < 0.40 ? B_LOTS : r < 0.62 ? B_OLD : r < 0.79 ? B_INDUSTRY : B_HOMES;
}
int blockVariant(int2 cell) { return (int)(cellHash(cell, 4).x * 12); }
uint blockParts(int bt, int v) { return bt == B_HOMES && v % 4 == 2 ? 12 : bt == B_DOME ? 11 : 24; }

Part blockPart(int2 cell, int bt, int v, uint k) {
    float2 lo = float2(roadHalfX(cell.x), roadHalfZ(cell.y)) + 3, hi = PITCH - float2(roadHalfX(cell.x + 1), roadHalfZ(cell.y + 1)) - 3, sz = hi - lo, m = (lo + hi) * 0.5;
    float3 r = cellHash(cell, 60 + k), s = cellHash(cell, 5);
    Part p = box(0, 0, 0);
    if (bt == B_OLD) {
        uint l = k % 12; float3 q = cellHash(cell, 60 + l); float2 w = sz / float2(3, 4);
        float H = 7 + 17 * q.x * q.x + (q.y > 0.88 ? 22 : 0); float2 c = lo + w * (float2(l % 3, l / 3) + 0.5), h = w * 0.5 * (0.72 + 0.24 * q.yz);
        if (k < 12) p = box(float3(c.x, H * 0.5, c.y), float3(h.x, H * 0.5, h.y), 0);
        else if (r.x < 0.35) { p = cyl(float3(c.x + h.x * 0.3, H + 4, c.y - h.y * 0.3), 2.1, 2.3, 0.85); p.win = 0; }       // water tank
        else if (r.x < 0.62) { p = box(float3(c.x, H + 5.5, c.y + h.y * 0.8), float3(r.y < 0.5 ? 0.7 : 4, 5.5, r.y < 0.5 ? 4 : 0.7), 0); p.win = 3; }   // neon sign
        else { p = box(float3(c.x - h.x * 0.2, H + 1.6, c.y), float3(3 * r.y + 1.5, 1.6, 3 * r.z + 1.5), 0); p.win = 0; }
        p.top = H;
    } else if (bt == B_INDUSTRY) {
        int vv = v % 3; p.win = 2;
        if (k >= 20) { float H = 42 + 46 * r.x; p = cyl(float3(hi.x - 4, H * 0.5, lo.y + sz.y * (k - 19.5) / 4), 1.9, H * 0.5, 0.65); p.win = 0; p.top = H; }   // stacks
        else if (vv == 0 && k < 8) {                // cooling towers
            static const float R[5] = {17, 13.4, 11.2, 10.8, 12.2}; uint g = k & 3;
            p = cyl(float3(m.x - 6, 8 + 16 * g, lo.y + sz.y * (k < 4 ? 0.26 : 0.74)), R[g], 8, R[g + 1] / R[g]); p.win = 0;
        } else if (vv == 1 && k < 12) {             // columns and tanks
            float2 w = sz * float2(0.8, 1) / float2(3, 4), c = lo + w * (float2(k % 3, k / 3) + 0.5); bool tall = r.x > 0.55; float H = tall ? 22 + 34 * r.y : 7 + 8 * r.y;
            p = cyl(float3(c.x, H * 0.5, c.y), tall ? 2.6 + 2 * r.z : 7.2, H * 0.5, tall ? 0.85 : 0.96); p.win = tall ? 2 : 0;
        } else if (vv == 2 && k < 6) {              // reactor containment
            if (k < 5) { float g = k / 5.0, g1 = (k + 1) / 5.0, R = 22; p = cyl(float3(m.x - 5, 16 + R * (g + g1) * 0.5, m.y), R * sqrt(1 - g * g), R * 0.1, sqrt(max(1 - g1 * g1, 0.01)) / sqrt(1 - g * g)); }
            else p = cyl(float3(m.x - 5, 8, m.y), 22, 8, 1);
            p.win = 0;
        } else if (k < 14) {                        // sheds
            uint l = k % 6; p = box(float3(lo.x + sz.x * (l < 3 ? 0.14 : 0.72), 5 + 3 * r.x, lo.y + sz.y * (l % 3 + 0.5) / 3), float3(vv == 1 ? 0 : 6, vv == 1 || k > 11 ? 0 : 5 + 3 * r.x, sz.y * 0.13), 0); p.win = 2;
            if (vv == 0 && l >= 3) p.c.x = hi.x - 14;
        } else {                                    // pipe racks
            bool al = k & 1; if (al) p = box(float3(lo.x + sz.x * r.x, 9 + 6 * r.y, m.y), float3(0.9, 0.7, sz.y * 0.48), 0); else p = box(float3(m.x, 9 + 6 * r.y, lo.y + sz.y * r.x), float3(sz.x * 0.46, 0.7, 0.9), 0); p.win = 0;
        }
    } else if (bt == B_HOMES) {
        int vv = v % 4;
        if (vv == 0) {                              // stepped slabs joined by decks
            uint sl = k / 8, g = k & 7; float x = lo.x + sz.x * (sl + 0.5) / 3, H = (34 + 40 * frac(s.x * 5 + sl * 0.37)) * (0.55 + 0.45 * sin(g * 0.5 + s.y * 6));
            if (g < 7) p = box(float3(x, H * 0.5, lo.y + sz.y * (g + 0.5) / 7), float3(5.5, H * 0.5, sz.y / 14), 0);
            else if (sl < 2) { p = box(float3(x + sz.x / 6, 14, lo.y + sz.y * (0.25 + 0.5 * r.x)), float3(sz.x / 6, 1.2, 2.5), 0); p.win = 0; }
        } else if (vv == 1) {                       // plug-in capsule towers
            uint t = k / 6, g = k % 6; float2 c = lo + sz * (float2(t & 1, t >> 1) * 0.5 + 0.25); float H = 46 + 44 * frac(s.x * 3 + t * 0.41);
            if (g == 0) { p = box(float3(c.x, H * 0.5 + 3, c.y), float3(3.6, H * 0.5 + 3, 3.6), 0); p.win = 0; p.lat = 2; }
            else { float a = g * 1.5707963 + t; p = box(float3(c.x + 4.5 * cos(a), H * g / 5.6, c.y + 4.5 * sin(a)), float3(8.2, H / 13, 7), a); }
            p.top = H;
        } else if (vv == 2) {                       // terraced hill of homes
            float g = k / 12.0, w = 1 - g; p = box(float3(lerp(m.x, lo.x + 14, g), 3 + 6 * k, m.y), float3(sz.x * 0.5 * (0.25 + 0.75 * w), 3, sz.y * 0.5 * (0.2 + 0.8 * w)), 0);
        } else {                                    // round towers with deep balconies
            uint t = k / 8, g = k & 7; float2 c = lo + sz * (t == 0 ? float2(0.27, 0.24) : t == 1 ? float2(0.73, 0.5) : float2(0.27, 0.77)); float H = 52 + 50 * frac(s.x * 7 + t * 0.37);
            p = cyl(float3(c.x, H * (g + 0.5) / 8, c.y), (g & 1) ? 9.5 : 12.5, H / 16, 1); p.top = H;
        }
    } else if (bt == B_DOME) {                      // glasshouse, see-through
        float R = min(sz.x, sz.y) * 0.46;
        if (k < 5) { float g = k / 5.0, g1 = (k + 1) / 5.0; p = cyl(float3(m.x, R * (g + g1) * 0.5, m.y), R * sqrt(1 - g * g), R * 0.1, sqrt(max(1 - g1 * g1, 0.02)) / sqrt(1 - g * g)); }
        else { float a = k * 1.047; p = cyl(float3(m.x + R * 1.12 * cos(a), 2.5, m.y + R * 1.12 * sin(a)), 3, 2.5, 0.4); }
        p.win = 4; p.lat = 1; p.solid = false;
    }
    p.rnd = float3(frac(s.x + r.x * 0.3), frac(s.y + r.y * 0.35), r.z); p.top = max(p.top, p.c.y + p.h.y);
    return p;
}

// Corporate blocks: four lots, each a building of up to LOTPARTS joined parts. Empty parts have h.y = 0.
struct Lot { float2 c, h, full; float H, H2, H3; float3 rnd, q, s; bool site, round, middle; int plan; };     // middle = solid at its centre
static const uint LOTPARTS = 14;
#define PLAN_BOX 0
#define PLAN_L 1
#define PLAN_H 2
#define PLAN_CROSS 3
#define PLAN_T 4
#define PLAN_GARDEN 5       // a sky garden cut right through
#define PLAN_STEP 6
Lot getLot(int2 cell, uint k) {
    Lot L;
    float2 lo = float2(roadHalfX(cell.x), roadHalfZ(cell.y)) + 4;
    float2 hi = PITCH - float2(roadHalfX(cell.x + 1), roadHalfZ(cell.y + 1)) - 4;
    float3 a = cellHash(cell, 1), r = cellHash(cell, 10 + k), q = cellHash(cell, 20 + k);
    float2 split = lerp(lo, hi, 0.36 + 0.28 * a.xy), l = lo, h = hi;
    if (k & 1) l.x = split.x + 2; else h.x = split.x - 2;
    if (k & 2) l.y = split.y + 2; else h.y = split.y - 2;
    L.c = (l + h) * 0.5; L.full = (h - l) * 0.5; L.h = L.full * (0.78 + 0.22 * r.xy); L.s = cellHash(cell, 40 + k);
    L.q = q; L.rnd = cellHash(cell, 30 + k);
    float dens = cellNoise(cell, 3, 2);
    L.H = lerp(11, 78, dens * dens) * (0.45 + 1.1 * r.z);
    if (q.x > 0.82 - 0.16 * dens) L.H += 30 + 85 * q.y * (0.35 + dens);
    float off = max(gPath.x - L.c.y - L.h.y, L.c.y - L.h.y - gPath.y), margin = lerp(14, 70, smoothstep(130, 220, gPath.z));   // from wall to flight path
    L.site = L.H > 30 && L.rnd.y > 0.94 && off > margin + 35;   // under construction; cranes need room to swing
    L.round = !L.site && L.rnd.y < 0.17; if (L.round) L.h = min(L.h.x, L.h.y);
    L.H2 = !L.site && L.H > 32 && q.z > 0.35 ? L.H * (0.18 + 0.3 * q.y) : 0;
    L.H3 = !L.site && L.H > 45 && r.x > 0.45 ? 9 + 26 * r.y : 0;
    L.plan = L.site || L.round || L.H < 16 || min(L.h.x, L.h.y) < 7 ? PLAN_BOX : L.s.x < 0.20 ? PLAN_BOX : L.s.x < 0.34 ? PLAN_L : L.s.x < 0.47 ? PLAN_H
           : L.s.x < 0.64 ? PLAN_CROSS : L.s.x < 0.74 ? PLAN_T : L.s.x < 0.88 && L.H > 34 ? PLAN_GARDEN : PLAN_STEP;
    L.middle = L.plan != PLAN_L && L.plan != PLAN_T;
    if (!L.middle || L.plan == PLAN_H) { L.H += L.H2 * 0.7; L.H2 = L.H3 = 0; }
    if (off < margin) { float k = min(1, (gPath.z - 40) / (L.H + L.H2 + L.H3)); L.H *= k; L.H2 *= k; L.H3 *= k; }
    return L;
}
// A block standing on y0, placed and sized as fractions of the building's footprint.
Part wing(Lot L, float2 at, float2 size, float y0, float y1) { return box(float3(L.c.x + at.x * L.h.x, (y0 + y1) * 0.5, L.c.y + at.y * L.h.y), float3(L.h.x * size.x, max(y1 - y0, 0) * 0.5, L.h.y * size.y), 0); }
Part lotPart(Lot L, uint j) {
    Part p = box(0, 0, 0); float H = L.H; float2 sg = float2(L.s.y < 0.5 ? -1 : 1, L.s.z < 0.5 ? -1 : 1); bool swap = frac(L.s.y * 7) < 0.5;
    float yaw = L.q.z > 0.82 ? 0.785 : 0, baseTaper = L.plan == PLAN_BOX && L.rnd.z > 0.8 && H > 40 ? 0.72 : 1;
    float sit = L.plan == PLAN_CROSS ? 0.8 : L.plan == PLAN_STEP ? 0.66 : 1;       // how much roof there is to build on
    float2 h2 = L.h * (0.5 + 0.25 * L.q.x) * (yaw > 0 ? 0.8 : 1) * sit, one = 1;
    if (j < 5) {
        if (L.plan == PLAN_BOX) { if (j == 0) { p = wing(L, 0, 1, 0, H); p.taper = baseTaper; } }
        else if (L.plan == PLAN_L) { if (j == 0) p = wing(L, float2(0, -0.54 * sg.y), float2(1, 0.46), 0, H); else if (j == 1) p = wing(L, float2(-0.54 * sg.x, 0), float2(0.46, 1), 0, H * (0.55 + 0.35 * L.s.z)); }
        else if (L.plan == PLAN_T) { if (j == 0) p = wing(L, float2(0, -0.6 * sg.y), float2(1, 0.4), 0, H); else if (j == 1) p = wing(L, 0, float2(0.38, 1), 0, H * (0.6 + 0.3 * L.s.y)); }
        else if (L.plan == PLAN_H) { if (j < 2) { float d = j ? 0.64 : -0.64; p = wing(L, swap ? float2(0, d) : float2(d, 0), swap ? float2(1, 0.36) : float2(0.36, 1), 0, H * (j ? 1 : 0.88)); } else if (j == 2) p = wing(L, 0, swap ? float2(0.34, 0.5) : float2(0.5, 0.34), 0, H * 0.94); }
        else if (L.plan == PLAN_CROSS) { float w = L.s.y < 0.5 ? 0.52 : 0.8; if (j == 0) p = wing(L, 0, float2(1, w), 0, H); else if (j == 1) p = wing(L, 0, float2(w, 1), 0, H * (L.s.z < 0.5 ? 1 : 0.9)); }
        else if (L.plan == PLAN_STEP) { if (j < 3) p = wing(L, float2(0.14, 0.14) * sg * j * (L.s.y < 0.6), 1 - 0.17 * j, j == 0 ? 0 : H * (0.42 + 0.27 * (j - 1)), H * (j == 0 ? 0.42 : j == 1 ? 0.69 : 1)); }
        else {                                          // lower half, upper half, and the core and piers that carry it
            float g = H * (0.42 + 0.25 * L.s.y), gap = 9;
            if (j == 0) p = wing(L, 0, 1, 0, g); else if (j == 1) p = wing(L, 0, 1, g + gap, H + gap * 0.5); else if (j == 2) { p = wing(L, 0, 0.34, g, g + gap); p.lat = 2; }
            else { p = wing(L, float2(j == 3 ? 0.9 : -0.9, 0), float2(0.06, 0.8), g, g + gap); p.win = 0; }
        }
    } else {
        float top = H + (L.plan == PLAN_GARDEN ? 4.5 : 0), peak = top + L.H2; float2 up = L.H2 > 0 ? h2 * (L.rnd.x > 0.6 ? 0.8 : 1) : L.h * baseTaper * sit; bool tall = H > 30 && !L.site;
        if (j == 5) { p = box(float3(L.c.x, top + L.H2 * 0.5, L.c.y), float3(h2.x * baseTaper, L.H2 * 0.5, h2.y * baseTaper), yaw); p.taper = L.rnd.x > 0.6 ? 0.8 : 1; }
        else if (j == 6) { bool blunt = L.rnd.z < 0.45; float hh = blunt ? L.H3 * 0.45 : L.H3; p = box(float3(L.c.x, peak + hh * 0.5, L.c.y), float3(up.x * 0.96, hh * 0.5, up.y * 0.96), L.H2 > 0 ? yaw : 0); p.taper = blunt ? 0.55 : 0.04; p.win = 0; }
        else if (j == 7) { if (tall && !L.round && L.q.x > 0.35) p = box(float3(L.c.x, 4 + 3 * L.s.z, L.c.y), float3(L.full.x, 4 + 3 * L.s.z, L.full.y), 0); }       // podium
        else if (j == 8) { if (tall && !L.round && L.s.y > 0.4) { float2 w = float2(0.34, 0.5) * L.full; p = box(float3(L.c.x + sg.x * (L.full.x - w.x), H * 0.17, L.c.y - sg.y * 0.3 * L.full.y), float3(w.x, H * (0.17 + 0.1 * L.s.z), w.y), 0); p.c.y = p.h.y; } }      // annexe
        else if (j < 11) { if (tall && !L.round && L.plan != PLAN_L && L.s.z > 0.66) { float d = j == 9 ? 1 : -1, hh = H * 0.3; p = box(float3(L.c.x + d * L.h.x * baseTaper, hh, L.c.y), float3(min(2.6, L.full.x - L.h.x + 1.2), hh, L.h.y * 0.3), 0); p.taper = 0.45; p.win = 0; } }      // buttresses
        else if (L.H3 <= 0 && !L.site && L.middle) {    // plant rooms and lift overruns
            float a = j - 11.0; float3 t = frac(L.s * (7 + 5 * a) + a * 0.37); float2 room = up * (L.H2 > 0 && L.rnd.x > 0.6 ? 0.85 : 1);
            if (t.x > 0.3 && min(room.x, room.y) > 4) { p = box(float3(L.c.x, peak, L.c.y), float3(room.x * (0.12 + 0.16 * t.y), 1.3 + 1.6 * t.z, room.y * (0.12 + 0.16 * t.x)), L.H2 > 0 ? yaw : 0); p.c.xz += p.ax.xz * room.x * 0.55 * (j == 11 ? -1 : 1) + p.az.xz * room.y * 0.55 * (j == 12 ? -1 : 1); p.c.y += p.h.y; p.win = 0; }
        }
    }
    if (L.round && (j < 7)) p.round = 1;
    if (L.site) { p.lat = 3; p.win = 0; p.solid = false; } else if (L.H > 42 && j < 6 && p.lat == 0) p.lat = L.q.y < 0.22 ? 1 : L.q.y < 0.5 ? 2 : 0;
    p.top = L.H + L.H2 + L.H3; p.rnd = L.rnd;
    return p;
}

// 1 = solid. Buildings only ever loosen during a swell.
float condense() { return 1 - 0.3 * swell; }

// During a swell the horizon lifts very slightly. v is camera relative. (Mirrored in renderer.cpp.)
float3 bend(float3 v) {
    float r = max(v.x, 0); v.y += swell * r * r * 0.00005;
    return v;
}
float3 cellToView(int2 cell, float3 local) {    // camera-relative position
    int2 d = cell - camCell;
    return float3(d.x * PITCH + local.x - camPos.x, local.y - camPos.y, d.y * PITCH + local.z - camPos.z);
}
float hash12(float2 p) { float3 q = frac(p.xyx * 0.1031); q += dot(q, q.yzx + 33.33); return frac((q.x + q.y) * q.z); }
float ign(float2 p) { return frac(52.9829189 * frac(dot(p, float2(0.06711056, 0.00583715)))); }

// ---- parts as laid out on the GPU once per frame by layout.hlsl ----
static const uint SLOTS = 64, FIXED = 60;       // per block; the last four are ground and decks, which only occlude
struct PartRec { float4 a, b, c, d, e; uint4 f; };
#define F_ROUND 1u
#define F_SOLID 2u
#define F_FIXED 4u
#define F_SCREEN 8u
#define F_SITE 16u
#define F_RIM 32u         // something stands on this roof: keep to the edges
uint wallOf(uint f) { return (f >> 16) & 15; }
uint roofOf(uint f) { return (f >> 20) & 15; }
// Windows across and up one face. Every building has its own bay width.
float2 bays(Part P, float len, float H) { return max(1, floor(float2(len / (P.win == 2 ? 5.5 : 2.7 + 2.2 * frac(P.rnd.y * 13)), H / 3.7))); }
#define K_MEGA 16       // kind = block type, or K_MEGA + landmark type
PartRec packPart(Part p, uint flags, uint kind, float4 totals, float district) {
    PartRec r; r.a = float4(p.c, p.taper); r.b = float4(p.h, p.top); r.c = float4(p.ax, totals.x); r.d = float4(p.az, totals.y);
    r.e = float4(p.rnd, district); r.f = uint4(flags | (p.round > 0.5 ? F_ROUND : 0) | (p.solid ? F_SOLID : 0) | (uint)p.lat << 8 | (uint)p.win << 12, kind, asuint(totals.z), asuint(totals.w)); return r;
}
Part unpackPart(PartRec r) {
    Part p; uint f = r.f.x; p.c = r.a.xyz; p.taper = r.a.w; p.h = r.b.xyz; p.top = r.b.w; p.ax = r.c.xyz; p.az = r.d.xyz; p.rnd = r.e.xyz;
    p.round = f & F_ROUND ? 1 : 0; p.solid = (f & F_SOLID) != 0; p.lat = (f >> 8) & 15; p.win = (f >> 12) & 15; return p;
}
// How much there is to draw on a part: wall area, and metres of outline and of exposed structure.
float partLen(Part P, float pick, out float H) {
    H = 2 * P.h.y; return P.round > 0.5 ? TAU * P.h.x : 2 * (pick < 0.5 ? P.h.x : P.h.z);
}
float outlineLen(Part P, bool under) { float H = 2 * P.h.y; return (P.round > 0.5 ? 0.0 : 4.0) * H + (P.round > 0.5 ? TAU * P.h.x : 4 * (P.h.x + P.h.z)) * (under ? 2 : 1); }
float latticeLen(Part P, float len) {           // len = width of one face
    float H = 2 * P.h.y, faces = P.round > 0.5 ? 1 : 4;
    if (P.lat == 1) { float nn = max(3, round(len / 9)), m = max(1, round(H / (len / nn) / 1.6)); return nn * 2 * sqrt(H * H + len * len * m * m / (nn * nn)) * faces; }
    if (P.lat == 2) return max(1, round(H / len)) * len * 3.8 * faces;
    return (max(2, round(len / 6)) * H + max(2, round(H / 5)) * len) * faces;
}
