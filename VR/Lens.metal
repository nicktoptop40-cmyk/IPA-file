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

struct StreamUniforms {
    // Da cabeça agora para a cabeça com que o PC desenhou.
    float3x3 turn;
    float2 view;
    float2 frame;
    float side;
};

// Imagem do PC: corrige a lente e gira o quadro para onde a cabeça já está.
fragment float4 stream_fragment(LensVertex in [[stage_in]],
                                texture2d<float> luma [[texture(0)]],
                                texture2d<float> chroma [[texture(1)]],
                                constant LensUniforms &lens [[buffer(0)]],
                                constant StreamUniforms &stream [[buffer(1)]]) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float2 stretch = float2(lens.aspect, 1);
    float2 point = (in.uv - lens.center) * stretch;
    float r2 = dot(point, point) * 4;
    float2 source = 0.5 + point * (1 + lens.k1 * r2 + lens.k2 * r2 * r2) / lens.scale / stretch;
    float2 margin = min(source, 1 - source);
    float inside = saturate(min(margin.x, margin.y) * 80 + 0.5);

    float3 ray = stream.turn * float3((source.x * 2 - 1) * stream.view.x, (1 - source.y * 2) * stream.view.y, -1);
    float2 slope = ray.xy / max(-ray.z, 0.01) / stream.frame;
    float2 uv = float2(slope.x, -slope.y) * 0.5 + 0.5;
    float2 edge = min(uv, 1 - uv);
    inside *= saturate(min(edge.x, edge.y) * 80 + 0.5) * (ray.z < 0 ? 1 : 0);
    // Meio pixel de folga para um olho não vazar no outro.
    float half_pixel = 1.0 / luma.get_width();
    uv = float2((clamp(uv.x, half_pixel * 2, 1 - half_pixel * 2) + stream.side) * 0.5, uv.y);

    // BT.709, faixa de vídeo.
    float y = (luma.sample(linear, uv).r - 16.0 / 255) * 255 / 219;
    float2 c = (chroma.sample(linear, uv).rg - 128.0 / 255) * 255 / 224;
    float3 color = saturate(float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x));
    // A tela recebe luz linear.
    color = select(pow((color + 0.055) / 1.055, 2.4), color / 12.92, color <= 0.04045);
    return float4(color * inside, 1);
}

// Mundo real: a câmera atrás e a cena, com fundo transparente, por cima.
fragment float4 passthrough_fragment(LensVertex in [[stage_in]],
                                     texture2d<float> luma [[texture(0)]],
                                     texture2d<float> chroma [[texture(1)]],
                                     texture2d<float> eye [[texture(2)]],
                                     constant LensUniforms &lens [[buffer(0)]],
                                     constant StreamUniforms &stream [[buffer(1)]]) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float2 stretch = float2(lens.aspect, 1);
    float2 point = (in.uv - lens.center) * stretch;
    float r2 = dot(point, point) * 4;
    float2 source = 0.5 + point * (1 + lens.k1 * r2 + lens.k2 * r2 * r2) / lens.scale / stretch;
    float2 margin = min(source, 1 - source);
    float inside = saturate(min(margin.x, margin.y) * 80 + 0.5);

    float3 ray = stream.turn * float3((source.x * 2 - 1) * stream.view.x, (1 - source.y * 2) * stream.view.y, -1);
    float2 slope = ray.xy / max(-ray.z, 0.01) / stream.frame;
    float2 uv = float2(slope.x, -slope.y) * 0.5 + 0.5;
    float2 edge = min(uv, 1 - uv);
    // Onde a câmera não alcança, a imagem escurece aos poucos.
    float seen = saturate(min(edge.x, edge.y) * 12 + 0.5) * (ray.z < 0 ? 1 : 0);

    // BT.709, faixa completa.
    float y = luma.sample(linear, uv).r;
    float2 c = chroma.sample(linear, uv).rg - 128.0 / 255;
    float3 color = saturate(float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x));
    color = select(pow((color + 0.055) / 1.055, 2.4), color / 12.92, color <= 0.04045);
    float4 front = eye.sample(linear, source);
    return float4((front.rgb + color * seen * (1 - front.a)) * inside, 1);
}
