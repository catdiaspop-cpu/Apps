#include <metal_stdlib>
using namespace metal;

struct TerrainVertexIn {
    float4 positionMaterial [[attribute(0)]];
    float4 normal [[attribute(1)]];
};

struct FrameUniforms {
    float4x4 viewProjection;
    float4 cameraAndTime;
};

struct TerrainVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    float3 normal;
    float material;
};

vertex TerrainVertexOut terrainVertex(TerrainVertexIn in [[stage_in]],
                                      constant FrameUniforms &frame [[buffer(1)]]) {
    TerrainVertexOut out;
    float3 world = in.positionMaterial.xyz;
    out.position = frame.viewProjection * float4(world, 1.0);
    out.worldPosition = world;
    out.normal = in.normal.xyz;
    out.material = in.positionMaterial.w;
    return out;
}

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

fragment float4 terrainFragment(TerrainVertexOut in [[stage_in]],
                                constant FrameUniforms &frame [[buffer(1)]]) {
    float3 n = normalize(in.normal);
    float3 camera = frame.cameraAndTime.xyz;
    float time = frame.cameraAndTime.w;
    float3 color;
    float alpha = 1.0;

    if (in.material > 0.5) {
        float2 p = in.worldPosition.xz;
        float waveA = sin(p.x * 0.19 + time * 0.65) * cos(p.y * 0.16 - time * 0.42);
        float waveB = sin((p.x + p.y) * 0.075 + time * 0.3);
        float glint = smoothstep(0.94, 0.995, sin(p.x * 0.13 + p.y * 0.08 + time * 0.22) * 0.5 + 0.5);
        color = float3(0.018, 0.14, 0.19) + waveA * float3(0.008, 0.035, 0.043);
        color += waveB * float3(0.004, 0.018, 0.025) + glint * float3(0.1, 0.27, 0.29);
        alpha = 0.88;
    } else {
        float h = in.worldPosition.y;
        float slope = 1.0 - clamp(n.y, 0.0, 1.0);
        float2 cell = floor(in.worldPosition.xz * 0.72);
        float grain = hash21(cell) - 0.5;

        float3 lowland = float3(0.19, 0.34, 0.24);
        float3 meadow = float3(0.31, 0.48, 0.29);
        float3 highland = float3(0.38, 0.39, 0.29);
        float3 stone = float3(0.43, 0.45, 0.47);
        float3 snow = float3(0.82, 0.88, 0.91);
        color = mix(lowland, meadow, smoothstep(-4.0, 3.0, h));
        color = mix(color, highland, smoothstep(7.0, 15.0, h) * 0.78);
        float exposedRock = max(smoothstep(0.18, 0.72, slope), smoothstep(11.0, 19.0, h));
        color = mix(color, stone, exposedRock * 0.92);
        color = mix(color, snow, smoothstep(19.0, 28.0, h));

        // Quantized contour bands echo the stepped heightfield without a texture map.
        float contourPhase = fract((h + grain * 0.12) * 0.42);
        float contour = 1.0 - smoothstep(0.025, 0.075, min(contourPhase, 1.0 - contourPhase));
        color *= 1.0 - contour * 0.075;
        color *= 0.93 + hash21(cell + 7.3) * 0.14;

        float3 sunDirection = normalize(float3(-0.42, 0.83, 0.34));
        float diffuse = max(dot(n, sunDirection), 0.0);
        float ambient = 0.34 + 0.16 * clamp(n.y, 0.0, 1.0);
        float rim = pow(1.0 - max(dot(n, normalize(camera - in.worldPosition)), 0.0), 3.0);
        color *= ambient + diffuse * 0.72;
        color += rim * float3(0.04, 0.11, 0.14);
        color += max(0.0, grain) * float3(0.035, 0.04, 0.03);
    }

    float distanceToCamera = distance(camera, in.worldPosition);
    float fog = smoothstep(125.0, 285.0, distanceToCamera);
    float3 horizon = float3(0.075, 0.12, 0.2);
    color = mix(color, horizon, fog);
    return float4(color, alpha);
}
