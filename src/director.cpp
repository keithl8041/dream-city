#include "director.h"
#include <algorithm>
#include <cmath>
#include <windows.h>

namespace {
constexpr double kTau = 6.283185307179586;
constexpr double kSlot = 270;       // one swell per slot, jittered: gaps of 3-5 minutes

double rnd(uint32_t seed, uint32_t k) {
    uint32_t h = seed * 2654435761u ^ (k + 0x9E3779B9u) * 2246822519u;
    h ^= h >> 15; h *= 2246822519u; h ^= h >> 13; h *= 3266489917u; h ^= h >> 16;
    return h / 4294967296.0;
}
double smooth(double a, double b, double x) { x = std::clamp((x - a) / (b - a), 0.0, 1.0); return x * x * (3 - 2 * x); }
double glide(double a, double b, double x) { x = std::clamp((x - a) / (b - a), 0.0, 1.0); return x * x * x * (x * (6 * x - 15) + 10); }     // softer still at both ends

// sky, mist low (w density), mist high (w brightness), warm, cool, edge, headlights, tail lights
const F4 kPalettes[5][8] = {
    // indigo night
    {{.010f,.014f,.045f,0},{.030f,.050f,.160f,1.0f},{.10f,.10f,.34f,.55f},{1.0f,.62f,.28f,0},{.38f,.55f,1.0f,0},{.30f,.42f,1.0f,0},{1.0f,.86f,.66f,0},{1.0f,.10f,.07f,0}},
    // amber dusk
    {{.050f,.022f,.050f,0},{.200f,.070f,.060f,1.1f},{.42f,.17f,.13f,.60f},{1.0f,.55f,.18f,0},{1.0f,.45f,.48f,0},{.95f,.42f,.26f,0},{1.0f,.84f,.58f,0},{1.0f,.09f,.10f,0}},
    // teal mist
    {{.006f,.030f,.036f,0},{.020f,.115f,.120f,1.3f},{.07f,.28f,.27f,.62f},{1.0f,.78f,.42f,0},{.25f,.95f,.82f,0},{.16f,.80f,.78f,0},{.92f,1.0f,.86f,0},{1.0f,.22f,.10f,0}},
    // pearl dawn
    {{.120f,.090f,.170f,0},{.340f,.210f,.300f,1.5f},{.62f,.40f,.46f,.74f},{1.0f,.68f,.42f,0},{.66f,.70f,1.0f,0},{1.0f,.60f,.80f,0},{1.0f,.95f,.84f,0},{1.0f,.32f,.28f,0}},
    // violet neon
    {{.024f,.008f,.050f,0},{.110f,.028f,.170f,1.0f},{.28f,.08f,.36f,.58f},{1.0f,.42f,.58f,0},{.22f,.72f,1.0f,0},{.86f,.24f,1.0f,0},{.80f,.92f,1.0f,0},{1.0f,.08f,.36f,0}},
};
}

double swellCentre(uint32_t seed, int k) {     // the first one waits until the first low pass is over
    return k == 0 ? 195 + 20 * rnd(seed, 100) : k * kSlot + 135 + 60 * (rnd(seed, 100 + k) - 0.5);
}

