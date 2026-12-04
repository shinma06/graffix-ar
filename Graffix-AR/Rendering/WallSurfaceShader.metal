#include <metal_stdlib>
using namespace metal;

struct WallUniforms {
    float4 wallWindow;             // displayed left, top, width, height in wall meters
    float4 paintBounds;            // rasterized left, top, width, height in the same meters
    float4 mix;                    // ambient, emission, UV reveal, freshness
    float4 eyeAndKelvin;           // wall-local viewing direction and camera white point
    uint4 mode;                    // substrate, camera mode, canvas milliseconds, reduce motion
    float4x4 cameraFromUV;
    float4 calibration;            // normalized fx, fy, cx, cy
};

struct Quad {
    float4 position [[position]];
    float2 uv;
    float2 local;
};

vertex Quad wallQuad(uint index [[vertex_id]], constant float4 &rect [[buffer(0)]]) {
    float2 local(index & 1, index >> 1);
    float2 uv = rect.xy + local * rect.zw;
    return { float4(uv * float2(2, -2) + float2(-1, 1), 0, 1), uv, local };
}

vertex Quad wallTileQuad(uint index [[vertex_id]], constant float4 &rect [[buffer(0)]],
                         constant WallUniforms &u [[buffer(1)]]) {
    float2 local(index & 1, index >> 1);
    float2 paintUV = rect.xy + local * rect.zw;
    float2 offset = (u.paintBounds.xy - u.wallWindow.xy) * float2(1, -1);
    float2 uv = (offset + paintUV * u.paintBounds.zw) / u.wallWindow.zw;
    return { float4(uv * float2(2, -2) + float2(-1, 1), 0, 1), paintUV, local };
}

constant half3 luma = half3(0.2126h, 0.7152h, 0.0722h);
constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);

float hashCell(float2 p) {
    uint2 cell = as_type<uint2>(int2(p));
    uint n = cell.x * 1597334677u ^ cell.y * 3812015801u;
    n = (n ^ (n >> 16)) * 2246822519u;
    return float(n ^ (n >> 13)) * (1.0 / 4294967296.0);
}

float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3 - 2 * f);
    return mix(mix(hashCell(i), hashCell(i + float2(1, 0)), f.x),
               mix(hashCell(i + float2(0, 1)), hashCell(i + 1), f.x), f.y);
}

// RGB is linear reflected light. A carries relief for the paint's local normal.
float4 substrate(float2 p, uint style) {
    float pores = noise(p * 280);
    float chips = noise(p * 92);
    float variation = noise(p * 3.1);
    float relief;
    float3 color;
    if (style == 1) {
        float course = p.y / 0.082;
        float2 bond = float2(p.x / 0.236 + 0.5 * floor(course), course);
        float2 edge = (0.5 - abs(fract(bond) - 0.5)) * float2(0.236, 0.082);
        float face = smoothstep(0.002, 0.007, min(edge.x, edge.y) + (chips - 0.5) * 0.006);
        float firing = hashCell(floor(bond));
        float3 clay = mix(float3(0.19, 0.049, 0.024), float3(0.46, 0.135, 0.061), firing);
        color = mix(float3(0.18, 0.165, 0.142), clay, face) * (0.65 + 0.38 * chips + 0.19 * pores);
        relief = 0.16 + 0.53 * face + 0.13 * chips + 0.12 * pores;
    } else if (style == 2) {
        float rib = cos(2 * M_PI_F * p.y / 0.092);
        float fold = smoothstep(-0.88, 0.75, rib);
        float brush = noise(p * float2(8, 620));
        relief = 0.16 + 0.69 * fold + 0.10 * brush;
        color = float3(0.26, 0.29, 0.32) * (0.47 + 0.65 * fold + 0.20 * brush);
        color += pow(saturate(1 - abs(rib - 0.45)), 9.0) * float3(0.15, 0.17, 0.20);
    } else {
        float2 panel = fract(p / float2(1.22, 0.61));
        float2 seamDistance = min(panel, 1 - panel) * float2(1.22, 0.61);
        float seam = smoothstep(0.0008, 0.0045, min(seamDistance.x, seamDistance.y));
        float pits = smoothstep(0.19, 0.32, pores);
        relief = 0.23 + 0.16 * seam + 0.24 * pores + 0.24 * chips;
        color = float3(0.32, 0.298, 0.263) * (0.46 + 0.23 * variation + 0.25 * chips + 0.19 * pores)
              * (0.79 + 0.21 * seam) * (0.72 + 0.28 * pits);
    }
    return float4(color, relief);
}

