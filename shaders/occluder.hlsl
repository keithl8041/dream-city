// Solid prisms for buildings + ground, water and elevated decks, depth only.
#include "common.hlsli"
struct Cell { int2 id; float clear, cap; };
StructuredBuffer<Cell> cells : register(t0);
static const uint SIDES = 12, VERTS = 132;      // VERTS per part, mirrored in renderer.cpp
float2 rim(uint i, bool rnd) {                  // the same 12 points describe a cylinder or, collapsed in threes, a box
    i %= SIDES;
    if (rnd) { float a = i * (TAU / SIDES); return float2(cos(a), sin(a)); }
    uint q = i / 3; return float2(q == 0 || q == 3 ? 1 : -1, q < 2 ? 1 : -1);
}
float3 prism(uint v, bool rnd) {
    if (v < SIDES * 6) {
        uint s = v / 6, k = v % 6; bool next = k == 1 || k == 2 || k == 4, up = k == 2 || k == 4 || k == 5;
        float2 r = rim(s + (next ? 1 : 0), rnd); return float3(r.x, up ? 1 : -1, r.y);
    }
    v -= SIDES * 6; bool top = v >= 30; v %= 30; uint t = v / 3, k = v % 3;
    float2 r = rim(k == 0 ? 0 : t + k, rnd); return float3(r.x, top ? 1 : -1, r.y);
}
float4 main(uint vid : SV_VertexID, uint iid : SV_InstanceID) : SV_Position {
    const float4 NOWHERE = float4(0, 0, 0, -1);
    int2 cell = cells[iid].id; gClear = cells[iid].clear; gCap = cells[iid].cap; uint k = vid / VERTS;
    Part p = box(0, 0, 0); bool fixedPart = true, river = isRiver(cell.x);
    if (k < NPARTS) {
        if (river) return NOWHERE;
        int mt = megaType(cell); fixedPart = false;
        if (mt >= 0) { if (k < megaParts(mt)) p = megaPart(cell, mt, k); }
        else {
            int bt = blockType(cell);
            if (bt == B_LOTS) { if (k < 12) p = lotPart(getLot(cell, k & 3), k >> 2); }
            else if (bt != B_PARK) { int v = blockVariant(cell); if (k < blockParts(bt, v)) p = blockPart(cell, bt, v, k); }
        }
        if (!p.solid) return NOWHERE;
    }
    else if (k == 24) p = box(float3(48, river ? WATER_Y - 1 : -1, 48), float3(48, 1, 48), 0);
    else if (k == 25) { int l = lineZ(cell.x); if (l != L_NONE && l != L_TUBE) p = box(float3(0, lineY(l, true) + (l == L_HANGING ? 1 : -1.2), 48), float3(l == L_HANGING ? 0.8 : lineHalf(l, true), 0.9, 48), 0); }
    else if (k == 26) { int l = lineX(cell.y); if (l != L_NONE) p = box(float3(48, lineY(l, false) - 1.2, 0), float3(48, 0.9, lineHalf(l, false)), 0); }
    else if (river && boulevard(cell.y)) p = box(float3(48, -1, 0), float3(48, 0.8, 12), 0);
    if (p.h.y <= 0) return NOWHERE;
    if (!fixedPart) p.h.xz *= 1 - 0.4 * swell;       // never vertically: stacked parts must stay joined
    float3 v = bend(cellToView(cell, partPoint(p, prism(vid % VERTS, p.round > 0.5))));
    float z = dot(v, camFwd.xyz);
    return float4(dot(v, camRight.xyz) / camRight.w, dot(v, camUp.xyz) / camUp.w, camFwd.w, z); // reversed infinite Z
}
