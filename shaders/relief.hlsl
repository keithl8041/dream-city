// Solid balconies, fins, pods, shafts and machinery on nearby walls. The compute shader lists the pieces worth drawing,
// the vertex shader works out where each one goes. They grow out of the wall as you approach. Positions match detail.hlsl.
#include "walls.hlsli"
StructuredBuffer<Cell> cells : register(t0);
StructuredBuffer<PartRec> parts : register(t1);

struct Wall { float len, H; float2 cnt; uint type; float3 hf; uint3 k; };
Wall wallInfo(Part P, uint flags, int2 cell, uint pk, uint face) {
    Wall w; w.len = P.round > 0.5 ? TAU * P.h.x : 2 * (face < 2 ? P.h.x : P.h.z); w.H = 2 * P.h.y; w.cnt = bays(P, w.len, w.H); w.type = wallOf(flags);
    w.k = detailKey(cell, pk, face); w.hf = h3(w.k + uint3(0, 9, 0)); return w;
}
static const float2 AC = float2(5.3, 4.1);
uint mainPieces(Wall w) {
    uint a = (uint)w.cnt.x, b = (uint)w.cnt.y;
    return w.type == W_BALCONY || w.type == W_BAY ? a * b : w.type == W_LOUVRE ? a * b * 3 : w.type == W_FIN ? a + 1 : w.type == W_LEDGE ? b + 1
         : w.type == W_PIPE ? (uint)(w.len / 2.1) : w.type == W_CRATE ? a + b + 2 : w.type == W_CORE ? b + 1 : w.type == W_STAIR ? b : 0;
}
uint machinePieces(Wall w) { return w.type ? (uint)(w.len / AC.x) * (uint)(w.H / AC.y) : 0; }
// c, h = middle and half size in metres along, up and out. False if there is nothing at this place.
bool piece(Wall w, uint i, out float3 c, out float3 h) {
    c = h = 0; uint n = mainPieces(w), a = (uint)w.cnt.x; float2 b = float2(w.len, w.H) / w.cnt; float deep;
    if (i >= n) {
        i -= n; uint nx = (uint)(w.len / AC.x); float2 g = float2(i % nx, i / nx); uint id = (uint)g.x + (uint)g.y * 61u; float3 hg = h3(w.k + uint3(3, 0, id)), hh = h3(w.k + uint3(4, 0, id));
        c = float3((g + 0.2 + 0.6 * hg.yz) * AC, 0.35); c.y = max(1, round(c.y / b.y)) * b.y; h = float3(0.3 + 0.5 * hh.x, 0.25 + 0.3 * hh.y, 0.35); return hg.x < 0.4;
    }
    float x = i % a, y = i / a; float3 hc = h3(w.k + uint3(0, 0, (uint)x));
    if (w.type == W_BALCONY) { c = float3((x + 0.5) * b.x, y * b.y, 0.8); h = float3(b.x * 0.44, 0.1, 0.8); return hc.x > 0.25; }
    if (w.type == W_BAY) { float3 hw = h3(w.k + uint3(0, 0, 777u + i % a + (i / a) * 97u)); deep = 0.6 + 0.5 * hc.y; c = float3((x + 0.5) * b.x, (y + 0.5) * b.y, deep); h = float3(b.x * 0.42, b.y * 0.40, deep); return ((i % a + i / a) & 1) && hw.x < 0.8; }
    if (w.type == W_LOUVRE) { y = i / a; c = float3((x + 0.5) * b.x, (y + 0.5) * b.y / 3, 0.4); h = float3(b.x * 0.46, 0.05, 0.3); return hc.x < 0.55; }
    if (w.type == W_FIN) { uint every = w.hf.x < 0.5 ? 1 : 2; deep = 0.45 + 0.35 * w.hf.y; c = float3(i * b.x, w.H * 0.5, deep); h = float3(0.09, w.H * 0.5, deep); return i % every == 0; }
    if (w.type == W_LEDGE) { bool big = w.hf.y > 0.6 && (i & 7) == 7; deep = big ? 1.0 : 0.35; c = float3(w.len * 0.5, i * b.y, deep); h = float3(w.len * 0.5 + deep, big ? 0.6 : w.hf.x < 0.5 ? 0.12 : 0.5, deep); return true; }
    if (w.type == W_PIPE) { float r = 0.14 + 0.22 * h3(w.k + uint3(6, 0, i)).y; c = float3((i + 0.5) * 2.1, w.H * 0.5, 0.5); h = float3(r, w.H * 0.5, r); return h3(w.k + uint3(5, 0, i)).x < 0.45; }
    if (w.type == W_CRATE) { deep = 0.5 + 0.4 * w.hf.x; if (i <= a) { c = float3(i * b.x, w.H * 0.5, deep); h = float3(0.1, w.H * 0.5, deep); } else { c = float3(w.len * 0.5, (i - a - 1) * b.y, deep); h = float3(w.len * 0.5, 0.1, deep); } return true; }
    if (w.type == W_CORE) { float x0 = w.len * (0.3 + 0.4 * w.hf.x), wd = min(3.2, w.len * 0.16); c = float3(x0, w.H * 0.5, 1.1); h = float3(wd, w.H * 0.5, 1.1); if (i) { c = float3(x0, (i - 1) * b.y, 1.15); h = float3(wd + 0.15, 0.18, 1.25); } return true; }
    return false;
}

