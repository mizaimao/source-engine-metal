#define SHADER_MODEL_PS_2_B 1
#include "common_ps_fxc.metal"

struct PS_INPUT {
    float4 fragCoord [[position]];
    float4 uv [[user(TEXCOORD0)]];
};
struct PS_SAMPLERS {
    SOURCE_SAMPLER_2D(Bloom, 0);
    SOURCE_SAMPLER_2D(Scene, 1);
};
static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c) {
    float4 scene = s.Scene.read(uint2(i.fragCoord.xy));
    float3 bloom = tex2D(SAMPLER_2D(s, Bloom), i.uv.xy).rgb;
    return float4(saturate(scene.rgb + saturate(bloom)), c.pb ? 1.0f : scene.a);
}
