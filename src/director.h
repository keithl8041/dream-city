#pragma once
#include <cstdint>

struct V3 { double x, y, z; };
struct F4 { float x, y, z, w; };

// Everything about a moment in time. A pure function of (seed, time): no state to drift.
struct Scene {
    V3 pos;                 // world metres
    V3 right, up, fwd;
    double swell;           // 0 calm .. 1 full dream
    double hueRate;
    F4 pal[8];
};

constexpr double kTanHalfV = 0.3839;    // 42 degree vertical field of view
Scene direct(uint32_t seed, double t);
// Where the flight path crosses world x: its z and its height there.
void flightPath(uint32_t seed, double x, double& z, double& y);
double swellCentre(uint32_t seed, int k);
