// Streets, flyovers, trains, monorails and tube pods.
#include "splat.hlsli"

// ---- street traffic ----
// Signals work in half-cycles of HALF seconds on a checkerboard: while a junction lets Z traffic
// through, its neighbours let X traffic through. In one half-cycle each queue pulls away one car
// at a time, drives exactly one block and brakes to a stop at the next red, which then turns
// green. So nothing overlaps, and crossing streams never share a junction.
// The first place in every kerb lane belongs to a car that turns right there (turnPath).
// tools/traffic.py mirrors this block and checks it for collisions.
static const float HALF = 18, LAG = 0.8, KERB_LAG = 1.4, MAX_LAG = 4.6, RAMP = 4, CAR_GAP = 10, STOP = 6; static const uint QUEUE = 4;
float stopHalfX(int i) { return (i & 63) == 33 ? 13.0 : roadHalfX(i); }   // 13 makes both halves of a bridge equally long
float laneCount(float h) { return h > 15 ? 4 : h > 10 ? 3 : 1; }
float laneOffset(float h, float ln) { return (ln + 0.5) / laneCount(h) * (h - 3); }
// fraction of the block covered. kind 0: stop to stop, 1: no stop at the end, 2: no stop at the start
float legProgress(float u, float lag, int kind, out float brake) {
    float vq = HALF / (HALF - lag - RAMP * 0.5);      // speed each car carries over mid-bridge, in blocks per half-cycle
    float D = HALF - MAX_LAG, x = max(u - lag, 0); brake = 0;
    if (kind == 1) { float v = 1 / (HALF - lag - RAMP * 0.5); return x < RAMP ? 0.5 * v / RAMP * x * x : v * (x - RAMP * 0.5); }
    if (kind == 2) { float t = u / HALF; brake = t > 0.7; return vq * t * (1 - t) * (1 - t) + t * t * (3 - 2 * t); }
    x = min(x, D); float v = 1 / (D - RAMP);
    brake = x <= 0 || x > D - RAMP;
    return x < RAMP ? 0.5 * v / RAMP * x * x : x < D - RAMP ? v * (x - RAMP * 0.5) : 1 - 0.5 * v / RAMP * (D - x) * (D - x);
}
// A right turn from one kerb lane into the next. Axes: f = heading before, r = heading after, origin = junction centre.
// own/into/next = half widths of the road left, the road joined and the next road across.
float2 turnPath(float u, float own, float into, float next, out float2 head, out float brake, out float turning) {
    const float R = 8, T1 = 5.2, T2 = 12, A = 1.15;
    float o1 = laneOffset(own, laneCount(own) - 1), o2 = laneOffset(into, laneCount(into) - 1);
    float L1 = into + STOP - o2 - R, arc = R * 1.5707963, L2 = PITCH - next - STOP - o1 - R;
    float s1 = 0.5 * A * T1 * T1, D = L1 + arc + L2 - s1, s;
    if (u < T1) { s = 0.5 * A * u * u; brake = u <= 0; }
    else { float x = min((u - T1) / T2, 1); s = s1 + D * (A * T1 * T2 / D * x * (1 - x) * (1 - x) + x * x * (3 - 2 * x)); brake = x > 0.62; }
    turning = s < L1 + arc;
    if (s < L1) { head = float2(1, 0); return float2(-into - STOP + s, o1); }
    if (s < L1 + arc) { float a = (s - L1) / R; head = float2(cos(a), sin(a)); return float2(-o2 - R + R * sin(a), o1 + R - R * cos(a)); }
    head = float2(0, 1); return float2(-o2, o1 + R + s - L1 - arc);
}

