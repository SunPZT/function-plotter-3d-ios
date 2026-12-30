#include <metal_stdlib>
using namespace metal;

struct VertexIn {
    float3 position [[attribute(0)]];
    float3 normal   [[attribute(1)]];
    float4 color    [[attribute(2)]];
};

struct VertexOut {
    float4 position [[position]];
    float3 normal;
    float3 worldPos;
    float4 color;
};

struct Uniforms {
    float4x4 mvp;
    float4 eye;
    float4 lightDir;
    float ambient;
    float _pad0;
    float _pad1;
    float _pad2;
};

vertex VertexOut vs_main(VertexIn in [[stage_in]],
                         constant Uniforms& u [[buffer(1)]]) {
    VertexOut o;
    o.position  = u.mvp * float4(in.position, 1.0);
    o.normal    = in.normal;
    o.worldPos  = in.position;
    o.color     = in.color;
    return o;
}

fragment float4 fs_surface(VertexOut in [[stage_in]],
                           constant Uniforms& u [[buffer(1)]]) {
    float3 N = normalize(in.normal);
    float3 V = normalize(u.eye.xyz - in.worldPos);
    // 双面光照: 从背面观察时翻转法线
    if (dot(N, V) < 0.0) N = -N;
    float3 L = normalize(u.lightDir.xyz);
    float3 H = normalize(L + V);
    float diff = max(dot(N, L), 0.0);
    float spec = pow(max(dot(N, H), 0.0), 24.0) * 0.28;
    float rim  = pow(1.0 - max(dot(N, V), 0.0), 3.0) * 0.14;
    float3 c   = in.color.rgb * (u.ambient + diff * 0.76) + float3(spec + rim);
    return float4(c, in.color.a);
}

fragment float4 fs_line(VertexOut in [[stage_in]]) {
    return in.color;
}
