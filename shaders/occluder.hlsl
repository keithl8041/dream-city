// Solid prisms for buildings + ground, water and elevated decks, depth only. One instance per solid part.
#include "common.hlsli"
StructuredBuffer<Cell> cells : register(t0);
StructuredBuffer<PartRec> parts : register(t1);
StructuredBuffer<uint> occluders : register(t2);
static const uint SIDES = 12;      // 132 vertices each, mirrored in renderer.cpp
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
struct Out { float4 pos : SV_Position; nointerpolation uint id : ID; };
uint IdPS(Out i) : SV_Target { return i.id; }
Out main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint at = occluders[iid]; PartRec r = parts[at]; Part p = unpackPart(r);
    if (!(r.f.x & F_FIXED)) p.h.xz *= 1 - 0.4 * swell;      // never vertically: stacked parts must stay joined
    float3 v = bend(cellToView(cells[at / SLOTS].id, partPoint(p, prism(vid, p.round > 0.5))));
    float z = dot(v, camFwd.xyz);
    Out r2; r2.id = at % SLOTS < FIXED ? at + 1 : 0;
    r2.pos = float4(dot(v, camRight.xyz) / camRight.w, dot(v, camUp.xyz) / camUp.w, camFwd.w, z); // reversed infinite Z
    return r2;
}
