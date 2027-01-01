#include "common.hlsli"
Texture2D src : register(t0);
Texture2D low : register(t1);
SamplerState lin : register(s0);
float4 DownPS(float4 sp : SV_Position, float2 uv : TEXCOORD0) : SV_Target {
    float2 t = 1 / srcSize;
    float3 c = src.SampleLevel(lin, uv, 0).rgb * 4;
    c += src.SampleLevel(lin, uv + t * float2(1, 1), 0).rgb + src.SampleLevel(lin, uv + t * float2(-1, 1), 0).rgb
       + src.SampleLevel(lin, uv + t * float2(1, -1), 0).rgb + src.SampleLevel(lin, uv - t, 0).rgb;
    return float4(c / 8, 1);
}
float4 UpPS(float4 sp : SV_Position, float2 uv : TEXCOORD0) : SV_Target {
    float2 t = 0.5 / srcSize; float3 c = 0;     // srcSize = the smaller level
    c += low.SampleLevel(lin, uv + t * float2(-2, 0), 0).rgb + low.SampleLevel(lin, uv + t * float2(2, 0), 0).rgb
       + low.SampleLevel(lin, uv + t * float2(0, -2), 0).rgb + low.SampleLevel(lin, uv + t * float2(0, 2), 0).rgb;
    c += 2 * (low.SampleLevel(lin, uv + t, 0).rgb + low.SampleLevel(lin, uv - t, 0).rgb
       + low.SampleLevel(lin, uv + t * float2(1, -1), 0).rgb + low.SampleLevel(lin, uv + t * float2(-1, 1), 0).rgb);
    return float4(lerp(src.SampleLevel(lin, uv, 0).rgb, c / 12, 0.62), 1);
}
