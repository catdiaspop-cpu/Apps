#include <metal_stdlib>
using namespace metal;

struct CityVertexIn {
    float3 position [[attribute(0)]];
    float3 normal [[attribute(1)]];
};

struct CityInstance {
    float4 positionHeight;
    float4 colorWidth;
};

struct FrameUniforms {
    float4x4 viewProjection;
    float4 cameraAndTime;
};

struct CityVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    float3 normal;
    float3 color;
    float isGround;
};

vertex CityVertexOut cityVertex(CityVertexIn in [[stage_in]],
                                constant CityInstance *instances [[buffer(1)]],
                                constant FrameUniforms &frame [[buffer(2)]],
                                uint instanceID [[instance_id]]) {
    CityInstance instance = instances[instanceID];
    float width = instance.colorWidth.w;
    float3 world = float3(instance.positionHeight.x + in.position.x * width,
                          instance.positionHeight.y + in.position.y * instance.positionHeight.w,
                          instance.positionHeight.z + in.position.z * width);

    CityVertexOut out;
    out.position = frame.viewProjection * float4(world, 1.0);
    out.worldPosition = world;
    out.normal = in.normal;
    out.color = instance.colorWidth.xyz;
    out.isGround = width > 100.0 ? 1.0 : 0.0;
    return out;
}

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

fragment float4 cityFragment(CityVertexOut in [[stage_in]],
                             constant FrameUniforms &frame [[buffer(2)]]) {
    float3 n = normalize(in.normal);
    float3 color;
    float emission = 0.0;

    if (in.isGround > 0.5) {
        float2 p = in.worldPosition.xz;
        float2 blocks = abs(fract(p / 4.1 + 0.5) - 0.5);
        float avenue = min(blocks.x, blocks.y);
        float lane = 1.0 - smoothstep(0.475, 0.493, avenue);
        float dash = step(0.76, fract((p.x + p.y) * 0.22));
        float marks = lane * dash * smoothstep(0.481, 0.49, avenue);
        color = float3(0.035, 0.061, 0.078) + marks * float3(0.13, 0.29, 0.28);
    } else {
        float key = max(dot(n, normalize(float3(-0.4, 0.82, 0.35))), 0.0);
        color = in.color * (0.28 + key * 0.7);

        // Procedural facade windows: no texture fetches and no per-building materials.
        if (abs(n.y) < 0.5) {
            float facadeU = abs(n.x) > abs(n.z) ? in.worldPosition.z : in.worldPosition.x;
            float2 uv = float2(facadeU * 0.88, in.worldPosition.y * 0.78);
            float2 cell = floor(uv);
            float2 tile = fract(uv);
            float frameMask = step(0.13, tile.x) * step(tile.x, 0.83) * step(0.14, tile.y) * step(tile.y, 0.84);
            float lit = step(0.51, hash21(cell + in.color.xy * 17.0));
            emission = frameMask * lit;
            color = mix(color, float3(0.12, 0.29, 0.34), frameMask * 0.28);
            color += emission * float3(1.05, 0.62, 0.24);
        }

        float roof = smoothstep(0.92, 0.99, n.y);
        color += roof * float3(0.08, 0.19, 0.23);
    }

    float3 lightDir = normalize(float3(-0.4, 0.82, 0.35));
    float rim = pow(1.0 - max(dot(n, normalize(frame.cameraAndTime.xyz - in.worldPosition)), 0.0), 3.0);
    color += rim * float3(0.025, 0.12, 0.15);

    float distanceToCamera = distance(frame.cameraAndTime.xyz, in.worldPosition);
    float fog = smoothstep(85.0, 210.0, distanceToCamera);
    float3 fogColor = float3(0.025, 0.045, 0.09);
    color = mix(color, fogColor, fog);
    return float4(color, 1.0);
}
