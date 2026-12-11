// Port of bloomadd_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// (no STATIC or DYNAMIC combos)
#define CONVERT_TO_SRGB 0

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif
#include "common_ps_fxc.metal"

// sampler TexSampler	: register( s0 );

struct PS_INPUT {
    float4 fragCoord [[position]];
    float4 baseTexCoord [[user(TEXCOORD0)]];			// HALF2 Base texture coordinate

    // (_X360 only: ZeroTexCoord TEXCOORD1, bloomTexCoord TEXCOORD2)
};
struct PS_SAMPLERS {
    SOURCE_SAMPLER_2D(TexSampler, 0);
};

static float4 pixelMain(PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c) {
	float4 result = tex2D( SAMPLER_2D(s, TexSampler), i.baseTexCoord.xy );
	result.a = 1.0f;
	return result; //FinalOutput( result, 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE );
}