fragment half4 wallBackdrop(Quad q [[stage_in]], constant WallUniforms &u [[buffer(0)]],
                            texture2d<float> cameraY [[texture(0)]],
                            texture2d<float> cameraChroma [[texture(1)]]) {
    if (u.mode.y == 1) {
        float2 offset = (u.wallWindow.xy - u.paintBounds.xy) * float2(1, -1);
        float2 cameraUV = (offset + q.uv * u.wallWindow.zw) / u.paintBounds.zw;
        float3 eye = (u.cameraFromUV * float4(cameraUV, 0, 1)).xyz;
        float2 st = eye.xy * float2(1, -1) / max(0.001, -eye.z) * u.calibration.xy + u.calibration.zw;
        float y = cameraY.sample(linearClamp, st).r;
        float2 cbcr = cameraChroma.sample(linearClamp, st).rg - 0.5;
        float3 rgb = saturate(y + float3(1.402 * cbcr.y, -0.344136 * cbcr.x - 0.714136 * cbcr.y, 1.772 * cbcr.x));
        float3 linear = select(pow((rgb + 0.055) / 1.055, 2.4), rgb / 12.92, rgb <= 0.04045);
        return half4(half3(linear), dot(half3(linear), luma));
    }
    float2 p = u.wallWindow.xy + q.uv * u.wallWindow.zw * float2(1, -1);
    float4 wall = substrate(p, u.mode.x);
    return half4(half3(wall.rgb * u.mix.x), half(wall.a));
}

struct PaintOutput {
    half4 pigment [[color(0)]];
    half4 emission [[color(1)]];
};

