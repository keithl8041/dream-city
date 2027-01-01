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
    int win;        // 0 blank, 1 offices, 2 sparse industrial, 3 neon sign, 4 glasshouse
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

// ---- landmarks: one per 4x4 blocks, most of the time. Placement is mirrored by megaCell() in renderer.cpp ----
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
    if (gClear <= (r >= 14 && (r - 14) % 9u == 2 ? 122.0 : 87.0)) return -1;     // mirrored by megaCell()
    if (r < 4) return M_ELEVATOR;
    if (r < 14) return M_LAUNCH;
    r = (r - 14) % 9u; return r < 7 ? (int)r : r == 7 ? M_PYRAMID : M_HYPER;
}
uint megaParts(int t) {
    return t == M_RING ? 23 : t == M_CANTILEVER ? 13 : t == M_SPHERE ? 20 : t == M_ELEVATOR ? 13 : t == M_PYRAMID ? 11 : t == M_LAUNCH ? 19 : 24;
}
float2 blockMid(int2 cell) {
    return (float2(roadHalfX(cell.x), roadHalfZ(cell.y)) + PITCH - float2(roadHalfX(cell.x + 1), roadHalfZ(cell.y + 1))) * 0.5;
}
// Launch pads run a three minute cycle. x = rocket height above the pad, y = visibility, z = seconds since ignition
float3 launchState(int2 cell) {
    float s = frac(scroll(1.0 / 180) + cellHash(cell, 52).x) * 180, t = s - 150;
    return float3(t > 2 ? 5.5 * (t - 2) * (t - 2) : 0, smoothstep(22, 45, s), t);
}

