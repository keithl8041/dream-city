// Machinery on and around buildings, and everything in the air.
#include "splat.hlsli"
// Air traffic stays level and out of the way: a lane crossing the flight path is set, for its whole length, at a height
// that misses it. lo..hi = the band it wants, room = clearance. Returns how far to shift the band.
float shiftLane(float lo, float hi, float room) {
    float y = gPath.z; if (hi < y - room || lo > y + room) return 0;
    return y - room - hi > 45 - lo ? y - room - hi : y + room - lo;     // below if that is still well off the ground, else above
}

[numthreads(128, 1, 1)]
void main(uint3 gid : SV_GroupID, uint gi : SV_GroupIndex) {
    Mote m = begin(gid.x, gi, 12291u);
    int2 cell = m.cell; float3 a = m.a, b = m.b, g = m.g, ball = m.ball, e1 = m.e1;
    bool river = isRiver(cell.x); int mt = megaType(cell), bt = blockType(cell), bv = blockVariant(cell);
    bool park = mt < 0 && !river && bt == B_PARK, lots = mt < 0 && !river && bt == B_LOTS;
    float3 p = 0, col = 0; float size = 0, cond = 1;
    if (!river && !park && a.x < 0.64) {
        uint lot = (uint)(b.x * 4) & 3, pk; Lot L = (Lot)0; float energy = 1; float2 uv01 = float2(a.z, e1.x);
        if (lots) { L = getLot(cell, lot); pk = lot; } else { uint n = mt >= 0 ? megaParts(mt) : blockParts(bt, bv); pk = min((uint)(a.y * n), n - 1); }
        PartRec R = parts[m.first + pk]; Part P = unpackPart(R);
        if (mt >= 0) {                                  // landmark machinery, and craft circling them
            energy = 3; float2 mid = blockMid(cell); float3 r0 = cellHash(cell, 50), q0 = cellHash(cell, 51);
            bool floats = mt == M_DIAMOND || mt == M_RING; float an = b.y * TAU;
            if (mt >= M_PORT) {                         // the rare places: everything that moves, and most of the light
                float an = b.y * TAU, t = a.z; float3 o = float3(mid.x, 0, mid.y); energy = 2.2;
                if (mt == M_STADIUM) {
                    if (b.x < 0.40) {                   // the crowd, three steps of it, with a slow wave going round
                        float st = floor(a.y * 3), ca = floor(frac(a.y * 3) * 3) / 3; float3 who = h3(uint3((uint)(a.z * 260), (uint)(a.y * 9), asuint(cell.x))); float q = (floor(a.z * 260) + 0.5) / 260 * TAU, w = pow(0.5 + 0.5 * cos(q - scroll(1.0 / 14) * TAU), 14);
                        float2 rr = float2(19.8, 22.3) + 5 * st + ca * 4.2; p = o + float3(rr.x * cos(q), (st == 0 ? 4 : st == 1 ? 9 : 15) + 0.5 + 0.9 * w + 0.5 * e1.x, rr.y * sin(q)) + ball * 0.2; col = (who.x < 0.4 ? pal[P_TAIL].rgb : who.x < 0.8 ? pal[P_COOL].rgb : pal[P_HEAD].rgb) * (0.30 + 0.9 * w) * (0.5 + who.y);
                    } else if (b.x < 0.62) {            // the pitch and its markings
                        float2 f = float2(a.y, a.z) * 2 - 1; col = float3(0.10, 0.75, 0.25) * (frac(f.y * 5) < 0.5 ? 0.42 : 0.26); if (e1.x < 0.4) { float l = e1.y * 7; col = pal[P_HEAD].rgb * 0.9; if (l < 2) f.x = l < 1 ? -1 : 1; else if (l < 4) f.y = l < 3 ? -1 : 1; else if (l < 5) f.y = 0; else if (l < 6) f = float2(cos(an) * 0.35, sin(an) * 0.24); else { f = float2(f.x * 0.45, 0.72 * (e1.z < 0.5 ? -1 : 1)); } }
                        p = o + float3(f.x * 11.5, 0.3, f.y * 17);
                    } else if (b.x < 0.74) {            // two sides chasing a ball
                        float i = floor(a.y * 23); float2 bl = float2(8 * osc(0.37, q0.x * 9) + 2 * osc(0.9, 1), 13 * osc(0.23, q0.y * 9) + 3 * osc(0.71, 2)), home = (h3(uint3((uint)i, 3, asuint(cell.y))).xy * 2 - 1) * float2(10, 15), at_ = i == 22 ? bl : lerp(home, bl, 0.25 + 0.3 * frac(i * 0.37)) + 1.5 * float2(osc(0.5, i), osc(0.43, i * 2));
                        p = o + float3(at_.x, i == 22 ? 0.5 : 0.3 + 1.6 * e1.x, at_.y) + ball * (i == 22 ? 0.2 : 0.25); col = i == 22 ? float3(4, 4, 4) : (i < 11 ? pal[P_TAIL].rgb : lerp(pal[P_COOL].rgb, 1, 0.3)) * 1.5;
                    } else {                            // floodlights
                        float j = floor(a.y * 4) * 1.5707963 + 0.785; float3 h = o + float3(40 * cos(j), 43, 42 * sin(j)); if (e1.x < 0.35) { p = h + float3(-sin(j), 0, cos(j)) * (floor(e1.y * 5) - 2) * 1.1 + float3(0, (floor(e1.z * 3) - 1) * 1.1, 0) + ball * 0.25; col = pal[P_HEAD].rgb * 4; } else { p = lerp(h, o + float3(11 * (e1.y * 2 - 1), 0, 16 * (e1.z * 2 - 1)), t); col = pal[P_HEAD].rgb * 0.28 * (1 - t); size = 0.3; }
                    }
                } else if (mt == M_FAIR) {
                    float3 c = o + float3(0, 30, -16); float turn = scroll(1.0 / 60) * TAU;
                    if (b.x < 0.34) {                   // the big wheel
                        float sz_ = e1.y < 0.5 ? -1.8 : 1.8; if (e1.x < 0.35) { p = c + float3(25 * cos(an), 25 * sin(an), sz_); float ch = frac(b.y * 32 - turn / TAU * 32 + scroll(0.25) * 4); col = accent(frac(floor(b.y * 8) / 8)) * (ch < 0.5 ? 1.5 : 0.5); }
                        else if (e1.x < 0.7) { float j = floor(a.y * 16) / 16 * TAU + turn; p = c + float3(cos(j) * 25 * t, sin(j) * 25 * t, sz_ * (1 - 0.3 * t)) + ball * 0.06; col = lerp(pal[P_EDGE].rgb, pal[P_COOL].rgb, t) * (0.3 + 1.6 * pow(frac(t * 1.5 - scroll(0.3) * 1), 5)); }
                        else { float j = floor(a.y * 16) / 16 * TAU + turn; p = c + float3(cos(j) * 25, sin(j) * 25 - 2.2, 0) + ball * float3(1.1, 1.2, 1.3); col = accent(frac(a.y * 16 * 0.37 + 0.1)) * 0.5 + pal[P_WARM].rgb * 0.8 * (abs(ball.y) < 0.35); }
                    } else if (b.x < 0.46) {            // carousel
                        float i = floor(a.y * 12), q = i / 12 * TAU - scroll(1.0 / 16) * TAU; if (e1.x < 0.45) { p = o + float3(7.2 * cos(q), 2.6 + 0.7 * osc(1.6, i * 2), 15 + 7.2 * sin(q)) + ball * float3(0.5, 0.6, 0.5); col = accent(frac(i * 0.29)) * 1.2; } else if (e1.x < 0.55) { p = o + float3(7.2 * cos(q), 1 + 5 * t, 15 + 7.2 * sin(q)); col = pal[P_WARM].rgb * 0.5; } else { float n = floor(b.y * 36) / 36; p = o + float3(9.5 * cos(n * TAU), 6.2, 15 + 9.5 * sin(n * TAU)) + ball * 0.16; col = lerp(pal[P_WARM].rgb, pal[P_TAIL].rgb, 0.4 * ((uint)(n * 36) & 1)) * 3; }
                    } else if (b.x < 0.66) {            // the coaster, its trestles and its train
                        bool train = e1.x < 0.25; float j = scroll(1.0 / 36); j += 0.02 * sin(j * TAU * 3); float u = train ? j + (floor(a.y * 6) * 0.0135 + 0.009 * t) : e1.x < 0.6 ? t : floor(t * 44) / 44, q = u * TAU; float w = 1 - 0.14 * cos(4 * q); float3 k_ = float3(31 * w * cos(q), 9 + 7 * sin(3 * q + 1) + 3 * sin(5 * q), 33 * w * sin(q));
                        p = o + k_ + (train ? float3(0, 0.8, 0) + ball * 0.5 : ball.x < 0 ? float3(0, -0.5, 0) : float3(0.9 * cos(q), 0, 0.9 * sin(q))); col = train ? pal[P_HEAD].rgb * 1.6 : e1.x < 0.6 ? pal[P_TAIL].rgb * 0.9 : pal[P_EDGE].rgb * 0.35; if (!train && e1.x >= 0.6) p.y = lerp(0, p.y, e1.y);
                    } else if (b.x < 0.72) { float d = frac(scroll(1.0 / 30) + q0.x), y = d < 0.6 ? smoothstep(0, 0.6, d) : d < 0.7 ? 1 : d < 0.8 ? 1 - pow((d - 0.7) * 10, 2) * 0.95 : 0.05 * (1 - smoothstep(0.8, 0.95, d)); p = o + float3(28 + 2.6 * cos(an), 3 + 42 * y + 1.5 * e1.x, -27 + 2.6 * sin(an)); col = lerp(accent(0.8), pal[P_WARM].rgb, e1.x) * 1.5; }       // drop tower
                    else if (b.x < 0.84) { float3 h = h3(uint3((uint)(a.y * 90), 5, asuint(cell.x))), h2 = h3(uint3((uint)(a.y * 90), 6, asuint(cell.x))); p = o + float3((h.x * 2 - 1) * 29 + 2 * osc(0.06, h.z * 60), 0.2 + 1.5 * e1.x, (h.y * 2 - 1) * 32 + 2 * osc(0.05, h2.x * 60)) + float3(ball.x, 0, ball.z) * 0.22; col = (h.z < 0.5 ? pal[P_WARM].rgb : accent(h2.y)) * 0.6; }     // people
                    else {                              // now and then, a firework
                        float cyc = scroll(1.0 / 90) * 9, n = floor(cyc), f = cyc - n; float3 h = h3(uint3((uint)n, 8, asuint(cell.x) + seed)), top_ = o + float3((h.x - 0.5) * 36, 76 + 22 * h.y, (h.z - 0.5) * 36); float s = f * 10; float3 d = normalize(ball + 1e-4);
                        if (s < 1.6) { p = lerp(o, top_, 1 - pow(1 - s / 1.6, 2)) - float3(0, 3 * t, 0) + ball * 0.15; col = pal[P_WARM].rgb * 0.9 * (1 - t); }
                        else { float q = s - 1.6, ex = 1 - exp(-1.7 * q), lag_ = 0.88 + 0.12 * e1.x; p = top_ + d * 20 * ex * lag_ * (e1.y < 0.3 ? 0.6 : 1) - float3(0, 1.1 * q * q, 0); col = (e1.y < 0.3 ? pal[P_HEAD].rgb : accent(frac(h.x * 7))) * 3.2 * smoothstep(0, 0.25, q) * saturate(1 - q / 4.2); }
                    }
                } else if (mt == M_DOCK) {
                    float3 c = o + float3(0, 15, 0);
                    if (b.x < 0.22) {                   // welders: a bright point, and sparks falling from it
                        float i = floor(a.y * 7); float3 h = h3(uint3((uint)i, 9, asuint(cell.y))); float q = h.x * 3.14159, z = -26 + 46 * h.y + 3 * osc(0.04, i), rr = abs(z + 4) < 10 ? 9.2 : 7.8, on = smoothstep(-0.1, 0.4, osc(0.35 + 0.2 * h.z, i * 2.4)); float3 w = c + float3(rr * cos(q), rr * sin(q), z);
                        if (e1.x < 0.3) { p = w + ball * 0.25; col = lerp(pal[P_COOL].rgb, 1, 0.6) * 6 * on; } else { float s = frac(t + scroll(0.9) * 1); p = w + float3(ball.x, 0.4 + 0.5 * ball.y, ball.z) * 3.2 * s - float3(0, 7 * s * s, 0); col = float3(1, 0.62, 0.2) * 2 * (1 - s) * on; }
                    } else if (b.x < 0.36) {            // an inspection ring sweeping the hull
                        float z = 30 * osc(0.14, q0.x * 9); p = c + float3(12.5 * cos(an), 12.5 * sin(an), z + 0.25 * ball.x); col = pal[P_COOL].rgb * 1.3; if (e1.x < 0.4) { p = c + float3((12.5 - 4 * t) * cos(an), (12.5 - 4 * t) * sin(an), z); col *= 0.25 * (1 - t); } 
                    } else if (b.x < 0.56) {            // lamps along gantries and walkways
                        float i = floor(a.y * 30), g_ = floor(e1.y * 4); if (e1.x < 0.5) p = o + float3(-17 + 34 * (i + 0.5) / 30, 33.4, -27 + 18 * g_); else p = o + float3(e1.z < 0.5 ? -13 : 13, 9.2 + 9 * floor(e1.y * 3), -28 + 56 * (i + 0.5) / 30); p += ball * 0.14; col = lerp(pal[P_WARM].rgb, pal[P_HEAD].rgb, 0.4) * 1.5;
                    } else if (b.x < 0.66) { float i = floor(a.y * 2), z = -18 + 36 * i + 8 * osc(0.05, i * 3 + q0.y * 9), x = 12 * osc(0.07, i + q0.z * 9), y = 31 - 5 * (0.5 + 0.5 * osc(0.11, i * 2)); if (e1.x < 0.3) p = o + float3(x, lerp(34, y, t), z); else p = o + float3(x, y - 1, z) + ball * float3(2.2, 0.6, 1.2); col = float3(1, 0.55, 0.1) * (e1.x < 0.3 ? 0.4 : 1); }       // plates on the overhead cranes
                    else { float3 h = h3(uint3((uint)(a.y * 26), 11, asuint(cell.x))); p = o + float3((h.x < 0.5 ? -14.5 : 14.5) + ball.x * 0.2, 8.4 + 9 * floor(h.y * 3) + 1.6 * e1.x, -26 + 52 * frac(h.z + 0.04 * osc(0.05, h.x * 50)) + ball.z * 0.2); col = float3(1, 0.6, 0.15) * 0.7; }        // the yard crew
                } else {                                // the port
                    float s = (cell.x & 63) == 31 ? 1 : -1, ship = s > 0 ? 127 : -19, land = s > 0 ? 58 : 27, i = floor(a.y * 2), z = mid.y + (i ? 15 : -15) + 6 * osc(0.03, i * 2.0 + q0.y * 9);
                    if (b.x < 0.30) {                   // crane trolleys, working a box at a time
                        float w = frac(scroll(1.0 / 50) + 0.47 * i + q0.z), go = smoothstep(0.18, 0.42, w) * (1 - smoothstep(0.68, 0.92, w)), x = lerp(ship, land - s * 9, go), dn = smoothstep(0.0, 0.08, w) * (1 - smoothstep(0.10, 0.18, w)) + smoothstep(0.46, 0.54, w) * (1 - smoothstep(0.58, 0.66, w)) + smoothstep(0.96, 1, w), y = lerp(33, go > 0.5 ? 7 : 8, dn); bool full = w > 0.09 && w < 0.56;
                        if (e1.x < 0.25) { p = float3(x + (e1.y < 0.5 ? -1 : 1), lerp(37.5, y + 1.5, t), z + (e1.z < 0.5 ? -2 : 2)); col = paletteEdge(0.5) * 0.4; } else if (e1.x < 0.4) { p = float3(x, 37.2, z) + ball * float3(1.5, 0.5, 1.5); col = pal[P_WARM].rgb * 2; }
                        else { float3 l = ball; if (e1.y < 0.6) { if (e1.z < 0.5) l.x = l.x < 0 ? -1 : 1; else l.y = l.y < 0 ? -1 : 1; } p = float3(x, y, z) + l * (full ? float3(1.25, 1.3, 6.1) : float3(1.25, 0.15, 6.1)); col = full ? float3(0.95, 0.4, 0.1) * 0.8 : pal[P_WARM].rgb * 0.6; }
                    } else if (b.x < 0.45) { float j = floor(a.z * 24); p = float3(lerp(s > 0 ? 45 : 41, ship + s * 9, j / 24), 40.5, z) + ball * 0.16; col = (((uint)j & 3) == 0 ? pal[P_TAIL].rgb : pal[P_WARM].rgb) * 2.2; }        // boom lights
                    else if (b.x < 0.66) { float j = floor(e1.x * 8), v = frac(j / 8 + scroll(1.0 / 70)), side = ((uint)j & 1) ? 1 : -1; float3 d = float3(0, 0, side); p = float3(land - s * (7.2 + 5.5 * floor(frac(j * 0.37) * 5)), 1, mid.y + side * (v * 2 - 1) * 32); col = vehicle(V_TRUCK, frac(j * 0.3), float3(e1.yz, b.z), ball, d, cellToView(cell, p), 0, p) * 1.2 * smoothstep(0, 0.06, v) * (1 - smoothstep(0.94, 1, v)); }      // straddle carriers in the lanes
                    else if (b.x < 0.84) { float j = floor(a.y * 6), x = mid.x - s * 30 + s * (((uint)j & 1) ? 0 : 42), zz = mid.y - 32 + 32 * floor(j / 2); if (e1.x < 0.3) { p = float3(x, 24, zz) + ball * 0.6; col = pal[P_HEAD].rgb * 2.5; } else if (e1.x < 0.5) { p = float3(x, 24 * t, zz); col = paletteEdge(0.4) * 0.3; } else { float rr = 11 * sqrt(e1.y); p = float3(x + rr * cos(an), 0.3, zz + rr * sin(an)); col = pal[P_WARM].rgb * 0.25; } }      // floodlit yard
                    else { float j = floor(a.z * 20); p = float3(ship + (e1.x < 0.5 ? -6 : 6), WATER_Y + 9.6, mid.y - 30 + 60 * j / 20) + ball * 0.15; col = pal[P_WARM].rgb * 1.3; if (e1.y < 0.3) { p.y = WATER_Y + 0.4; p.x += (e1.x < 0.5 ? -1 : 1) * 3 * e1.z; col *= 0.5 * (1 - e1.z); } }        // deck lights, and their reflections
                }
            } else if (b.x < 0.50 && floats) {                 // field column: rings of force climbing from emitter to hull
                float top = 101, t = a.z; energy = 7;
                if (e1.x < 0.55) { float j = frac(floor(t * 7) / 7 + scroll(0.08)); float rr = lerp(23, 9, smoothstep(0, 1, j)) ; p = float3(mid.x + rr * cos(an), 9 + (top - 9) * j, mid.y + rr * sin(an)) + ball * 0.3; col = pal[P_EDGE].rgb * 1.5 * smoothstep(0, 0.1, j) * (1 - smoothstep(0.92, 1, j)); }
                else if (e1.x < 0.75) { float rr = 5 * sqrt(a.y); p = float3(mid.x + rr * cos(an), 8 + (top - 8) * t, mid.y + rr * sin(an)); col = pal[P_COOL].rgb * 0.35; size = 0.4; }
                else if (e1.x < 0.88) { float j = floor(a.y * 12) / 12 * TAU; p = float3(mid.x + cos(j) * lerp(24, 20, t), 8 * t, mid.y + sin(j) * lerp(24, 20, t)) + ball * 0.3; col = pal[P_EDGE].rgb * 1.6; }    // emitter coils
                else { float j = floor(a.y * 4) * 1.5707963 + 0.785, sag = 4 * t * (1 - t); p = float3(mid.x + cos(j) * lerp(33, 9, t), lerp(1, top, t) - 9 * sag, mid.y + sin(j) * lerp(33, 9, t)); col = paletteEdge(0.6) * 0.5; }    // tethers
            } else if (b.x < 0.62 && mt == M_CANTILEVER) {      // stays from the mast to the tip of every block, in balanced pairs
                uint k = 1 + (uint)(a.y * 10); Part B = unpackPart(parts[m.first + k]); float3 tip = partPoint(B, float3((k & 1) ? 0.9 : 0.9, 1, e1.y < 0.5 ? -0.8 : 0.8));
                float3 o = float3(tip.x - mid.x, 0, tip.z - mid.y), far_ = tip + normalize(B.c - float3(mid.x, B.c.y, mid.y)) * 4; far_.y = tip.y;
                p = lerp(far_, float3(mid.x, tip.y + 42, mid.y), a.z); col = paletteEdge(0.3) * 0.8;
            } else if (b.x < 0.62 && mt == M_ELEVATOR) {        // tether to orbit, climbers riding it
                float t = a.z * a.z; energy = 34;
                if (e1.x < 0.6) { p = float3(mid.x, 139 + 1700 * t, mid.y) + ball * 0.5; col = paletteEdge(0.2) * (0.5 + 2.5 * pow(frac(p.y / 420 - scroll(0.14)), 12)); }
                else { float j = floor(a.y * 5), up = ((uint)j & 1) ? 1 : -1, y = frac(j / 5 + up * scroll(1.0 / 60)); p = float3(mid.x + up * 3.4 + ball.x * 2, 145 + 1600 * y + 5 * ball.y, mid.y + ball.z * 2); col = lerp(pal[P_HEAD].rgb, pal[P_TAIL].rgb, 0.5 - 0.5 * up) * 1.6; }
            } else if (b.x < 0.62 && mt == M_LAUNCH) {
                float3 ls = launchState(cell); float2 o = mid + float2(-10, -8); float base = 8 + ls.x; energy = 6;
                float burn = smoothstep(-1.5, 1.5, ls.z) * (ls.z < 29);
                if (burn > 0 && e1.x < 0.8) {
                    if (e1.x < 0.45) { float t = a.z, l = min(base + 4, 95); float rr = (1.5 + 7 * t) * sqrt(a.y); p = float3(o.x + rr * cos(an), base - l * t, o.y + rr * sin(an)); col = lerp(float3(1.0, 0.85, 0.6), float3(1, 0.32, 0.06), t) * 5 * (1 - t) * burn; }
                    else { float age = a.z * max(ls.z, 0.01), rr = 9 * sqrt(age * 14) * (0.5 + 0.5 * a.y); p = float3(o.x + rr * cos(an), 3 + 16 * b.z * a.y * sqrt(age) * 0.7, o.y + rr * sin(an)); col = lerp(pal[P_MISTHIGH].rgb, float3(1, 0.6, 0.35), 0.35) * burn * 0.9; size = 4; }
                } else if (ls.z < 0) {                  // venting, floodlights
                    if (e1.x < 0.5) { float t = a.z; p = float3(o.x - 5 - 16 * t, 50 - 14 * t + 4 * ball.y * t, o.y + 7 * ball.z * t); col = pal[P_MISTHIGH].rgb * (1 - t) * ls.y * 0.9; size = 1; }
                    else { float j = floor(a.y * 4); float3 f = float3(o.x + (((uint)j & 1) ? 21 : -21), 40, o.y + (j > 1 ? 21 : -21)); p = lerp(f, float3(o.x, 20 + 50 * e1.y, o.y), a.z) + ball * 3 * a.z; col = pal[P_HEAD].rgb * 0.5 * (1 - a.z); size = 0.5; }
                }
            } else if (b.x < 0.62 && mt == M_RING) {            // trams running round inside the ring
                float R = 72 + 18 * r0.x, yw = floor(r0.y * 2) * 1.5707963 + 0.25 * osc(0.06, q0.y * 9), j = floor(a.y * 3), ang = TAU * (j / 3 + scroll(1.0 / 75)) + (a.z - 0.5) * 0.34; float3 o = float3(cos(yw), 0, sin(yw));
                p = float3(mid.x, 118 + R + 4 * osc(0.1, q0.z * 9), mid.y) + (cos(ang) * o + float3(0, sin(ang), 0)) * (R - 9.5 + 2.2 * (e1.x - 0.5)) + float3(-sin(yw), 0, cos(yw)) * (e1.y < 0.5 ? -1.4 : 1.4);
                col = frac(a.z * 15) < 0.75 ? pal[P_WARM].rgb * 1.3 : pal[P_EDGE].rgb * 0.5; if (abs(a.z - 0.5) > 0.47) col = pal[P_HEAD].rgb * 4;
            } else if (b.x < 0.62 && (mt == M_DIAMOND || mt == M_SPHERE || mt == M_ELEVATOR)) {      // craft leaving the hangars and coming home
                float j = floor(a.y * 8), t = frac(j * 0.377 + scroll(1.0 / 40)), out_ = t < 0.5 ? t * 2 : 2 - t * 2, ease = out_ * out_ * (3 - 2 * out_), ang = j * 0.785 + 1.3 * ease + (t < 0.5 ? 0 : 0.5 * (1 - out_)) + q0.x * 6; float3 d = float3(cos(ang), 0, sin(ang));
                float y = mt == M_ELEVATOR ? 64 : mt == M_SPHERE ? 228 : 226; p = float3(mid.x, y + 26 * ease * (((uint)j & 1) ? 1 : -0.6), mid.y) + d * lerp(mt == M_ELEVATOR ? 28 : 44, 190, ease);
                float3 dir = normalize(d + float3(-d.z, 0, d.x) * 0.8) * (t < 0.5 ? 1 : -1); col = vehicle(((uint)j & 3) == 0 ? V_VAN : V_CAR, frac(j * 0.37), e1, ball, dir, cellToView(cell, p), 0, p) * 1.6 * (1 - smoothstep(0.8, 1, ease));
            } else if (b.x < 0.40 && !floats) {                 // lifts riding the outside of the tower
                float n = mt == M_PYRAMID ? 5 : mt == M_ARCH ? 10 : mt == M_HELIX ? 9 : mt == M_SPHERE ? 1 : 24, j = floor(a.y * 6), h0 = frac(j * 0.618 + q0.z), t = frac(h0 + scroll(1.0 / 64)), y = smoothstep(0.08, 0.45, t) * (1 - smoothstep(0.55, 0.92, t)) * 0.97 + 0.01;
                float k = min(floor(y * n), n - 1); uint pi_ = mt == M_SPHERE ? 44 + (uint)j % 4 : mt == M_ARCH || mt == M_HELIX ? (uint)k * 2 + ((uint)j & 1) : (uint)k; Part S = unpackPart(parts[m.first + pi_]);
                float an2 = (((uint)j >> 1) & 3) * 1.5707963 + 0.785; float3 l = S.round > 0.5 ? float3(cos(an2), 0, sin(an2)) : float3(((uint)j & 2) ? 1 : -1, 0, ((uint)j & 4) ? 0.35 : -0.35); l.y = frac(y * n) * 2 - 1;
                p = partPoint(S, l) + (S.round > 0.5 ? S.ax * l.x + S.az * l.z : S.ax * l.x) * 1.3 + ball * float3(0.9, 1.6, 0.9); col = lerp(pal[P_WARM].rgb, pal[P_HEAD].rgb, 0.5) * 1.1; energy = 2;
                if (e1.x < 0.25) { p.y -= 14 * e1.y * sign(0.5 - t); col *= 0.25 * (1 - e1.y) * (abs(t - 0.5) > 0.06 && abs(t - 0.5) < 0.42); }        // the blur it leaves behind
            } else if (b.x < 0.72) {                    // searchlights
                float j = floor(a.y * 2), sw = osc(0.10 + 0.03 * j, q0.x * 50 + j * 3), az_ = q0.y * TAU + j * 2.4 + 0.9 * osc(0.06, q0.z * 40 + j); float t = sqrt(a.z);
                float3 d = normalize(float3(cos(az_) * 0.7, 0.9 + 0.35 * sw, sin(az_) * 0.7)), sd = normalize(cross(d, float3(0, 0, 1)));
                float l = 420 * t, rr = l * 0.03 * sqrt(e1.y); p = float3(mid.x, P.top, mid.y) + d * l + rr * (cos(an) * sd + sin(an) * cross(sd, d)); col = pal[P_HEAD].rgb * 0.5 * (1 - t) * (1 - t); size = 0.5;
            } else {                                    // craft in the pattern
                float lane = floor(a.y * 5), craft = floor(a.z * 12), sg = ((uint)lane & 1) ? 1 : -1;
                float ang = TAU * ((craft + 0.35 * sin(craft * 7 + lane)) / 12 + sg * scroll(0.011 + 0.003 * lane)), rr = 62 + 13 * lane;
                p = float3(48 + rr * cos(ang), 70 + 52 * lane, 48 + rr * sin(ang));
                float3 d = float3(-sin(ang), 0, cos(ang)) * sg;
                col = vehicle(V_CAR, frac(craft * 0.37 + lane * 0.21), e1, ball, d, cellToView(cell, p), 0, p) * 1.5;
            }
        } else if (lots && L.site && L.H > 0) {         // tower crane over a building site
            // one job a minute: lower, hook on, lift, swing round, set down, come back empty
            float w = frac(scroll(1.0 / 60) + L.q.z), hgt = L.H + 16, t = a.z, over = smoothstep(0.30, 0.52, w) * (1 - smoothstep(0.78, 0.98, w)), ang = L.rnd.z * TAU + 2.2 * over, reach = lerp(25, 13, over); float3 d = float3(cos(ang), 0, sin(ang)); energy = 0.5;
            float drop = lerp(6, over > 0.5 ? 13 : min(hgt - 5, L.H + 6), smoothstep(0.02, 0.12, w) * (1 - smoothstep(0.18, 0.30, w)) + smoothstep(0.54, 0.62, w) * (1 - smoothstep(0.68, 0.76, w))); bool loaded = w > 0.15 && w < 0.65;
            if (e1.x < 0.36) { p = float3(L.c.x, hgt * t, L.c.y) + float3(e1.y < 0.5 ? -0.8 : 0.8, 0, e1.z < 0.5 ? -0.8 : 0.8); }
            else if (e1.x < 0.7) p = float3(L.c.x, hgt + (e1.y < 0.5 ? 0 : 1.8), L.c.y) + d * lerp(-11, 32, t);
            else if (e1.x < 0.8) p = lerp(float3(L.c.x, hgt + 9, L.c.y), float3(L.c.x, hgt + 1, L.c.y) + d * (e1.y < 0.5 ? -11 : 28), t);
            else if (e1.x < 0.87) p = float3(L.c.x, hgt - drop * t, L.c.y) + d * reach + ball * 0.08;
            else { float3 l = e1.y < 0.7 ? sign(ball) * float3(1, 1, 1) : ball; if (e1.y < 0.7) { if (e1.z < 0.5) l.x = ball.x; else l.z = ball.z; } p = float3(L.c.x, hgt - drop - 1, L.c.y) + d * (reach + 2.6 * l.x) + float3(-d.z, 0, d.x) * 1.1 * l.z + float3(0, 0.6 * l.y, 0); if (!loaded) p = float3(L.c.x, hgt - drop, L.c.y) + d * reach + ball * 0.3; }
            col = lerp(float3(1, 0.55, 0.1), pal[P_WARM].rgb, 0.4) * (e1.x >= 0.87 ? 1.3 : 0.9); if (e1.x > 0.695 && e1.x < 0.71) { p = float3(L.c.x, hgt + 9, L.c.y) + ball * 0.5; col = pal[P_TAIL].rgb * (8 + 6 * osc(0.9, L.q.z * 30)); }
        } else if (lots) {
            float3 o = float3(L.c.x, 0, L.c.y);
            if (e1.x < 0.45) {                          // glazed skybridges tying neighbours together
                Lot M = getLot(cell, lot ^ 1u); float y = floor(0.55 * min(L.H, M.H) / 3.7) * 3.7; energy = 0.5;
                if (y > 22 && L.q.y > 0.35 && L.middle && M.middle) { float t = a.z; p = float3(lerp(L.c.x, M.c.x, t), y + (e1.y < 0.5 ? 0 : 3), lerp(L.c.y, M.c.y, t) + (e1.z < 0.5 ? -1.6 : 1.6)); col = e1.y > 0.8 ? pal[P_WARM].rgb : paletteEdge(0.4) * 0.8; }
            } else if (P.top > 70 && P.rnd.x > 0.3 && L.middle) { float mm = b.y; p = float3(o.x, P.top + 18 * mm, o.z) + ball * 0.25; col = paletteEdge(0.5) * 0.25 + (mm > 0.93) * pal[P_TAIL].rgb * (9 + 7 * osc(0.9, P.rnd.z * 30)); energy = 0.6; }
            else { p = partPoint(P, float3(a.z * 2 - 1, 1, b.y * 2 - 1)); col = paletteEdge(0.5) * 0.3; }
        } else {                                        // steam, flares and greenery from the other districts
            float t = a.z; energy = 1;
            if (bt == B_INDUSTRY) {
                uint k = bv % 3 == 0 && e1.y < 0.6 ? (e1.z < 0.5 ? 3 : 7) : 20 + (uint)(e1.z * 4); P = unpackPart(parts[m.first + k]); float w = P.h.x * P.taper;
                bool flare = k >= 20 && h3(uint3(asuint(cell.x), asuint(cell.y), k)).x < 0.22; float an = b.y * TAU, rr = sqrt(a.y) * (w + (flare ? 1.5 * t : 15 * t));
                p = float3(P.c.x + rr * cos(an) + (flare ? 3 : 22) * t * t, P.c.y + P.h.y + (flare ? 11 : k < 20 ? 62 : 34) * t, P.c.z + rr * sin(an) + 4 * t * osc(0.3, t * 9));
                col = flare ? lerp(float3(1, 0.75, 0.35), float3(1, 0.22, 0.04), t) * 0.9 * (1 - t) : lerp(pal[P_MISTHIGH].rgb, pal[P_WARM].rgb, 0.15) * (1 - t) * (1 - t) * (k < 20 ? 1.6 : 0.5);
                size = flare ? 0.2 : 1 + 3 * t;
            } else if (bt == B_HOMES) { p = partPoint(P, float3(uv01.x * 2 - 1, 1, uv01.y * 2 - 1)); p.y += 1.5 * b.x; col = garden(b.x) * 0.8; if (P.round > 0.5) col *= 0.2; }
            else { float2 c = float2(a.y, floor(a.z * 9) / 9 + 0.05); p = float3(c.x * 70 + 13, 9 + 5 * frac(c.y * 7.7) - 6 * frac(c.x * 4) * (1 - frac(c.x * 4)), c.y * PITCH); col = accent(frac(c.y * 5.3)) * (frac(c.x * 40) < 0.35) * 1.6; energy = 0.5; }     // strings of lanterns
        }
        col *= energy * R.e.w; cond = max(condense(), 0.9);
    } else if (b.x < 0.40 && ((cell.x & 3) == 0 || boulevard(cell.y))) {
        // ---- sky lanes: craft stacked above the avenues, well clear of the towers ----
        bool alongZ = (cell.x & 3) == 0 && (!boulevard(cell.y) || b.y < 0.5); int lineNo = alongZ ? cell.x : cell.y, axis = alongZ ? cell.y : cell.x;
        uint li = (uint)(a.y * 4) & 3; bool fwd = frac(a.y * 4) < 0.5; uint ti = li + (fwd ? 4 : 0);
        float s = a.z * 6 - traffic[ti].y; int slot = (axis * 6 + (int)floor(s) - (int)traffic[ti].x) & 4095;
        float3 cr = h3(uint3((uint)slot, asuint(lineNo) * 2u + alongZ, 90u + ti + seed)), lr = h3(uint3(asuint(lineNo), alongZ, seed + 91u));
        float along = (floor(s) + 0.5 + traffic[ti].y) * 16, off = (fwd ? 1 : -1) * (5 + 3.5 * li) * (alongZ ? -1 : 1), y = (alongZ ? 72 : 112) + 22 * lr.x + 7 * li + 0.4 * osc(0.2, cr.x * 40);
        float3 dir = (alongZ ? float3(0, 0, 1) : float3(1, 0, 0)) * (fwd ? 1 : -1); p = alongZ ? float3(off, y + shiftLane(72 + 22 * lr.x, 94 + 22 * lr.x, 24), along) : float3(along, y, off);
        col = vehicle(cr.z > 0.93 ? V_PATROL : cr.z > 0.8 ? V_VAN : V_CAR, frac(cr.z * 9), e1, ball * 0.8, dir, cellToView(cell, p), 0, p) * (cr.y < 0.3) * 10 * (alongZ ? 1 : giveWay(p)); size = 0.1;
    } else if (b.x > 0.72 && ((cell.x & 15) == 8 || (cell.x & 63) == 33)) {
        // ---- airships cruising along the avenues and the river, screens aglow ----
        float tr = (cell.x & 31) == 8 ? 1 : -1, rel = ((cell.y & 7) + a.z) / 8 - tr * frac((fmod(signal.z, 8) + signal.w) / 8); int slot = (cell.y >> 3) + (int)floor(rel) - (int)(tr * floor(signal.z / 8));
        float z = (frac(rel) - 0.5) * 8 * PITCH, t = z / 42, rr = 10.5 * sqrt(max(1 - t * t, 0)) * (tr * t < 0 ? 0.85 + 0.15 * (1 - abs(t)) : 1); float3 sr = h3(uint3((uint)(slot & 511), asuint(cell.x >> 1), seed + 95u));
        bool on = abs(t) < 1 && sr.x < 0.34; float an = b.y * TAU, y = 178 + 30 * sr.y + shiftLane(178, 208, 38); float2 c = float2(cos(an), sin(an));
        p = float3(rr * c.x, y + rr * c.y, a.z * PITCH); col = paletteEdge(0.4) * (0.25 + 1.3 * (frac(an / TAU * 10) < 0.06));
        if (abs(c.x) > 0.55 && abs(t) < 0.55) col = accent(sr.z) * 3.5 * signage(float2(t * 0.9 * sign(c.x) + 0.5, c.y * 0.6 + 0.5), 3.2, uint3(asuint(cell.x), (uint)slot & 511u, seed), sr.z);
        else if (c.y < -0.97 && abs(t) < 0.25) { p.y -= 2.5; col = pal[P_WARM].rgb * 9; }
        col *= on * (river ? 120 : 60);
    } else {
        // ---- flocks of light spiralling up off a rooftop ----
        float3 f = cellHash(cell, 77);
        float life = frac(scroll(0.022) + f.y);
        float on = (f.x < 0.14) * smoothstep(0, 0.12, life) * (1 - smoothstep(0.6, 1, life));
        float strand = g.x, t = saturate(life * 1.3 - strand * 0.3);
        float ang = f.z * TAU + t * 9 + strand * 5, rad = 8 + 55 * t;
        p = float3(48 + cos(ang) * rad, 30 + 190 * t, 48 + sin(ang) * rad) + ball * ball * ball * (10 + 60 * t) + 6 * float3(osc(0.21, b.x * 60), osc(0.17, b.y * 60), osc(0.19, b.z * 60));
        col = lerp(pal[P_HEAD].rgb, pal[P_EDGE].rgb, b.y) * on * 1.6; size = 0.5;
        // other blocks contribute faint drifting dust instead
        if (f.x >= 0.14) { p = float3(a.y * 96, 20 + 170 * b.y, a.z * 96) + 12 * float3(osc(0.06, b.z * 50), osc(0.05, g.x * 50), osc(0.07, g.y * 50)); col = pal[P_MISTHIGH].rgb * 0.10; size = 1; }
    }
    splat(m, p, col, size, cond);
}