[numthreads(128, 1, 1)]
void main(uint3 gid : SV_GroupID, uint gi : SV_GroupIndex) {
    Mote m = begin(gid.x, gi, 4097u);
    int2 cell = m.cell; float3 a = m.a, b = m.b, g = m.g, ball = m.ball, e1 = m.e1;
    bool river = isRiver(cell.x); int nCyc = (int)signal.x; float cyc = signal.y;
    float3 p = 0, col = 0;
    float pick = b.y; int lz = lineZ(cell.x), lx = lineX(cell.y);
    bool onZ = lz != L_NONE && pick < 0.34, onX = !onZ && lx != L_NONE && pick > 0.66; int kind = onZ ? lz : onX ? lx : L_NONE;
    int lineNo = onZ ? cell.x : cell.y, axis = onZ ? cell.y : cell.x; float Y = lineY(kind, onZ);
    float3 dir; float brake = 0;
    if (kind == L_FLYOVER) {                        // free flowing, one speed per lane
        uint li = (uint)(a.y * 4) & 3; bool fwd = frac(a.y * 4) < 0.5; uint ti = li + (fwd ? 4 : 0);
        float s = a.z * 6 - traffic[ti].y; int slot = (axis * 6 + (int)floor(s) - (int)traffic[ti].x) & 4095;
        float3 cr = h3(uint3((uint)slot, asuint(lineNo) * 2u + onZ, 64u + ti + seed));
        float along = (floor(s) + 0.35 + 0.3 * cr.x + traffic[ti].y) * 16, off = (fwd ? 1 : -1) * (1.3 + li * 1.95) * (onZ ? -1 : 1);
        dir = (onZ ? float3(0, 0, 1) : float3(1, 0, 0)) * (fwd ? 1 : -1);
        p = onZ ? float3(off, Y + 0.9, along) : float3(along, Y + 0.9, off);
        col = vehicle(vehicleType(frac(cr.z * 7)), cr.z, e1, ball * 0.7, dir, cellToView(cell, p), 0, p) * (cr.y < 0.42) * 3.4;
    } else if (kind != L_NONE) {                    // trains, monorails, maglev, tube pods
        // Each track has its own speed; each train its own length, place in the timetable and habit of
        // easing off or pushing on. The slots are long enough that they can never catch one another.
        float tr = a.y < 0.5 ? -1 : 1; bool tube = kind == L_TUBE, mag = kind == L_MAGLEV, hang = kind == L_HANGING;
        uint v = (uint)(h3(uint3(asuint(lineNo), onZ, seed + (tr < 0 ? 610u : 611u))).x * 3) + (tube ? 5 : mag ? 4 : hang ? 0 : 1);
        float2 ph = trains[v].xy; float rel = ((axis & 15) + a.z) / 16 - tr * ph.y; int slot = (axis >> 4) + (int)floor(rel) - (int)(tr * ph.x);
        uint3 tk = uint3((uint)(slot & 4095), asuint(lineNo) * 2u + onZ, seed + (tr < 0 ? 613u : 614u)); float3 tr3 = h3(tk), tr4 = h3(tk + uint3(0, 0, 50));
        float s = frac(rel) * 16 * PITCH; if (tr < 0) s = 16 * PITCH - s;
        float lng = tube ? 14 : mag ? 27 * (2 + floor(tr4.y * 6)) : hang ? 20.6 * (1 + floor(tr4.y * 3)) : 18.4 * (2 + floor(tr4.y * tr4.y * 7));
        float f = s - 150 - 950 * tr4.x - 100 * osc(0.06 + 0.05 * tr4.z, tr3.z * 50);       // runs from tail to nose
        bool on = tr3.x < 0.62; if (tube && tr4.y > 0.6) f = f < 70 ? f : f - 45;            // some pods travel in pairs
        on = on && f > 0 && f < lng;
        float carL = mag ? 27 : hang ? 20.6 : 18.4, carr = frac(f / carL), nose = saturate((lng - f) / (mag ? 16 : 3)) * saturate(f / (mag ? 16 : 3));
        float wy = e1.x, hw = (mag ? 1.5 : 1.25) * lerp(0.35, 1, nose), y = (hang ? -4.2 : 0.4) + 3.1 * wy * lerp(0.5, 1, nose);
        float3 q = float3(tr * (hang ? 2.2 : 1.55) + (e1.y < 0.5 ? -hw : hw), Y + y, a.z * PITCH); bool glaz = wy > 0.45 && wy < 0.8;
        float3 liv = accent(tr3.y);
        col = glaz ? lerp(pal[P_WARM].rgb, pal[P_HEAD].rgb, 0.5) * 9 * (frac(f / 2.3) > 0.2) : liv * (wy < 0.12 ? (mag ? 13 : 4) : 1.6);
        col *= on * (carr > 0.045 || mag);
        if (on && lng - f < 1.5) col += pal[P_HEAD].rgb * 9; if (on && f < 1.5) col += pal[P_TAIL].rgb * 9;
        if (tube) { q.x = tr * 1.4 + ball.x * 0.9; q.y = Y + 0.8 * ball.y; col = pal[P_HEAD].rgb * on * 22 * (0.3 + 0.7 * f / lng); }
        p = onZ ? q : q.zyx;
    } else {                                        // streets
        uint pickT = (uint)(e1.x * 1009) % 5; float3 rr = float3(frac(e1.x * 5), e1.yz);
        bool alongZ = b.z < 0.55 && (cell.x & 63) != 33;
        float half_ = alongZ ? roadHalfX(cell.x) : roadHalfZ(cell.y), lanes = laneCount(half_);
        if (!river && a.y < (lanes > 1 ? 0.14 : 0.3)) {      // right-turners, working round this block one corner at a time
            uint c = (uint)(a.z * 4) & 3; int par = (cell.x + cell.y) & 1; bool moving = ((nCyc + par) & 1) == 0; int m = (nCyc + par) >> 1;
            float X0 = roadHalfX(cell.x), X1 = roadHalfX(cell.x + 1), Z0 = roadHalfZ(cell.y), Z1 = roadHalfZ(cell.y + 1);
            float3 w = c == 0 ? float3(X1, Z1, X0) : c == 1 ? float3(Z1, X0, Z0) : c == 2 ? float3(X0, Z0, X1) : float3(Z0, X1, Z1);
            float2 hd; float turning; float2 q = turnPath(moving ? cyc : HALF, w.x, w.y, w.z, hd, brake, turning);
            float3 F = c == 0 ? float3(0, 0, 1) : c == 1 ? float3(-1, 0, 0) : c == 2 ? float3(0, 0, -1) : float3(1, 0, 0), Rr = float3(-F.z, 0, F.x);
            float3 cr = h3(uint3(asuint(cell.x), asuint(cell.y), seed + 800u + ((c - (uint)m) & 3u)));
            dir = F * hd.x + Rr * hd.y; p = float3((c == 0 || c == 3) ? PITCH : 0, 1, c < 2 ? PITCH : 0) + F * q.x + Rr * q.y;
            int type = vehicleType(cr.y * 0.79);        // bikes, cars and vans
            float3 base = p; col = vehicle(type, cr.z, rr, ball * 0.7, dir, cellToView(cell, p), brake, p) * (cr.x < 0.6) * 1.3;
            if (turning && rr.x > 0.62 && frac(rr.z * 17) < 0.5) { p = base + dir * (rr.y < 0.5 ? 2.1 : -2.1) + Rr * hd.x * 0.9 - F * hd.y * 0.9 + ball * 0.12; col = float3(1, 0.5, 0.05) * 3.5 * (cr.x < 0.6) * smoothstep(-0.2, 0.5, osc(8, 0)); }    // indicator
        } else {                                    // straight on: queue, pull away, cruise, brake, stop
            int ln0 = alongZ ? cell.x : cell.y, ax = alongZ ? cell.y : cell.x;
            float ln = min(floor(e1.y * lanes), lanes - 1), q = min(floor(a.z * QUEUE), QUEUE - 1.0); rr.y = frac(e1.y * lanes * 7);
            int sd = b.x < 0.5 ? -1 : 1, k = ax + 1;    // k = the junction this platoon leaves from in this half-cycle
            if (((ln0 + k + nCyc) & 1) != (alongZ ? 0 : 1)) k--;
            int k2 = k + sd; bool kerb = ln == lanes - 1; float spot = q + kerb;
            float h0 = alongZ ? roadHalfZ(k) : stopHalfX(k), h1 = alongZ ? roadHalfZ(k2) : stopHalfX(k2);
            int knd = alongZ ? 0 : (k2 & 63) == 33 ? 1 : (k & 63) == 33 ? 2 : 0;       // nobody stops mid-bridge
            float from = (k - ax) * PITCH - sd * (h0 + STOP + spot * CAR_GAP), to = (k2 - ax) * PITCH - sd * (h1 + STOP + spot * CAR_GAP);
            float along = lerp(from, to, legProgress(cyc, LAG * spot + (kerb ? KERB_LAG : 0), knd, brake));
            uint car = (uint)((k - sd * nCyc) & 4095);  // stays with the same car as it moves on
            float3 cr = h3(uint3(car * 8u + (uint)q, asuint(ln0) * 2u + alongZ, (uint)ln * 2u + (sd > 0) + seed + 300u));
            float off = laneOffset(half_, ln) * (alongZ ? -sd : sd);         // keep right
            dir = (alongZ ? float3(0, 0, 1) : float3(1, 0, 0)) * sd;
            p = alongZ ? float3(off, 1, along) : float3(along, 1, off);
            bool inTunnel = !alongZ && !boulevard(cell.y) && abs(((cell.x & 63) - 33) * PITCH + along) < 82;  // small roads duck under the river
            col = vehicle(vehicleType(frac(cr.z * 7)), cr.z, rr, ball * 0.7, dir, cellToView(cell, p), brake, p) * (cr.y < (lanes > 1 ? 0.45 : 0.34)) * !inTunnel * (lanes > 1 ? 3.6 : 1.5);
        }
    }
    splat(m, p, col, 0.06, 1);
}
