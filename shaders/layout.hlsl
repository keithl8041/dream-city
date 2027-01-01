// Builds every visible block once per frame: its parts, how to share motes between them, and what hides what.
#include "common.hlsli"
StructuredBuffer<Cell> cells : register(t0);
RWStructuredBuffer<PartRec> parts : register(u0);   // SLOTS per block
RWStructuredBuffer<float2> cdf : register(u1);      // running share of wall area (x) and line length (y)
RWStructuredBuffer<uint> occluders : register(u2);  // indices of solid parts
RWBuffer<uint> args : register(u3);                 // their indirect draw
groupshared float2 sizes[SLOTS];

[numthreads(64, 1, 1)]
void main(uint3 gid : SV_GroupID, uint k : SV_GroupIndex) {
    Cell C = cells[gid.x]; int2 cell = C.id; setPath(C);
    bool river = isRiver(cell.x); int mt = megaType(cell), bt = blockType(cell); uint flags = 0;
    Part p = box(0, 0, 0); float share = 1;
    if (k < FIXED && !river) {
        if (mt >= 0) { if (k < megaParts(mt)) p = megaPart(cell, mt, k); }
        else if (bt == B_LOTS) {
            if (k < 12) {
                Lot L = getLot(cell, k & 3); p = lotPart(L, k >> 2);
                float3 ar; [unroll] for (uint t = 0; t < 3; t++) { Part q = lotPart(L, t); ar[t] = (q.h.x + q.h.z) * q.h.y; }
                share = ar[k >> 2] / max(dot(ar, 1), 1e-3);
                if (L.site) flags |= F_SITE;
                if (k < 4 && !L.site && !L.round && L.H > 34 && L.rnd.x > 0.62) flags |= F_SCREEN;
            }
        }
        else if (bt != B_PARK) { int v = blockVariant(cell); if (k < blockParts(bt, v)) p = blockPart(cell, bt, v, k); }
    } else if (k >= FIXED) {
        flags |= F_FIXED;
        if (k == 60) p = box(float3(48, river ? WATER_Y - 1 : -1, 48), float3(48, 1, 48), 0);
        else if (k == 61) { int l = lineZ(cell.x); if (l != L_NONE && l != L_TUBE) p = box(float3(0, lineY(l, true) + (l == L_HANGING ? 1 : -1.2), 48), float3(l == L_HANGING ? 0.8 : lineHalf(l, true), 0.9, 48), 0); }
        else if (k == 62) { int l = lineX(cell.y); if (l != L_NONE) p = box(float3(48, lineY(l, false) - 1.2, 0), float3(48, 0.9, lineHalf(l, false)), 0); }
        else if (river && boulevard(cell.y)) p = box(float3(48, -1, 0), float3(48, 0.8, 12), 0);
    }
    bool live = p.h.y > 0;
    float2 mine = 0;
    if (live && k < FIXED) {
        mine.x = 2 * (p.h.x + p.h.z) * p.h.y;
        mine.y = outlineLen(p, mt >= 0);
        if (p.lat > 0) { float w = p.h.x / (p.h.x + p.h.z); mine.y = 0.4 * mine.y + 0.6 * (p.round > 0.5 ? latticeLen(p, TAU * p.h.x) : lerp(latticeLen(p, 2 * p.h.z), latticeLen(p, 2 * p.h.x), w)); }
        mine.y *= share;
    }
    sizes[k] = mine;
    GroupMemoryBarrierWithGroupSync();
    float2 upTo = 0, total = 0;
    [loop] for (uint i = 0; i < SLOTS; i++) { total += sizes[i]; if (i <= k) upTo += sizes[i]; }

    uint at = gid.x * SLOTS + k;
    float district = 0.65 + 0.7 * smoothstep(0.35, 0.8, cellNoise(cell, 2, 5) + 0.25 * osc(0.05, cellNoise(cell, 3, 6) * 12));
    parts[at] = packPart(p, flags, mt >= 0 ? K_MEGA + mt : bt, total, district);
    cdf[at] = upTo / max(total, 1e-3);
    if (live && p.solid) { uint n; InterlockedAdd(args[1], 1, n); occluders[n] = at; }
}
