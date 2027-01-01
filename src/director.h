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
    double low;             // 1 during a low pass between the towers
    F4 pal[8];
};

constexpr double kTanHalfV = 0.3839;    // 42 degree vertical field of view
Scene direct(uint32_t seed, double t);
// The city's hash, as in common.hlsli.
struct U3 { uint32_t x, y, z; };
U3 pcg3(uint32_t x, uint32_t y, uint32_t z);
// Where the flight path crosses world x: its z and its height there.
void flightPath(uint32_t seed, double x, double& z, double& y);
double swellCentre(uint32_t seed, int k);