namespace {
struct Path { double a, b, x0, z0; };
Path startAt(uint32_t seed, uint32_t attempt) {
    uint32_t n = attempt * 1000;
    return {kTau * rnd(seed, 3), kTau * rnd(seed, 4), std::floor(rnd(seed, 5 + n) * 20000 + 200) * 96, std::floor(rnd(seed, 6 + n) * 20000 + 200) * 96};
}
Path path(uint32_t seed);
double pathX(const Path& p, double t) { return p.x0 + 20 * t + 90 * std::sin(t * 0.021 + p.a); }     // always forwards along +x
double highZ(const Path& p, double t) { return p.z0 + 260 * std::sin(t * 0.0083 + p.b) + 70 * std::sin(t * 0.019 + p.a); }

// Low passes: between swells the camera lines up with a boulevard, sinks between the towers, and climbs away.
struct Pass { double from = 0, to = 0, z = 0; bool on = false; };     // from..to = time spent low, or hopping between two lows
constexpr double kAlign = 72, kSink = 66, kHold = 16, kLead = 32;       // seconds
constexpr double kLowY = 92;
// Long, slow glides: most of a minute each way. They may overlap the faint ends of a swell, the low stretch never does.

bool riverNear(const Path& p, double t) {
    int a = (int)(pathX(p, t - 50) / 96), b = (int)(pathX(p, t + 50) / 96);
    for (int c = a; c <= b; c++) if ((c & 63) >= 30 && (c & 63) <= 36) return true;
    return false;
}
struct Gap { Pass p[2]; double z = 0; bool on = false; };
Gap findPasses(uint32_t seed, int k, const Path& p) {      // in the gap before swell k
    Gap g;
    double lo = k == 0 ? 14 + kSink : swellCentre(seed, k - 1) + 8 + kSink + kHold, hi = swellCentre(seed, k) - kSink - kHold, best = 480;
    for (int two = 1; two >= 0 && !g.on; two--) {
        double gapLen = std::min(hi - lo, 175.0);
        if (two && gapLen < 2 * (kSink + kHold) + 8) continue;
        for (double m = lo; m <= (two ? hi - gapLen : hi); m += 3) {
            bool river = riverNear(p, m) || (two && riverNear(p, m + gapLen));
            double zb = highZ(p, m); int j0 = (int)std::lround(zb / 480);
            for (int j = j0 - 1; j <= j0 + 1; j++) {
                double away = std::fabs(j * 480.0 - zb);
                bool line = (pcg3(0, (uint32_t)(j * 5), seed + 91u * 7919u).x >> 8) / 16777216.0 >= 0.45;      // mirrors lineX()
                double cost = away + (line ? 150 : 0) + 0.2 * std::fabs(m - (lo + hi) / 2);
                if (away > 400 || cost >= best || (line && river)) continue;     // open boulevards have low bridges, the others tall pylons
                best = cost; g.on = true; g.z = j * 480.0;
                g.p[0] = {m - kHold, m + kHold, 0, true};
                g.p[1] = two ? Pass{m + gapLen - kHold, m + gapLen + kHold, 0, true} : Pass{};
            }
        }
    }
    return g;
}
Path path(uint32_t seed) {      // begin somewhere that offers an early low pass
    static thread_local struct { uint32_t seed; bool set = false; Path p; } memo;
    if (!memo.set || memo.seed != seed) {
        uint32_t i = 0; while (i < 15 && !findPasses(seed, 0, startAt(seed, i)).on) i++;
        memo = {seed, true, startAt(seed, i)};
    }
    return memo.p;
}
const Gap& passes(uint32_t seed, int k) {   // remembers the answer: it is asked for many times a frame
    static thread_local struct { uint32_t seed; int k = -1; Gap g; } memo[8];
    auto& m = memo[k & 7];
    if (m.k != k || m.seed != seed) m = {seed, k, findPasses(seed, k, path(seed))};
    return m.g;
}
// low = how far down, across = sideways shift from the high path
void lowPass(uint32_t seed, const Path& p, double t, double& low, double& across) {
    low = across = 0;
    static const bool off = GetEnvironmentVariableA("DREAM_HIGH", nullptr, 0) > 0;     // for comparing pictures
    int k0 = (int)std::floor(t / kSlot);
    for (int k = std::max(k0 - 1, 0); k <= k0 + 2 && !off; k++) {
        const Gap& g = passes(seed, k); if (!g.on) continue;
        for (auto& q : g.p) if (q.on) low = std::max(low, glide(q.from - kSink, q.from, t) * (1 - glide(q.to, q.to + kSink, t)));
        double in = g.p[0].from - kSink + kLead, out = (g.p[1].on ? g.p[1].to : g.p[0].to) + kSink - kLead;
        across += glide(in - kAlign, in, t) * (1 - glide(out, out + kAlign, t)) * (g.z - highZ(p, t));
    }
}
V3 pathAt(uint32_t seed, const Path& p, double t, double& low, double& across) {
    lowPass(seed, p, t, low, across);
    double y = 272 + 34 * std::sin(t * 0.017 + p.b) + 14 * std::sin(t * 0.041 + p.a);
    return {pathX(p, t), y + (kLowY + 5 * std::sin(t * 0.09) - y) * low, highZ(p, t) + across};
}
}

