// Buildings and landmarks: lit windows, walls and roofs, edges and exposed structure.
#include "splat.hlsli"

[numthreads(512, 1, 1)]
void main(uint3 gid : SV_GroupID, uint gi : SV_GroupIndex) {
    Mote m = begin(gid.x, gi, 0u);
    int2 cell = m.cell; float3 a = m.a, b = m.b, g = m.g, ball = m.ball, e1 = m.e1;
    // close by, walls and windows are drawn per pixel (wall.hlsl) and the motes go to the edges instead
    float near_ = closeUp(length(cellToView(cell, float3(48, 60, 48)))), lines = lerp(0.242, 0.72, near_), cat = a.x < lines ? 0.47 + 0.15 * a.x / lines : 0.47 * (a.x - lines) / (1 - lines);
    uint pk = pickPart(m.first, a.y, cat >= 0.47 ? 1 : 0);
    PartRec R = parts[m.first + pk]; Part P = unpackPart(R); uint flags = R.f.x, kind = R.f.y; bool mega = kind >= K_MEGA;
    float3 p = 0, col = 0;
    float energy = R.c.w / 6800 * 0.758 / (1 - lines);     // parts are chosen in proportion to their area
    float tint = smoothstep(0.35, 0.65, P.rnd.y);
    float3 wcol = lerp(pal[P_WARM].rgb, pal[P_COOL].rgb, tint * 0.85);
    uint face = (b.y * (P.h.x + P.h.z) < P.h.x ? 0 : 2) + (b.z < 0.5 ? 1 : 0);
    float len = P.round > 0.5 ? TAU * P.h.x : 2 * (face < 2 ? P.h.x : P.h.z), H = 2 * P.h.y;
    if (P.round > 0.5) face = 0;
    float2 uv01 = float2(a.z, e1.x); float3 nrm; p = skin(P, uv01.x * 2 - 1, uv01.y * 2 - 1, face, nrm);
    float shade = 0.3 + 0.7 * saturate(dot(nrm, float3(-0.62, 0.3, 0.73)) * 0.5 + 0.5);   // gives the volumes a lit and a dark side
    bool metal = kind == B_INDUSTRY;

    bool screen = screenFace(P, flags, face);      // giant screens on some corporate walls

    if (cat < 0.36 && P.win > 0) {                  // windows
        float2 cnt = bays(P, len, H), w = min(floor(uv01 * cnt), cnt - 1), q = (w + 0.5 + (e1.yz - 0.5) * windowFill(P)) / cnt;
        p = skin(P, q.x * 2 - 1, q.y * 2 - 1, face, nrm);
        col = windowLight(P, cell, pk, face, w, cnt, q, float2(len, H), nrm, cellToView(cell, p)); uint3 wk = windowKey(cell, pk, face);
        if (P.win == 3) {                           // neon sign
            float v = signage(uv01, len / H, wk, P.rnd.z); q = uv01; col = accent(P.rnd.z) * v * 3.2; energy = max(energy, 0.3);
        } else if (P.win == 4) {                    // glasshouse: greenery within
            float an = b.y * TAU, rr = sqrt(b.z); p = partPoint(P, float3(cos(an) * rr, 1, sin(an) * rr)); p.y *= 0.55 * e1.y;
            col = garden(e1.y) * 0.9 + pal[P_WARM].rgb * (e1.z > 0.94) * 2.5;
        }
        else if (P.win == 5) { q = uv01; col = hangarLight(P, uv01, len, H) * 2.6; }
        else if (P.win == 6) { q = uv01; col = paintOf(P) * shade * 0.7; }
        if (P.win != 4) p = skin(P, q.x * 2 - 1, q.y * 2 - 1, face, nrm);
        if (screen) {
            float2 su = float2(uv01.x, (uv01.y - 0.5) / 0.42);
            if (q.y > 0.48 && q.y < 0.94) {
                p = skin(P, su.x * 1.7 - 0.85, lerp(0.02, 0.84, frac(su.y)), face, nrm) + nrm * 0.8;
                col = screenLight(P, cell, pk, float2(su.x, frac(su.y)), len * 0.85 / (H * 0.41));
            }
        }
        col += lerp(pal[P_EDGE].rgb, wcol, 0.4) * 0.04 * shade;
    } else if (cat < 0.47) {                        // walls and roofs: faint solid fill
        if (e1.z < 0.24) {                          // roofs carry plant rooms, skylights and the odd garden
            float2 rf = uv01 * 2 - 1, span = float2(P.h.x, P.h.z) / 2.6;
            if (P.round > 0.5) rf = sqrt(uv01.x) * float2(cos(uv01.y * TAU), sin(uv01.y * TAU));
            p = partPoint(P, float3(rf.x, 1, rf.y)); shade = 0.8;
            float2 tc = (rf * 0.5 + 0.5) * span, in_ = abs(frac(tc) - 0.5);
            float3 tr = h3(uint3((uint)tc.x + 64u * (uint)tc.y, pk + asuint(cell.x) * 32u, asuint(cell.y) + seed));
            if (tr.x < 0.3 && max(in_.x, in_.y) < 0.36 && P.taper > 0.3 && min(P.h.x, P.h.z) > 3) { p.y += 1 + 3 * tr.y; shade = tr.z > 0.75 ? 5.5 : 1.9; }
        } else if (P.win == 0 && !P.lat && (kind != B_LOTS)) shade *= 1.5 * (0.55 + 0.45 * step(0.12, frac(uv01.y * H / 4)));      // plated hulls and tanks
        col = lerp(pal[P_MISTHIGH].rgb, paletteEdge(tint), metal ? 0.25 : 0.6) * shade * shade * 1.15 * (0.55 + 0.45 * uv01.y);
        if (kind == B_HOMES && e1.z < 0.24) col = lerp(col, garden(b.x) * 0.9, 0.75);               // planted terraces
        float2 bn = uv01 * bays(P, len, H); col *= relief(wallOf(flags), frac(bn), h3(uint3((uint2)(bn * 0.5), pk + asuint(cell.x))));
        if (P.win == 4 || (flags & F_SITE)) col *= 0.12;
    } else {
        // lines are chosen in proportion to their length, so the brightness is the same for all
        float lat = P.lat > 0 ? 0.6 * latticeLen(P, len) : 0, edge = outlineLen(P, mega) * (P.lat > 0 ? 0.4 : 1);
        bool lattice = frac(b.x * 977) * (lat + edge) < lat; energy = R.d.w / 1120 * 0.242 / lines;
        if (lattice) {                              // exposed structure: every line here is a load path
            float t = a.z, faces = P.round > 0.5 ? 1 : 4; float2 q = 0; float s = e1.y < 0.5 ? 1 : -1;
            if (P.lat == 1) {                       // diagrid
                float nn = max(3, round(len / 9)), m = max(1, round(H / (len / nn) / 1.6));
                q = float2(frac((floor(e1.x * nn) + s * t * m) / nn), t);
            } else if (P.lat == 2) {                // storey-high X braces between belts
                float m = max(1, round(H / len)), j = floor(e1.x * m);
                q = e1.z < 0.7 ? float2(s > 0 ? t : 1 - t, (j + frac(t)) / m) : float2(t, j / m);
            } else {                                // bare frame: columns and slabs
                float nc = max(2, round(len / 6)), nf = max(2, round(H / 5)); float lc = nc * H, lf = nf * len;
                q = e1.z * (lc + lf) < lc ? float2(floor(e1.x * (nc + 1)) / nc, t) : float2(t, floor(e1.x * (nf + 1)) / nf);
            }
            p = skin(P, q.x * 2 - 1, q.y * 2 - 1, face, nrm) + nrm * 0.35;
            float flow = pow(frac(p.y / 140 - scroll(0.05) + P.rnd.z), 8);
            col = paletteEdge(P.rnd.y * 0.7) * (0.28 + 0.8 * flow) * (P.lat == 3 ? 0.55 : 1);
        } else {                                    // outlines
            float lv = (P.round > 0.5 ? 0.0 : 4.0) * H, lh = P.round > 0.5 ? TAU * P.h.x : 4 * (P.h.x + P.h.z);
            float total = lv + lh * (mega ? 2 : 1), sel = b.y * total, t = a.z * 2 - 1, yy = sel < lv + lh ? 1 : -1;
            float2 s = float2(b.z < 0.5 ? -1 : 1, e1.y < 0.5 ? -1 : 1);
            if (P.round > 0.5) p = partPoint(P, float3(cos(t * 3.14159265), yy, sin(t * 3.14159265)));
            else if (sel < lv) p = partPoint(P, float3(s.x, t, s.y));
            else p = partPoint(P, e1.z * (P.h.x + P.h.z) < P.h.x ? float3(t, yy, s.y) : float3(s.x, yy, t));
            float wave = frac(p.y / 110 - scroll(0.07) + P.rnd.z);
            col = paletteEdge(P.rnd.y * 0.7) * (0.55 + 1.5 * pow(wave, 6)) * (mega ? 0.26 : lerp(0.14, 0.45, smoothstep(18, 75, P.top)) * (0.4 + 1.1 * P.rnd.x));
            if (metal) col *= 0.7;
            if (P.lat > 0) col *= 1.3;
        }
    }
    if (cat < 0.47 && (flags & F_SOLID) && P.win != 4) col *= 1 - 0.93 * closeUp(length(cellToView(cell, p)));
    col *= energy * R.e.w;
    if (kind == K_MEGA + M_LAUNCH && pk < 5) col *= launchState(cell).y;
    splat(m, p, col, 0, condense());
}