fragment PaintOutput wallPigment(Quad q [[stage_in]], constant WallUniforms &u [[buffer(0)]],
                                  constant uint &plasma [[buffer(1)]],
                                  texture2d<half> substrateMap [[texture(0)]],
                                  texture2d<half> colorMap [[texture(1)]],
                                  texture2d<half> surfaceMap [[texture(2)]]) {
    if (any(q.uv < 0) || any(q.uv >= 1)) { discard_fragment(); }
    // Surface coefficients describe covered paint. Filter them with coverage so an
    // empty neighbor cannot dilute the UV mask and expose a daytime outline at fractional zoom.
    uint2 lastTexel(colorMap.get_width() - 1, colorMap.get_height() - 1);
    float2 texel = clamp(q.local * float2(lastTexel + 1) - 0.5, float2(0), float2(lastTexel));
    uint2 base = uint2(texel);
    float2 f = fract(texel);
    float4 color = 0, weightedSurface = 0;
    for (uint y = 0; y < 2; ++y) {
        for (uint x = 0; x < 2; ++x) {
            uint2 p = min(base + uint2(x, y), lastTexel);
            float weight = (x ? f.x : 1 - f.x) * (y ? f.y : 1 - f.y);
            float4 pigment = float4(colorMap.read(p)) * weight;
            color += pigment;
            weightedSurface += float4(surfaceMap.read(p)) * pigment.a;
        }
    }
    if (color.a <= 0) { discard_fragment(); }
    float4 surface = weightedSurface / color.a;
    float alpha = color.a * mix(1.0, u.mix.z, float(surface.a)) * u.mix.w;
    float3 ink = float3(color.rgb) / float(color.a);

    int2 pixel = int2(q.position.xy);
    int2 last = int2(substrateMap.get_width(), substrateMap.get_height()) - 1;
    half4 wall = substrateMap.read(uint2(pixel));
    float meanY = 0;
    for (int y = -1; y <= 1; ++y) {
        for (int x = -1; x <= 1; ++x) {
            meanY += float(dot(substrateMap.read(uint2(clamp(pixel + int2(x, y), int2(0), last))).rgb, luma));
        }
    }
    float grain = clamp((dot(wall.rgb, luma) + 0.05) / (meanY / 9 + 0.05), 0.6, 1.4);
    float dx = substrateMap.read(uint2(min(pixel + int2(1, 0), last))).a - wall.a;
    float dy = substrateMap.read(uint2(min(pixel + int2(0, 1), last))).a - wall.a;
    float3 normal = normalize(float3(-dx * 2, dy * 2, 1));
    float3 light = normalize(float3(-0.28, 0.38, 1));
    float3 view = normalize(u.eyeAndKelvin.xyz);
    float glint = pow(saturate(dot(normal, normalize(view + light))), 32.0);
    float fresnel = pow(1 - saturate(dot(normal, view)), 5.0);
    float spec = (0.65 * surface.g + 0.35 * surface.r) * glint;
    float warmth = clamp((6500 - u.eyeAndKelvin.w) / 5000, -1.0, 1.0);
    float3 illuminant = float3(1 + 0.13 * warmth, 1, 1 - 0.16 * warmth);
    float3 lit = ink * grain * u.mix.x + spec + surface.g * fresnel * 0.12;
    float pulse = plasma != 0 && u.mode.w == 0 ?
        0.875 + 0.125 * cos(2 * M_PI_F * float(u.mode.z % 2000) / 2000) : 1;
    float3 emitted = ink * alpha * surface.b * u.mix.y * pulse;
    return { half4(half3(lit * illuminant * alpha), half(alpha)), half4(half3(emitted), half(alpha)) };
}

// Normalized nine-tap Gaussian, radius 4, sigma 2. Each pass samples the composed
// emission so an opaque upper coat blocks both the source and the resulting halo.
half3 gaussian(texture2d<half> source, int2 p, int2 axis) {
    constexpr float weights[] = {0.20416369, 0.18017382, 0.12383154, 0.06628225, 0.02763055};
    int2 last = int2(source.get_width(), source.get_height()) - 1;
    float3 sum = float3(source.read(uint2(p)).rgb) * weights[0];
    for (int i = 1; i <= 4; ++i) {
        float3 a = float3(source.read(uint2(clamp(p - axis * i, int2(0), last))).rgb);
        float3 b = float3(source.read(uint2(clamp(p + axis * i, int2(0), last))).rgb);
        sum += (a + b) * weights[i];
    }
    return half3(sum);
}

fragment half4 horizontalHalo(Quad q [[stage_in]], texture2d<half> emission [[texture(0)]]) {
    return half4(gaussian(emission, int2(q.position.xy), int2(1, 0)), 0);
}

fragment half4 wallComposite(Quad q [[stage_in]], constant WallUniforms &u [[buffer(0)]],
                             texture2d<half> wall [[texture(0)]], texture2d<half> paint [[texture(1)]],
                             texture2d<half> emission [[texture(2)]], texture2d<half> blur [[texture(3)]]) {
    uint2 p = uint2(q.position.xy);
    half4 coat = paint.read(p);
    half3 halo = u.mix.y > 0 ? 0.35h * gaussian(blur, int2(p), int2(0, 1)) : half3(0);
    half3 light = coat.rgb + emission.read(p).rgb + halo;
    // RealityKit composites straight-alpha texels over its live camera and then
    // applies person occlusion. Bare pixels outside the halo stay transparent.
    half alpha = u.mode.y == 0 ? 1 : saturate(coat.a + 2 * max3(halo.r, halo.g, halo.b));
    if (alpha == 0) { return half4(0); }
    return half4((light + wall.read(p).rgb * (alpha - coat.a)) / alpha, alpha);
}