Part megaPart(int2 cell, int type, uint k) {
    float3 r = cellHash(cell, 50), q = cellHash(cell, 51);
    float2 m = blockMid(cell); float f = (k + 0.5) / 24.0, yaw0 = floor(r.y * 2) * 1.5707963, sg = q.x < 0.5 ? -1 : 1;
    Part p = box(0, 0, 0);
    if (type == M_TWIST) {          // diagrid tube, heaviest at the base
        float H = 300 + 130 * r.x, w = 26 * (1 - 0.6 * f);
        p = box(float3(m.x, H * f, m.y), float3(w, H / 48, w), sg * f * (1.0 + 1.2 * r.z)); p.lat = 1; p.top = H;
    } else if (type == M_DIAMOND) { // floats: ground emitter, receiver plate, hull
        if (k == 23) p = cyl(float3(m.x, 4, m.y), 25, 4, 0.8);
        else if (k == 22) p = cyl(float3(m.x, 101 + 5 * osc(0.12, q.y * 9), m.y), 9, 2.5, 1.5);
        else {
            float g = (k + 0.5) / 22.0, y = 108 + 185 * g + 5 * osc(0.12, q.y * 9), w = g < 0.66 ? lerp(5, 44, g / 0.66) : lerp(44, 8, (g - 0.66) / 0.34);
            p = box(float3(m.x, y, m.y), float3(w, 185 / 44.0 * 0.82, w), 0.785 * r.z + camPos.w * (TAU * 6 / TWRAP) * sg);
        }
        if (k >= 22) p.win = 0; p.top = 300;
    } else if (type == M_RING) {    // floats above an emitter
        if (k == 22) { p = cyl(float3(m.x, 5, m.y), 27, 5, 0.75); p.win = 0; p.top = 10; }
        else {
            float a = (k + 0.5) / 22.0 * TAU, R = 72 + 18 * r.x, yw = yaw0 + 0.25 * osc(0.06, q.y * 9);
            float3 o = float3(cos(yw), 0, sin(yw)), t = -sin(a) * o + float3(0, cos(a), 0);
            p.c = float3(m.x, 118 + R + 4 * osc(0.1, q.z * 9), m.y) + (cos(a) * o + float3(0, sin(a), 0)) * R;
            p.h = float3(R * 0.1436, 7, 11); p.ax = t; p.az = float3(-sin(yw), 0, cos(yw)); p.top = 250;
        }
    } else if (type == M_HELIX) {   // two strands tied to a central core by floor plates
        float H = 300 + 90 * r.x; p.top = H;
        if (k < 18) {
            uint s = k & 1; float g = ((k >> 1) + 0.5) / 9.0, a = g * (3.6 + 1.5 * r.z) * sg + s * 3.1415927;
            p = box(float3(m.x + 19 * cos(a), H * g, m.y + 19 * sin(a)), float3(9, H / 18 * 1.04, 10), a);
        } else if (k == 18) { p = cyl(float3(m.x, H * 0.52, m.y), 7, H * 0.52, 0.7); p.lat = 1; }
        else { p = cyl(float3(m.x, H * (k - 18.5) / 5.0, m.y), 25, 1.6, 1); p.win = 0; }
        p.top = H;
    } else if (type == M_CANTILEVER) {  // blocks hung off a braced core in balanced pairs
        float H = 330;
        if (k == 0) { p = box(float3(m.x, H * 0.5, m.y), float3(7.5, H * 0.5, 7.5), yaw0); p.lat = 2; p.taper = 0.8; }
        else if (k == 11) { p = cyl(float3(m.x, H + 22, m.y), 1.6, 22, 0.2); p.win = 0; }
        else if (k == 12) { p = box(float3(m.x, 7, m.y), float3(28, 7, 28), yaw0); p.taper = 0.85; }
        else {
            uint pr = (k - 1) >> 1; float side = (k & 1) ? 1 : -1, ang = yaw0 + (pr & 1) * 1.5707963;
            float2 d = float2(cos(ang), sin(ang)) * side * (21 - pr);
            p = box(float3(m.x + d.x, 48 + pr * 58 + ((k & 1) ? 0 : 7), m.y + d.y), float3(15 - pr * 0.8, 13 + 5 * frac(r.x * 9 + k * 0.37), 15 - pr), ang);
        }
        p.top = H;
    } else if (type == M_SPHERE) {  // globe on a flared stem
        if (k == 18) { p = cyl(float3(m.x, 96, m.y), 15, 96, 0.42); p.lat = 1; }
        else if (k == 19) p = cyl(float3(m.x, 6, m.y), 32, 6, 0.72);
        else { float g = (k + 0.5) / 9.0 - 1, R = 47; p = cyl(float3(m.x, 228 + g * R, m.y), R * sqrt(1 - g * g), R / 18 * 0.84, 1); }
        p.top = 330;
    } else if (type == M_ARCH) {    // catenary twins: pure compression, tied by bridges
        float H = 290 + 80 * r.x, yw = yaw0 + 0.4 * (r.z - 0.5); float2 d = float2(cos(yw), sin(yw)); p.top = H;
        if (k < 20) {
            float s = k & 1 ? 1 : -1, g = ((k >> 1) + 0.5) / 10.0, lean = 34 * (1 - g * g) * s;
            p = box(float3(m.x + d.x * lean, H * g, m.y + d.y * lean), float3(13 - 6 * g, H / 20, 18 - 8 * g), yw); p.lat = 2;
        } else if (k < 23) { float g = 0.28 + 0.22 * (k - 20); p = box(float3(m.x, H * g, m.y), float3(34 * (1 - g * g), 3.2, 6), yw); }
        else { p = box(float3(m.x, 4, m.y), float3(33, 4, 26), yw); p.win = 0; }
        p.top = H;
    } else if (type == M_ELEVATOR) {    // space elevator anchor station
        if (k < 5) { p = cyl(float3(m.x, 14 + 25 * k, m.y), 34 - 6.2 * k, 12.5, 0.84); p.lat = k & 1; }
        else if (k < 9) { float a = (k - 5) * 1.5707963 + 0.785; p = box(float3(m.x + 38 * cos(a), 36, m.y + 38 * sin(a)), float3(4.5, 36, 4.5), a); p.taper = 0.5; p.lat = 2; }
        else { float a = (k - 9) * 1.5707963 + 0.785; p = box(float3(m.x + 23 * cos(a), 42, m.y + 23 * sin(a)), float3(15, 1.5, 2), a); p.win = 0; }
        p.top = 139;
    } else if (type == M_PYRAMID) { // the corporation
        if (k < 5) { float w = 36 - 5.6 * k; p = box(float3(m.x, 17 + 34 * k, m.y), float3(w, 16.5, w), 0); p.taper = 0.86; }
        else if (k < 9) { float2 s = float2(k & 1 ? 1 : -1, k > 6 ? 1 : -1) * 33; p = box(float3(m.x + s.x, 52, m.y + s.y), float3(3.6, 52, 3.6), 0); p.taper = 0.6; p.lat = 2; }
        else if (k == 9) { p = box(float3(m.x, 180, m.y), float3(9, 10, 9), 0); p.taper = 1.9; }
        else { p = cyl(float3(m.x, 210, m.y), 1.5, 20, 0.2); p.win = 0; }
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
        else if (k < 9) { float open = smoothstep(-6, 0, ls.z) * 1.3; p = box(float3(o.x + 8 + 5 * open, 32 + 22 * (k - 6), o.y + 4 * open), float3(4.5, 0.9, 1.1), open); p.win = 0; }
        else if (k == 9) { p = box(float3(o.x, 4, o.y), float3(19, 4, 17), 0); p.taper = 0.85; p.win = 0; }
        else if (k < 14) { float2 s = float2(k & 1 ? 1 : -1, k > 11 ? 1 : -1); p = cyl(float3(o.x + s.x * 21, 56, o.y + s.y * 21), 0.9, 56, 0.3); p.win = 0; }
        else if (k < 18) { p = cyl(float3(m.x - 24 + 13 * (k - 14), 6, m.y + 29), 5.4, 6, 0.9); p.win = 2; }
        else { p = box(float3(m.x + 24, 40, m.y + 12), float3(10, 40, 12), 0); p.win = 2; }
        p.top = 110;
    } else {                        // hyperboloid: a waisted tube spun from straight members
        float H = 310 + 70 * r.x, w = 29 * sqrt(0.28 + 2.1 * (f - 0.6) * (f - 0.6));
        p = cyl(float3(m.x, H * f, m.y), w, H / 48, 1); p.lat = 1; p.top = H;
    }
    p.rnd = float3(r.z, q.y, q.z);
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
