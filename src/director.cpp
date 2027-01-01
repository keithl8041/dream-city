#include "director.h"
#include <algorithm>
#include <cmath>

namespace {
constexpr double kTau = 6.283185307179586;
constexpr double kSlot = 270;       // one swell per slot, jittered: gaps of 3-6 minutes

double rnd(uint32_t seed, uint32_t k) {
    uint32_t h = seed * 2654435761u ^ (k + 0x9E3779B9u) * 2246822519u;
    h ^= h >> 15; h *= 2246822519u; h ^= h >> 13; h *= 3266489917u; h ^= h >> 16;
    return h / 4294967296.0;
}
double smooth(double a, double b, double x) { x = std::clamp((x - a) / (b - a), 0.0, 1.0); return x * x * (3 - 2 * x); }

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

double swellCentre(uint32_t seed, int k) { return k * kSlot + 135 + 90 * (rnd(seed, 100 + k) - 0.5); }

namespace {
struct Path { double a, b, x0, z0; };
Path path(uint32_t seed) {
    return {kTau * rnd(seed, 3), kTau * rnd(seed, 4), std::floor(rnd(seed, 5) * 20000 + 200) * 96, std::floor(rnd(seed, 6) * 20000 + 200) * 96};
}
V3 pathAt(const Path& p, double t) {        // an unhurried glide, always forwards along +x
    return {p.x0 + 20 * t + 90 * std::sin(t * 0.021 + p.a),
            272 + 34 * std::sin(t * 0.017 + p.b) + 14 * std::sin(t * 0.041 + p.a),
            p.z0 + 260 * std::sin(t * 0.0083 + p.b) + 70 * std::sin(t * 0.019 + p.a)};
}
}

void flightPath(uint32_t seed, double x, double& z, double& y) {
    Path p = path(seed); double t = (x - p.x0) / 20;
    for (int i = 0; i < 12; i++) t -= (pathAt(p, t).x - x) / (20 + 1.89 * std::cos(t * 0.021 + p.a));
    V3 v = pathAt(p, t); z = v.z; y = v.y;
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
    s.pos = pathAt(p, t);
    double yaw = 0.24 * std::sin(t * 0.0127 + a) + 0.05 * std::sin(t * 0.037 + b);
    double pitch = 0.39 + 0.10 * std::sin(t * 0.0143 + b);
    double roll = 0.035 * std::sin(t * 0.023 + a);
    double cy = std::cos(yaw), sy = std::sin(yaw), cp = std::cos(pitch), sp = std::sin(pitch);
    s.fwd = {cy * cp, -sp, sy * cp};
    V3 r{-sy, 0, cy}, u{cy * sp, cp, sy * sp};
    double cr = std::cos(roll), sr = std::sin(roll);
    s.right = {r.x * cr + u.x * sr, r.y * cr + u.y * sr, r.z * cr + u.z * sr};
    s.up = {u.x * cr - r.x * sr, u.y * cr - r.y * sr, u.z * cr - r.z * sr};
    return s;
}
