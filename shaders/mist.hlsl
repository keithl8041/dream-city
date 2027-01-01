// Quarter-res raymarched ground mist, lit by the blurred glow of the previous frame.
#include "common.hlsli"
Texture2D<float> occ : register(t0);
Texture2D glow : register(t1);
SamplerState lin : register(s0);

float n3(float3 x) {        // value noise, lattice period 128 in xz
    float3 i = floor(x), f = frac(x); f = f * f * (3 - 2 * f);
    int3 c = (int3)i; float r[8];
    [unroll] for (int k = 0; k < 8; k++) {
        int3 o = c + int3(k & 1, (k >> 1) & 1, k >> 2); o.xz &= 127;
        r[k] = h3(uint3(asuint(o.x), asuint(o.y), asuint(o.z) + seed)).x;
    }
    return lerp(lerp(lerp(r[0], r[1], f.x), lerp(r[2], r[3], f.x), f.y), lerp(lerp(r[4], r[5], f.x), lerp(r[6], r[7], f.x), f.y), f.z);
}
float4 main(float4 sp : SV_Position, float2 uv : TEXCOORD0) : SV_Target {
    float2 n = uv * 2 - 1;
    float3 dir = camFwd.xyz + camRight.xyz * camRight.w * n.x - camUp.xyz * camUp.w * n.y;
    float zEnd = min(camFwd.w / max(occ.SampleLevel(lin, uv, 0), 1e-5), 2400);
    float3 light = glow.SampleLevel(lin, uv, 0).rgb;
    const int STEPS = 22; const float TOP = 130;
    float y0 = camPos.y, dy = dir.y;
    float zA = 15, zB = zEnd;
    if (dy < -1e-3 && y0 > TOP) zA = max(zA, (TOP - y0) / dy);
    else if (y0 > TOP) zA = zEnd;       // level or climbing rays never enter the mist
    else if (dy > 1e-3) zB = min(zEnd, (TOP - y0) / dy);        // and from inside they leave it at the top
    float3 acc = 0; float T = 1;
    float jit = frac(ign(sp.xy) + (frameId & 63) * 0.61803399);
    if (zA < zB) {
        float prev = zA;
        [loop] for (int i = 0; i < STEPS; i++) {
            float s = (i + jit) / STEPS; float z = zA + (zB - zA) * s * lerp(s, 1, 0.5);
            float dz = z - prev; prev = z;
            float3 v = dir * z;
            float y = v.y + y0 - swell * max(v.x, 0) * max(v.x, 0) * 0.00005;   // follow the bent ground
            float2 w = v.xz + camPos.xz + worldWrap;
            float3 q = float3(w.x, y, w.y) / PITCH; q.z += camPos.w * (128.0 / TWRAP);
            float f = n3(q) * 0.55 + n3(q * 2 + 7) * 0.3 + n3(q * 4 + 3) * 0.15;
            float dens = exp(-max(y, 0) / 26) * smoothstep(0.42, 0.72, f) * 0.0170 + 0.00041 * (1 - smoothstep(70, TOP, y));     // thins to nothing at the top, so passing through it is seamless
            dens *= pal[P_MISTLOW].w;
            float a = 1 - exp(-dens * dz);
            float3 c = lerp(pal[P_MISTLOW].rgb, pal[P_MISTHIGH].rgb, saturate(y / 70 + f * 0.5)) * pal[P_MISTHIGH].w;
            acc += T * a * (c + light * 0.42); T *= 1 - a;
        }
    }
    float horizon = exp(-abs(dir.y / length(dir.xz) + 0.02) * 7);
    float far = smoothstep(1100, 2080, zEnd);
    acc += T * far * (pal[P_SKY].rgb + pal[P_MISTHIGH].rgb * pal[P_MISTHIGH].w * horizon * 0.8);
    T *= 1 - 0.8 * far;
    return float4(acc, T);
}
