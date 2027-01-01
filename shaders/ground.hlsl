// Streets and what stands on them, parks, elevated decks, and the river with its boats and bridges.
#include "splat.hlsli"
static const float HALF = 18;       // as in traffic.hlsl

[numthreads(128, 1, 1)]
void main(uint3 gid : SV_GroupID, uint gi : SV_GroupIndex) {
    Mote m = begin(gid.x, gi, 8194u);
    int2 cell = m.cell; float3 a = m.a, b = m.b, g = m.g, ball = m.ball, e1 = m.e1;
    bool river = isRiver(cell.x), park = megaType(cell) < 0 && !river && blockType(cell) == B_PARK;
    float3 p = 0, col = 0; float size = 0;
    if (river) {
        bool bridge = boulevard(cell.y);
        float lx = a.y * PITCH, x = ((cell.x & 63) - 33) * PITCH + lx;     // x from mid river, -96..96
        float xl = -96 + 23, xr = 96 - 11, kind = b.x;
        if (bridge && kind < 0.5) {
            bool big = lineX(cell.y) != L_NONE; float FLYX_Y = lineY(lineX(cell.y), false); float zs = (b.y < 0.5 ? -1 : 1) * (big ? 9.0 : 12.0), ax = abs(x), sel = b.z, y = 0;
            float3 steel = paletteEdge(0.2); float bright = 1;
            bool arch = !big && cellHash(int2(cell.x >> 6, cell.y), 91).x < 0.4;
            float deck = big ? FLYX_Y : 0;
            if (sel < 0.25) { y = deck - 0.4; bright = 0.7; if (frac(lx / 12) < 0.08) { y += 1; bright = 5; } }       // deck edge and lamps
            else if (big) {                             // one great pylon, fans of stays
                if (sel < 0.45) { if ((cell.x & 63) == 33) lx = ball.x * 0.9; else lx = PITCH + ball.x * 0.9; y = lerp(WATER_Y, 150, a.z); zs *= 1 - 0.75 * saturate((y - 30) / 120); bright = 1.3; }
                else { float i = floor(a.z * 10), f = e1.x; float side = (cell.x & 63) == 33 ? 1 : -1; x = side * f * (i + 1) * 9; lx = x - ((cell.x & 63) - 33) * PITCH; y = lerp(146 - 6 * (9 - i), deck, f); zs *= lerp(0.3, 1, f); bright = 0.9; }
            } else if (arch) {
                float cy = 52 * (1 - (x / 92) * (x / 92));
                if (sel < 0.62) { y = cy + ball.x * 0.7; bright = 1.5; } else { lx = (floor(lx / 8) + 0.5) * 8; x = ((cell.x & 63) - 33) * PITCH + lx; y = 52 * (1 - (x / 92) * (x / 92)) * a.z; bright = 0.5; }
            } else {                                    // suspension bridge
                float cy = ax < 52 ? 6 + 62 * (ax / 52) * (ax / 52) : 68 * saturate(1 - (ax - 52) / 42);
                if (sel < 0.5) { y = cy + ball.x * 0.3; bright = 1.3; }
                else if (sel < 0.72) { lx = (floor(lx / 6) + 0.5) * 6; ax = abs(((cell.x & 63) - 33) * PITCH + lx); cy = ax < 52 ? 6 + 62 * (ax / 52) * (ax / 52) : 68 * saturate(1 - (ax - 52) / 42); y = cy * a.z; bright = 0.4; }
                else { lx = ((cell.x & 63) == 33 ? 52 : PITCH - 52) + (e1.y < 0.5 ? -1.6 : 1.6); y = lerp(WATER_Y, 76, a.z); bright = 1.6; if (e1.z < 0.25) { zs *= ball.y; y = e1.x < 0.5 ? 40 : 74; } }
            }
            p = float3(lx, y, zs) + ball * 0.12; col = steel * bright * 1.5;
        } else if (kind > 0.93) {                       // boats, keeping right, slow
            float sd = b.y < 0.5 ? -1 : 1, s = a.z - sd * signal.w; int slot = (cell.y + (int)floor(s) - (int)(sd * signal.z)) & 4095;
            float3 br = h3(uint3((uint)slot, asuint(cell.x >> 6), sd > 0 ? 71u : 72u));
            float want = -sd * (16 + 30 * br.z), ln = 9 + 14 * br.y; float2 hull = float2((e1.x - 0.5) * 5, (e1.y - 0.5) * 2 * ln);
            hull.x *= saturate((ln - abs(hull.y)) / 6);
            p = float3(want - ((cell.x & 63) - 33) * PITCH + hull.x, WATER_Y + 1 + 3.5 * e1.z * (abs(hull.y) < ln * 0.5), (floor(s) + 0.5 + sd * signal.w) * PITCH + hull.y);
            col = lerp(pal[P_WARM].rgb, pal[P_HEAD].rgb, br.x) * (br.x < 0.6) * 0.9;
        } else if (kind > 0.86) {                       // embankment lights
            bool left = (cell.x & 63) == 32; float z = a.z * PITCH; float lamp = frac(z / 12);
            p = float3(left ? 23 : 85, lamp < 0.1 ? 4 : 0, z) + ball * 0.3; col = lamp < 0.1 ? pal[P_WARM].rgb * 5 : pal[P_EDGE].rgb * 0.8;
        } else {
            x = lerp(xl, xr, ((cell.x & 63) - 32 + a.y) * 0.5); lx = x - ((cell.x & 63) - 33) * PITCH;
            float fl = ((cell.y & 31) + a.z) / 32, str = sin(x * 0.16 + 2.2 * sin(fl * TAU * 6 + x * 0.03) + 3 * sin(fl * TAU * 2));
            float run = frac(fl * 16 - scroll(0.05) + 0.25 * sin(x * 0.07) + b.y * 0.1);
            p = float3(lx, WATER_Y + 0.5, a.z * PITCH); size = 0.5;
            col = paletteEdge(0.5 - 0.5 * str) * (0.10 + 1.3 * pow(saturate(str), 4) * (0.25 + run * run));
        }
    } else {
        int lz = lineZ(cell.x), lx = lineX(cell.y);
        if (park && a.x < 0.70 / 0.835) {           // park: canopies of light round a pond
            float2 lo = float2(roadHalfX(cell.x), roadHalfZ(cell.y)) + 3, sz = PITCH - float2(roadHalfX(cell.x + 1), roadHalfZ(cell.y + 1)) - 3 - lo, mid = lo + sz * 0.5; float an = b.y * TAU, s = b.z; const float POND = 17;
            if (s < 0.60) {                             // trees, kept off the water
                float3 tr = h3(uint3((uint)(g.x * 30), asuint(cell.x), asuint(cell.y) + seed)), tq = h3(uint3((uint)(g.x * 30), asuint(cell.x), asuint(cell.y) + seed + 1)); float2 c = lo + 2 + (sz - 4) * tr.xy, d = c - mid; float l = max(length(d), 0.5); if (l < POND + 4) c = mid + d / l * (POND + 4 + 5 * tq.y);
                float rr = 1.8 + 1.7 * tr.z, hh = 2.4 + 1.5 * tq.x; float3 o = normalize(float3(ball.yz, e1.x * 2 - 1) + 1e-4); bool blossom = tq.z > 0.8;
                if (e1.y < 0.9) { p = float3(c.x, hh + rr, c.y) + o * rr * float3(1, 0.85, 1) * (0.72 + 0.28 * e1.z); float up = saturate(o.y * 0.5 + 0.5); col = (blossom ? lerp(pal[P_EDGE].rgb, float3(1, 0.5, 0.7), 0.6) * (0.2 + 0.6 * up) : garden(up) * 0.75) * 0.33; }
                else { p = float3(c.x, hh * e1.z, c.y) + ball * 0.12; col = pal[P_WARM].rgb * 0.12; }
            } else if (s < 0.78) {                      // the pond: slow ripples and broken reflections
                float q = sqrt(e1.x) * POND, wob = 1 + 0.10 * sin(an * 3 + cell.x) + 0.06 * sin(an * 5); p = float3(mid.x + q * wob * cos(an), 0.3, mid.y + q * wob * sin(an));
                float rip = sin(length(p.xz - mid - 5) * 1.9 - scroll(0.25) * TAU) + sin(p.x * 0.9 + p.z * 1.3 + 2 * osc(0.2, 1)); col = lerp(pal[P_MISTHIGH].rgb, pal[P_COOL].rgb, 0.6) * (0.10 + 0.5 * pow(saturate(rip * 0.5), 3));
            } else if (s < 0.84) { float wob = 1 + 0.10 * sin(an * 3 + cell.x) + 0.06 * sin(an * 5), q = (e1.x < 0.5 ? POND : POND + 2.4); p = float3(mid.x + q * wob * cos(an), 0.4, mid.y + q * wob * sin(an)); col = pal[P_EDGE].rgb * 0.45; }     // its edge and the path round it
            else if (s < 0.90) {                        // lamps along the paths
                float j = floor(e1.x * 20), side = j < 10 ? 0 : 1; float2 c; if (side == 0) { float t = j / 10 * TAU; c = mid + (POND + 3.6) * 1.05 * float2(cos(t), sin(t)); } else { uint k = (uint)j - 10; float t = 0.25 + 0.5 * ((k >> 2) + 0.5) / 3; float2 e = k & 1 ? float2(1, 1) : float2(-1, -1); c = mid + e * (k & 2 ? float2(1, -1) : 1) * sz * 0.5 * (0.45 + t); }
                p = float3(c.x, 2.6, c.y) + ball * 0.2; col = pal[P_WARM].rgb * 1.3; if (e1.y < 0.3) { p = float3(c.x, 0.3, c.y) + float3(ball.x, 0, ball.z) * 2.5; col *= 0.2; }
            } else { p = float3(lo.x + sz.x * a.z, 0.2, lo.y + sz.y * e1.x); col = garden(0.3) * 0.22 * (length(p.xz - mid) > POND + 3); }       // lawn
        } else if (b.x < 0.35 && (lz != L_NONE || lx != L_NONE)) {      // decks, beams, tubes and what holds them up
            bool alongZ = lz != L_NONE && (lx == L_NONE || b.y < 0.5); int kind = alongZ ? lz : lx;
            float w = lineHalf(kind, alongZ), y = lineY(kind, alongZ), al = a.z * PITCH, o = (e1.x < 0.5 ? -1 : 1) * w; bool road = kind == L_FLYOVER;
            col = paletteEdge(0.3) * (road ? 0.9 : 0.45);
            if (kind == L_TUBE) {                       // glass tube with accelerator rings
                float an = e1.y * TAU; o = 3.2 * cos(an); float yy = y + 3.2 * sin(an);
                if (b.z < 0.2) { al = (floor(a.z * 4) + 0.5) * 24 + ball.y * 0.5; o = ball.x * 0.5; yy = (y - 3) * e1.y; }
                else if (b.z < 0.75) { al = (floor(a.z * 8) + 0.5) * 12 + ball.y * 0.2; col = pal[P_COOL].rgb * (0.5 + 2.5 * pow(frac((al / PITCH + (cell.y & 3)) * 0.25 - scroll(0.21)), 8)); }
                else col *= 0.35;
                y = yy;
            } else if (b.z < 0.3) {                     // pillars; gantries for the hanging line
                al = (floor(a.z * 4) + 0.5) * 24 + ball.y * 0.8; float t = e1.y;
                if (kind == L_HANGING) { bool arm = e1.z < 0.35; o = arm ? (t * 2 - 1) * 6 : (b.x < 0.17 ? -6 : 6) * lerp(1.25, 1, t); y = arm ? y + 2.5 : (y + 2.5) * t; }
                else if (kind == L_MAGLEV) { o = (e1.x < 0.5 ? -1 : 1) * lerp(6, 1.5, t); y *= t; }
                else { o = ball.x * 0.8; y *= t; }
                col *= 0.9;
            } else if (b.z < 0.45 && road) { al = (floor(a.z * 6) + 0.5) * 16 + ball.y * 0.4; y += 3; col = pal[P_WARM].rgb * 3; }
            else if (kind == L_HANGING) { o = ball.x * 0.8; y += e1.z < 0.5 ? 0 : 2; }
            else { y += e1.z < 0.5 ? 0.5 : -1; if (kind == L_MAGLEV) col = pal[P_EDGE].rgb * (0.4 + 2 * pow(frac(((cell.x & 7) + a.z) * 0.125 - scroll(0.09)), 14)); }
            p = alongZ ? float3(o, y, al) : float3(al, y, o);
        } else {
            bool alongZ = b.y < 0.55;
            float half_ = alongZ ? roadHalfX(cell.x) : roadHalfZ(cell.y), al = a.z * PITCH, side = b.x * 977 % 1 < 0.5 ? -1 : 1;
            float cross_ = alongZ ? roadHalfZ(cell.y) : roadHalfX(cell.x);
            float sel = b.z;
            if (sel < 0.25) {                           // lamp posts
                al = (floor(a.z * 4) + 0.5) * 24; float2 o = ball.xy * 0.6;
                p = float3(side * half_ + o.x, 7 + o.y, al + ball.z * 0.6); col = pal[P_WARM].rgb * 2.0;
            } else if (sel < 0.37) {                    // traffic signals, telling the truth
                bool go = ((cell.x + cell.y + (int)signal.x) & 1) == (alongZ ? 0 : 1);
                float3 c = !go ? float3(1, 0.06, 0.04) : signal.y > HALF - 3.5 ? float3(1, 0.55, 0.05) : float3(0.1, 1, 0.45);
                p = float3(side * (half_ + 0.5), 6, (e1.y < 0.5 ? -1 : 1) * (cross_ + 1.5)) + ball * 0.45; col = c * 1.3;
            } else if (sel < 0.72) {                    // kerbs, stop lines and lane dashes
                if (e1.x < 0.6) p = float3(side * half_, 0.3, al);
                else if (e1.x < 0.7) p = float3((e1.y * 2 - 1) * half_, 0.2, e1.z < 0.5 ? cross_ + 3 : -cross_ - 3);
                else { p = float3(half_ > 10 ? floor(e1.y * 5 - 2) * half_ * 0.25 : 0, 0.2, al); col = -0.15 * pal[P_EDGE].rgb * (frac(al / 8) < 0.5); }
                col += pal[P_EDGE].rgb * 0.38; col = max(col, 0);
                if (abs(p.z) < cross_ || p.z > PITCH - (alongZ ? roadHalfZ(cell.y + 1) : roadHalfX(cell.x + 1))) col = 0;   // open junctions
            } else if (sel < 0.78 && !park) {                // vending, kiosks, steam grates at the kerb
                float3 kr = h3(uint3((uint)(a.z * 9), asuint(cell.x) * 2u + alongZ, asuint(cell.y) + seed + 41u));
                p = float3(side * (half_ + 1.6) + ball.x * 0.6, 1.2 + ball.y, (floor(a.z * 9) + kr.x) / 9 * PITCH + ball.z * 1.5); col = accent(kr.y) * (kr.z < 0.5) * 1.6;
            } else {                                    // road surface, pulses running beneath
                int lineNo = alongZ ? cell.x : cell.y, run = alongZ ? cell.y : cell.x;
                float3 lr = h3(uint3(asuint(lineNo), alongZ, seed + 55u));
                float ph = frac((((run & 15) + a.z) / 16.0) * (lr.x < 0.5 ? 1 : -1) - scroll(0.045 + 0.03 * lr.y) + lr.z);
                float pulse = pow(ph, 24) * (lr.y > 0.6);
                p = float3((e1.y * 2 - 1) * half_, 0.2, al); col = pal[P_WARM].rgb * 0.07 + pal[P_EDGE].rgb * pulse * 2.0;
            }
            if (!alongZ) p = p.zyx;
        }
        col *= 1.5;
    }
    splat(m, p, col, size, 1);
}
