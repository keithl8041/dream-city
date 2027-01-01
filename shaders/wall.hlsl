// Close-up walls and roofs, drawn per pixel where motes would be too sparse: windows with rooms behind them, dark glass
// holding a little of the sky, panel joints. Brightness matches what the motes give further off.
#include "walls.hlsli"
Texture2D<float> occ : register(t0);
Texture2D<uint> ids : register(t1);             // part + 1, or 0
StructuredBuffer<Cell> cells : register(t2);
StructuredBuffer<PartRec> parts : register(t3);

float4 main(float4 sp : SV_Position) : SV_Target {
    int2 px = int2(sp.xy); uint id = ids[px], at1 = id & 0xFFFFFF, side = id >> 24; if (at1 == 0) discard;      // side = 1 + facing of a relief piece, or 0
    float z = camFwd.w / occ[px]; float2 jit = h3(uint3(px, frameId)).xy - 0.5, n2 = (sp.xy + jit) / res * 2 - 1;
    float3 v = (camFwd.xyz + camRight.xyz * camRight.w * n2.x - camUp.xyz * camUp.w * n2.y) * z; float away = length(v), near_ = closeUp(away);
    if (near_ <= 0) discard;
    uint at = at1 - 1, pk = at % SLOTS; int2 cell = cells[at / SLOTS].id; PartRec R = parts[at]; Part P = unpackPart(R); uint flags = R.f.x, kind = R.f.y;
    if (kind == K_MEGA + M_LAUNCH && pk < 5) near_ *= launchState(cell).y;
    P.h.xz *= 1 - 0.4 * swell;
    float3 rel = v - cellToView(cell, P.c), up = cross(P.az, P.ax), l = float3(dot(rel, P.ax), dot(rel, up), dot(rel, P.az));
    float s = max(lerp(1, P.taper, saturate(l.y / P.h.y * 0.5 + 0.5)), 1e-3), H = 2 * P.h.y; float2 hs = P.h.xz * s;
    float3 nrm; float2 uv; float len; uint face = 0; bool top, under = false;
    if (P.round > 0.5) { float rr = length(l.xz); top = P.h.y - l.y < hs.x * 0.99 - rr; under = P.h.y + l.y < hs.x * 0.99 - rr && dot(v, up) > 0; float2 d = l.xz / max(rr, 1e-3); nrm = P.ax * d.x + P.az * d.y; len = TAU * P.h.x; uv.x = atan2(d.y, d.x) / TAU + 0.5; }
    else {
        float2 gap = abs(hs - abs(l.xz)); top = abs(P.h.y - l.y) < min(gap.x, gap.y); under = abs(P.h.y + l.y) < min(gap.x, gap.y);
        if (gap.y < gap.x) { face = l.z > 0 ? 1 : 0; nrm = P.az * (l.z > 0 ? 1 : -1); uv.x = l.x / hs.x; len = 2 * P.h.x; } else { face = l.x > 0 ? 3 : 2; nrm = P.ax * (l.x > 0 ? 1 : -1); uv.x = l.z / hs.y; len = 2 * P.h.z; }
        uv.x = uv.x * 0.5 + 0.5;
    }
    uv = saturate(float2(uv.x, l.y / P.h.y * 0.5 + 0.5));
    if (side) {
        float3 across = P.round > 0.5 ? float3(-nrm.z, 0, nrm.x) : face < 2 ? P.ax : P.az, wall_ = nrm; uint type = wallOf(flags);
        nrm = side == 1 ? -across : side == 2 ? across : side == 3 ? -up : side == 4 ? up : nrm;
        float sh = 0.25 + 0.75 * saturate(dot(nrm, float3(-0.62, 0.45, 0.64)) * 0.5 + 0.5);
        float3 k = lerp(pal[P_MISTHIGH].rgb, paletteEdge(P.rnd.y * 0.7), 0.5) * sh * sh * (type == W_PIPE ? 0.20 : 0.13);
        if (side == 3) k += windowTint(P) * 0.035;      // undersides catch the light of the windows
        if (type == W_BAY && side == 5) { float2 cn = bays(P, len, H), w = floor(uv * cn), f = abs(uv * cn - w - 0.5); float3 hw = h3(detailKey(cell, pk, face) + uint3(0, 0, 777u + (uint)w.x + (uint)w.y * 97u)); if (f.x < 0.27 && f.y < 0.21) k = windowTint(P) * (hw.y < 0.45 ? 0.55 : 0.02); }
        return float4(k * R.e.w * near_ * smoothstep(12, 26, z), 0);
    }
    float tint = smoothstep(0.35, 0.65, P.rnd.y); bool metal = kind == B_INDUSTRY; if (top) nrm = up;
    float shade = 0.3 + 0.7 * saturate(dot(nrm, float3(-0.62, 0.3, 0.73)) * 0.5 + 0.5), facing = saturate(-dot(nrm, v / away));
    float3 skinCol = lerp(pal[P_MISTHIGH].rgb, paletteEdge(tint), metal ? 0.25 : 0.6), c = 0;
    if (under) {        // soffits: rows of downlights, and the glow of the city below
        float2 f = frac(l.xz / 4.5) - 0.5; c = skinCol * 0.05 + windowTint(P) * (0.02 + 0.6 * smoothstep(0.16, 0.06, length(f)));
    } else if (P.win == 6) {
        bool rib = frac(uv.x * len * 1.6) < 0.35; c = paintOf(P) * shade * (top ? 0.16 : rib ? 0.10 : 0.17);
    } else if (top) {
        // roofing: seams, stains, a little warm spill
        float2 f = l.xz; float3 h = h3(uint3(int2(floor(f / 1.9)) + 512, at)); float seam = max(abs(frac(f.x / 1.9) - 0.5), abs(frac(f.y / 1.9) - 0.5)) > 0.475;
        c = skinCol * 0.075 * (0.55 + 0.5 * h.x + 0.9 * seam); if (kind == B_HOMES) c = lerp(c, garden(h.y) * 0.06, 0.75);
    } else {
        float2 cnt = bays(P, len, H), w = min(floor(uv * cnt), cnt - 1), f = uv * cnt - w, fill = windowFill(P), m = f * float2(len, H) / cnt;
        bool screen = screenFace(P, flags, face) && uv.y > 0.49 && uv.y < 0.94, hole = P.win > 0 && P.win < 3 && all(abs(f - 0.5) < fill * 0.5);
        float3 h = h3(uint3((uint2)(w * 0.5), pk + asuint(cell.x)));
        // the wall itself: panels, joints, a shadow line under each floor, rust and streaks on old metal
        float2 jn = frac(uv * float2(len, H) / float2(1.7, 1.233)); float joint = jn.x < 0.03 || jn.y < 0.045;
        c = skinCol * shade * shade * 0.085 * (0.55 + 0.45 * uv.y) * relief(wallOf(flags), f, h) * (0.8 + 0.4 * h3(uint3((uint2)(uv * float2(len, H) / float2(1.7, 1.233)), at)).x) * (1 - 0.55 * joint);
        if (P.win == 0) c *= kind == B_LOTS ? 1.3 : 3.5 * (0.6 + 0.4 * (frac(uv.y * H / 4) > 0.06));
        if (P.win == 3) c = accent(P.rnd.z) * signage(uv, len / H, windowKey(cell, pk, face), P.rnd.z) * 0.9;
        else if (P.win == 5) c = hangarLight(P, uv, len, H) * 0.42;
        else if (screen) { float2 su = float2((uv.x - 0.075) / 0.85, (uv.y - 0.51) / 0.41); c = all(su > 0) && all(su < 1) ? screenLight(P, cell, pk, su, len * 0.85 / (H * 0.41)) * 0.36 : 0; }
        else if (hole) {
            float2 e = (fill * 0.5 - abs(f - 0.5)) * float2(len, H) / cnt; bool frame = min(e.x, e.y) < 0.07 || (fill.x * len / cnt.x > 1.6 && abs(f.x - 0.5) * len / cnt.x < 0.035);
            float fres = pow(1 - facing, 3); float3 r = reflect(v / away, nrm);
            float3 glass = lerp(pal[P_MISTHIGH].rgb * pal[P_MISTHIGH].w, pal[P_SKY].rgb, saturate(r.y * 2.5 + 0.2)) * (0.05 + 0.35 * fres);    // what the city and sky leave on dark glass
            c = frame ? skinCol * 0.03 : glass + windowLight(P, cell, pk, face, w, cnt, uv, float2(len, H), nrm, v) * 0.275 / (fill.x * fill.y) * 0.62;
        }
    }
    return float4(c * R.e.w * near_ * smoothstep(12, 26, z), 0);
}
