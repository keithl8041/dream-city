// Builds every visible block once per frame: its parts, how to share motes between them, and what hides what.
#include "common.hlsli"
StructuredBuffer<Cell> cells : register(t0);
RWStructuredBuffer<PartRec> parts : register(u0);   // SLOTS per block
RWStructuredBuffer<float4> cdf : register(u1);      // running share of wall area, line length, detailed wall area and detailed roof area
RWStructuredBuffer<uint> occluders : register(u2);  // indices of solid parts
RWBuffer<uint> args : register(u3);                 // their indirect draw
groupshared float4 sizes[SLOTS];

[numthreads(64, 1, 1)]
void main(uint3 gid : SV_GroupID, uint k : SV_GroupIndex) {
    Cell C = cells[gid.x]; int2 cell = C.id; setPath(C);
    bool river = isRiver(cell.x); int mt = megaType(cell), bt = blockType(cell); uint flags = 0;
    Part p = box(0, 0, 0); float share = 1;
    if (k < FIXED && !river) {
        if (mt >= 0) { if (k < megaParts(mt)) { p = megaPart(cell, mt, k); flags |= gWall << 16 | gRoof << 20; if (gRoof != R_HELIPAD && p.h.y > 1) flags |= F_RIM; } }
        else if (bt == B_LOTS) {
            uint j = k >> 2;
            if (j < LOTPARTS) {
                Lot L = getLot(cell, k & 3); p = lotPart(L, j); float all = 0;
                [loop] for (uint t = 0; t < LOTPARTS; t++) { Part q = lotPart(L, t); all += (q.h.x + q.h.z) * q.h.y; }
                share = (p.h.x + p.h.z) * p.h.y / max(all, 1e-3);
                if (L.site) flags |= F_SITE;
                else if (p.h.y > 0) {
                    if (j == 0 && L.plan == PLAN_BOX && !L.round && L.H > 34 && L.rnd.x > 0.62) flags |= F_SCREEN;
                    float w = frac(L.s.z * 11 + L.s.x * 3); uint wall = 1 + (uint)(w * 11);
                    if (j < 6 || j == 8) flags |= wall << 16; else if (j == 7) flags |= W_LEDGE << 16; else if (j > 8) flags |= W_PLATE << 16;
                    bool last = j < 5 ? L.H2 + L.H3 <= 0 && (j == 0 || (L.plan == PLAN_GARDEN && j == 1) || (L.plan == PLAN_STEP && j == 2)) : j == 5 && L.H3 <= 0;
                    if (L.plan == PLAN_GARDEN && j == 0) flags |= R_GARDEN << 20;
                    else if (L.plan == PLAN_STEP && j < 2) flags |= (L.s.y < 0.5 ? R_GARDEN : R_BAR) << 20;
                    else if (L.plan != PLAN_BOX && j == 1 && p.h.y > 6 && L.plan != PLAN_GARDEN) flags |= (1 + (uint)(frac(L.s.y * 17) * 8)) << 20;
                    else if (j == 7) flags |= F_RIM | (L.s.y < 0.5 ? R_POOL : R_GARDEN) << 20;
                    else if (last) flags |= (1 + (uint)(frac(L.s.x * 23 + L.s.z) * 8)) << 20;
                }
            }
        }
        else if (bt != B_PARK) { int v = blockVariant(cell); if (k < blockParts(bt, v)) p = blockPart(cell, bt, v, k);
            if (p.h.y > 0 && bt != B_DOME) {
                float3 r = cellHash(cell, 200 + k); uint wall, roof = 0;
                if (bt == B_HOMES) { wall = v % 4 == 1 ? W_BAY : v % 4 == 2 ? W_LEDGE : W_BALCONY; if (min(p.h.x, p.h.z) > 4) roof = r.x < 0.5 ? R_GARDEN : r.x < 0.7 ? R_SOLAR : r.x < 0.85 ? R_TANK : R_BAR; }
                else if (bt == B_OLD) { wall = k >= 12 ? W_NONE : r.y < 0.35 ? W_STAIR : r.y < 0.65 ? W_PIPE : r.y < 0.85 ? W_BALCONY : W_LEDGE; if (k < 12) roof = r.x < 0.35 ? R_FANS : r.x < 0.55 ? R_BAR : r.x < 0.7 ? R_DISH : r.x < 0.85 ? R_SOLAR : R_GARDEN; }
                else { wall = r.y < 0.6 ? W_PIPE : W_PLATE; if (p.round < 0.5 && min(p.h.x, p.h.z) > 4) roof = r.x < 0.6 ? R_FANS : R_SOLAR; }
                flags |= wall << 16 | roof << 20;
            } }
    } else if (k >= FIXED) {
        flags |= F_FIXED;
        if (k == 60) p = box(float3(48, river ? WATER_Y - 1 : -1, 48), float3(48, 1, 48), 0);
        else if (k == 61) { int l = lineZ(cell.x); if (l != L_NONE && l != L_TUBE) p = box(float3(0, lineY(l, true) + (l == L_HANGING ? 1 : -1.2), 48), float3(l == L_HANGING ? 0.8 : lineHalf(l, true), 0.9, 48), 0); }
        else if (k == 62) { int l = lineX(cell.y); if (l != L_NONE) p = box(float3(48, lineY(l, false) - 1.2, 0), float3(48, 0.9, lineHalf(l, false)), 0); }
        else if (river && boulevard(cell.y)) p = box(float3(48, -1, 0), float3(48, 0.8, 12), 0);
    }
    bool live = p.h.y > 0;
    float4 mine = 0;
    if (live && k < FIXED) {
        mine.x = 2 * (p.h.x + p.h.z) * p.h.y;
        mine.y = outlineLen(p, mt >= 0);
        if (p.lat > 0) { float w = p.h.x / (p.h.x + p.h.z); mine.y = 0.4 * mine.y + 0.6 * (p.round > 0.5 ? latticeLen(p, TAU * p.h.x) : lerp(latticeLen(p, 2 * p.h.z), latticeLen(p, 2 * p.h.x), w)); }
        mine.y *= share;
        if (wallOf(flags)) mine.z = mine.x;
        if (roofOf(flags)) mine.w = 4 * p.h.x * p.h.z * p.taper * p.taper;
    }
    sizes[k] = mine;
    GroupMemoryBarrierWithGroupSync();
    float4 upTo = 0, total = 0;
    [loop] for (uint i = 0; i < SLOTS; i++) { total += sizes[i]; if (i <= k) upTo += sizes[i]; }

    uint at = gid.x * SLOTS + k;
    float district = 0.65 + 0.7 * smoothstep(0.35, 0.8, cellNoise(cell, 2, 5) + 0.25 * osc(0.05, cellNoise(cell, 3, 6) * 12));
    parts[at] = packPart(p, flags, mt >= 0 ? K_MEGA + mt : bt, total, district);
    cdf[at] = upTo / max(total, 1e-3);
    if (live && p.solid) { uint n; InterlockedAdd(args[1], 1, n); occluders[n] = at; }
}
