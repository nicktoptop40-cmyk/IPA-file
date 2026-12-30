#include <metal_stdlib>
using namespace metal;

struct LensUniforms {
    float2 center;
    float aspect;
    float k1;
    float k2;
    float scale;
};

struct LensVertex {
    float4 position [[position]];
    float2 uv;
};

// Um triângulo que cobre a viewport inteira.
vertex LensVertex lens_vertex(uint id [[vertex_id]]) {
    float2 corner = float2((id << 1) & 2, id & 2);
    LensVertex out;
    out.position = float4(corner * 2 - 1, 0, 1);
    out.uv = float2(corner.x, 1 - corner.y);
    return out;
}

// Pré-distorção em barril, que anula a distorção em almofada da lente.
fragment float4 lens_fragment(LensVertex in [[stage_in]],
                              texture2d<float> eye [[texture(0)]],
                              constant LensUniforms &lens [[buffer(0)]]) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float2 stretch = float2(lens.aspect, 1);
    float2 point = (in.uv - lens.center) * stretch;
    float r2 = dot(point, point) * 4;
    float2 source = 0.5 + point * (1 + lens.k1 * r2 + lens.k2 * r2 * r2) / lens.scale / stretch;
    float2 margin = min(source, 1 - source);
    float inside = saturate(min(margin.x, margin.y) * 80 + 0.5);
    // Fora da lente é preto opaco: na camada das mãos, isso também esconde as sobras das janelas.
    float4 color = eye.sample(linear, source) * inside;
    return float4(color.rgb, color.a + 1 - inside);
}
