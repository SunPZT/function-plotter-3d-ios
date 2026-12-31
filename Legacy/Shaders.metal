#include <metal_stdlib>
using namespace metal;

// 显式按 vertex_id 从 buffer 读取，不依赖 MTLVertexDescriptor / stage_in，
// 规避部分 A11 / iOS 16 驱动在顶点属性映射上的兼容问题。
struct Vert {
    float4 position;
    float4 normal;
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

struct VertexOut {
    float4 position [[position]];
    float3 normal;
    float3 worldPos;
    float4 color;
};

vertex VertexOut vs_main(constant Vert* verts [[buffer(0)]],
                         uint vid [[vertex_id]],
                         constant Uniforms& u [[buffer(1)]]) {
    Vert v = verts[vid];
    VertexOut o;
    o.position = u.mvp * float4(v.position.xyz, 1.0);
    o.normal   = v.normal.xyz;
    o.worldPos = v.position.xyz;
    o.color    = v.color;
    return o;
}

fragment float4 fs_surface(VertexOut in [[stage_in]],
                           constant Uniforms& u [[buffer(1)]]) {
    float3 N = normalize(in.normal);
    float3 V = normalize(u.eye.xyz - in.worldPos);
    if (dot(N, V) < 0.0) N = -N;
    float3 L = normalize(u.lightDir.xyz);
    float3 H = normalize(L + V);
    float diff = max(dot(N, L), 0.0);
    float spec = pow(max(dot(N, H), 0.0), 24.0) * 0.28;
    float rim  = pow(1.0 - max(dot(N, V), 0.0), 3.0) * 0.14;
    float3 c   = in.color.rgb * (u.ambient + diff * 0.76) + float3(spec + rim);
    return float4(c, 1.0);
}

fragment float4 fs_line(VertexOut in [[stage_in]]) {
    return float4(in.color.rgb, 1.0);
}