#ifdef LISTING
RWStructuredBuffer<uint2> pieces : register(u0);    // part, face << 28 | piece
RWBuffer<uint> args : register(u1);
[numthreads(64, 1, 1)]
void ListCS(uint3 gid : SV_GroupID, uint t : SV_GroupIndex) {       // one group per wall of each part: x = part, y = face
    uint at = gid.x, face = gid.y; PartRec R = parts[at]; Part P = unpackPart(R); int2 cell = cells[at / SLOTS].id;
    if (P.h.y <= 0 || !(R.f.x & F_SOLID) || !wallOf(R.f.x) || (P.round > 0.5 && face > 0)) return;
    float3 mid = cellToView(cell, P.c); if (length(mid) - length(P.h) > 290) return;
    float3 n; float3 o = skin(P, 0, 0, face, n); if (P.round < 0.5 && dot(cellToView(cell, o), n) > 0) return;      // faces away
    Wall w = wallInfo(P, R.f.x, cell, at % SLOTS, face); uint cap, st; pieces.GetDimensions(cap, st);
    uint count = min(mainPieces(w) + machinePieces(w), 6000);
    [loop] for (uint i = t; i < count; i += 64) {
        float3 c, h; if (!piece(w, i, c, h)) continue;
        float3 p = skin(P, c.x / w.len * 2 - 1, c.y / w.H * 2 - 1, face, n); float3 v = cellToView(cell, p);
        float z = dot(v, camFwd.xyz), r = length(h) + 2;
        if (length(v) - r > 290 || z < -r || dot(v, n) > r || abs(dot(v, camRight.xyz)) > max(z, 0) * camRight.w + 1.4 * r || abs(dot(v, camUp.xyz)) > max(z, 0) * camUp.w + 1.2 * r) continue;
        uint at2; InterlockedAdd(args[1], 1, at2);
        if (at2 < cap) pieces[at2] = uint2(at, face << 28 | i); else InterlockedAdd(args[1], -1);
    }
}
#else
StructuredBuffer<uint2> pieces : register(t2);
struct Out { float4 pos : SV_Position; nointerpolation uint id : ID; };
Out main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint2 e = pieces[iid]; uint face = e.y >> 28, side = vid / 6; PartRec R = parts[e.x]; Part P = unpackPart(R); int2 cell = cells[e.x / SLOTS].id;
    Wall w = wallInfo(P, R.f.x, cell, e.x % SLOTS, face); float3 c, h; piece(w, e.y & 0xFFFFFFF, c, h);
    static const float2 Q[6] = {float2(-1, -1), float2(1, -1), float2(-1, 1), float2(-1, 1), float2(1, -1), float2(1, 1)}; float2 q = Q[vid % 6];
    float3 l = side == 0 ? float3(-1, q) : side == 1 ? float3(1, q) : side == 2 ? float3(q.x, -1, q.y) : side == 3 ? float3(q.x, 1, q.y) : float3(q, 1);
    P.h.xz *= 1 - 0.4 * swell; c += l * h;
    float3 n; bool tall = h.x < w.len * 0.4;            // wide pieces follow the wall's ends, the rest keep their shape
    float3 p = skin(P, (tall ? c.x - l.x * h.x : c.x) / w.len * 2 - 1, c.y / w.H * 2 - 1, face, n);
    if (tall) p += (P.round > 0.5 ? float3(-n.z, 0, n.x) : face < 2 ? P.ax : P.az) * l.x * h.x;
    p += n * c.z * closeUp(length(cellToView(cell, p)));
    float3 v = cellToView(cell, p); Out r; r.id = (e.x + 1) | (side + 1) << 24;
    r.pos = float4(dot(v, camRight.xyz) / camRight.w, dot(v, camUp.xyz) / camUp.w, camFwd.w, dot(v, camFwd.xyz)); return r;
}
#endif
