// Composes the frame and folds it into the warped previous one. Calm: reprojected, acts as
// anti-aliasing. Swell: lights leave long soft trails.
#include "common.hlsli"
Texture2D l0 : register(t0);
Texture2D l1 : register(t1);
Texture2D l2 : register(t2);
Texture2D mist : register(t3);
Texture2D hist : register(t4);
Texture2D<float> occ : register(t5);
SamplerState lin : register(s0);

float3 cubic(Texture2D t, float2 uv) {      // B-spline upsample so soft motes stay round
    float2 sz; t.GetDimensions(sz.x, sz.y);
    float2 p = uv * sz - 0.5, f = frac(p), i = floor(p) + 0.5;
    float2 w0 = (1 - f) * (1 - f) * (1 - f) / 6, w1 = (4 - 6 * f * f + 3 * f * f * f) / 6, w3 = f * f * f / 6, w2 = 1 - w0 - w1 - w3;
    float2 a = w0 + w1, b = w2 + w3, pa = (i - 1 + w1 / a) / sz, pb = (i + 1 + w3 / b) / sz;
    return (t.SampleLevel(lin, pa, 0).rgb * a.x + t.SampleLevel(lin, float2(pb.x, pa.y), 0).rgb * b.x) * a.y
         + (t.SampleLevel(lin, float2(pa.x, pb.y), 0).rgb * a.x + t.SampleLevel(lin, pb, 0).rgb * b.x) * b.y;
}
float3 scene(float2 uv) {
    float4 m = mist.SampleLevel(lin, uv, 0);
    return (l0.SampleLevel(lin, uv, 0).rgb + cubic(l1, uv) + cubic(l2, uv)) * m.a + m.rgb;
}
float4 main(float4 sp : SV_Position, float2 uv : TEXCOORD0) : SV_Target {
    float asp = res.x / res.y;
    float3 cur = scene(uv);
    float2 c = (uv - 0.5) * float2(asp, 1);

    // where was this surface last frame?
    float z = min(camFwd.w / max(occ.SampleLevel(lin, uv, 0), 1e-5), 3000);
    float2 n = uv * 2 - 1;
    float3 v = (camFwd.xyz + camRight.xyz * camRight.w * n.x - camUp.xyz * camUp.w * n.y) * z + camPos.xyz - prevPos.xyz;
    float pz = max(dot(v, prevFwd.xyz), 1);
    float2 pu = float2(dot(v, prevRight.xyz) / camRight.w, -dot(v, prevUp.xyz) / camUp.w) / pz * 0.5 + 0.5;

    // a slow drift outwards with the faintest ripple, so trails soften rather than swirl
    float2 f = c * 0.05 + 0.004 * float2(sin(c.y * 5 + osc(0.23, 0) * 3), cos(c.x * 4 + osc(0.19, 1) * 3));
    pu -= f / float2(asp, 1) * swell * dt;

    float3 h = hist.SampleLevel(lin, pu, 0).rgb;
    float ang = hueRate * dt;       // slow hue drift of the trails
    float3 ax = 0.57735; h = max(0, h * cos(ang) + cross(ax, h) * sin(ang) + ax * dot(ax, h) * (1 - cos(ang)));
    float keep = histKeep * (all(pu == saturate(pu)) ? 1 : 0);
    float3 outc = lerp(cur, h, keep);
    return float4(min(outc, 64), 1);
}