U3 pcg3(uint32_t x, uint32_t y, uint32_t z) {
    auto lcg = [](uint32_t v) { return v * 1664525u + 1013904223u; };
    U3 v{lcg(x), lcg(y), lcg(z)};
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v.x ^= v.x >> 16; v.y ^= v.y >> 16; v.z ^= v.z >> 16;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return v;
}

void flightPath(uint32_t seed, double x, double& z, double& y) {
    Path p = path(seed); double t = (x - p.x0) / 20, low, across;
    for (int i = 0; i < 12; i++) t -= (pathX(p, t) - x) / (20 + 1.89 * std::cos(t * 0.021 + p.a));
    V3 v = pathAt(seed, p, t, low, across); z = v.z; y = v.y;
}

Scene direct(uint32_t seed, double t) {
    Scene s{};
    int k = (int)std::floor(t / kSlot);

    for (int i = k - 1; i <= k + 1; i++) {
        if (i < 0) continue;
        double d = t - swellCentre(seed, i);
        s.swell = std::max(s.swell, smooth(-48, -3, d) * (1 - smooth(8, 42, d)) * (0.75 + 0.25 * rnd(seed, 300 + i)));
    }
    s.hueRate = 0.15 * s.swell * std::sin(t * 0.031 + 9 * rnd(seed, 8));

    // palettes step through all five without repeats, changing slowly from one swell to the next
    int c = t >= swellCentre(seed, k) ? k : k - 1;
    double c0 = c < 0 ? -200 : swellCentre(seed, c), c1 = swellCentre(seed, c + 1);
    double m = smooth(0.25, 1.0, (t - c0) / (c1 - c0));
    int p0 = (int)(rnd(seed, 1) * 5), step = 1 + (int)(rnd(seed, 2) * 4);
    auto& A = kPalettes[(p0 + step * (c + 1)) % 5];
    auto& B = kPalettes[(p0 + step * (c + 2)) % 5];
    float mf = (float)m;
    for (int i = 0; i < 8; i++)
        s.pal[i] = {A[i].x + (B[i].x - A[i].x) * mf, A[i].y + (B[i].y - A[i].y) * mf, A[i].z + (B[i].z - A[i].z) * mf, A[i].w + (B[i].w - A[i].w) * mf};

    Path p = path(seed); double a = p.a, b = p.b;
    double across, next, unused;
    s.pos = pathAt(seed, p, t, s.low, across); lowPass(seed, p, t + 0.5, unused, next);
    // while low: look down the street rather than down at it; while changing lanes: turn into it
    double yaw = (0.24 * std::sin(t * 0.0127 + a) + 0.05 * std::sin(t * 0.037 + b)) * (1 - 0.7 * s.low) + 0.7 * std::atan((next - across) * 2 / 20);
    double pitch = 0.39 + 0.10 * std::sin(t * 0.0143 + b); pitch += (0.15 + 0.04 * std::sin(t * 0.05 + a) - pitch) * s.low;
    double roll = 0.035 * std::sin(t * 0.023 + a) * (1 - 0.5 * s.low);
    double cy = std::cos(yaw), sy = std::sin(yaw), cp = std::cos(pitch), sp = std::sin(pitch);
    s.fwd = {cy * cp, -sp, sy * cp};
    V3 r{-sy, 0, cy}, u{cy * sp, cp, sy * sp};
    double cr = std::cos(roll), sr = std::sin(roll);
    s.right = {r.x * cr + u.x * sr, r.y * cr + u.y * sr, r.z * cr + u.z * sr};
    s.up = {u.x * cr - r.x * sr, u.y * cr - r.y * sr, u.z * cr - r.z * sr};
    return s;
}
