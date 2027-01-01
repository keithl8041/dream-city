#include "common.hlsli"
StructuredBuffer<uint> counts : register(t0);
Texture2D img : register(t0);
Texture2D bloom : register(t1);
SamplerState lin : register(s0);
void FullVS(uint i : SV_VertexID, out float4 p : SV_Position, out float2 uv : TEXCOORD0) {
    uv = float2((i << 1) & 2, i & 2); p = float4(uv * float2(2, -2) + float2(-1, 1), 0, 1);
}
float4 ResolvePS(float4 sp : SV_Position) : SV_Target {     // fixed-point mote sums -> float texture
    uint at = ((uint)sp.y * (uint)dstSize.x + (uint)sp.x) * 3;
    return float4(float3(counts[at], counts[at + 1], counts[at + 2]) / 4096.0, 1);
}
float3 tone(float3 x) { return saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14)); }
float4 main(float4 sp : SV_Position, float2 uv : TEXCOORD0) : SV_Target {
    float3 c = img.SampleLevel(lin, uv, 0).rgb;
    float3 b = bloom.SampleLevel(lin, uv, 0).rgb;
    c = c * 0.62 + b * (0.5 + 0.2 * swell);
    float2 q = uv - 0.5;
    c *= 1 - 0.75 * dot(q, q);
    c *= 1.15;
    float lum = dot(c, float3(0.3, 0.55, 0.15));
    c *= lum / (lum + 0.07 + 0.10 * swell);     // soft toe: sink the haze, keep the lights
    // tone map mostly by brightness, so strong lights keep their hue instead of going white
    float l = max(max(c.r, c.g), c.b) + 1e-5;
    c = lerp(tone(c), c / l * tone(l.xxx).x, 0.6);
    c = lerp(dot(c, float3(0.25, 0.6, 0.15)), c, 1.12); c = max(c, 0);
    c = pow(c, 1 / 2.2) * intro;
    float2 s = sp.xy + 5.588 * (frameId & 63);
    float3 d = float3(hash12(s) + hash12(s + 71.3), hash12(s + 13.7) + hash12(s + 97.1), hash12(s + 29.1) + hash12(s + 41.9)) - 1;
    return float4(c + d / 255, 1);
}
