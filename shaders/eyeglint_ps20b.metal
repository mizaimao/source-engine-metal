// Port of eyeglint_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/eyeglint_ps2x.fxc.
//
// Run procedural glint generation inner loop in pixel shader (ps_2_0)
//
// The HLSL has no combos, includes no header and reads no SHADER_MODEL_* macro;
// source_common.metal is included only for SourceConstants and the MSL standard library.
#include "source_common.metal"

struct PS_INPUT
{
	float4 fragCoord	[[position]];
	float4 tc			[[user(TEXCOORD0)]];	// float2	Interpolated coordinate of current texel
	float4 glintCenter	[[user(TEXCOORD1)]];	// float2	Uniform value containing center of glint
	float4 glintColor	[[user(TEXCOORD2)]];	// float3	Uniform value of color of glint
};
struct PS_SAMPLERS {
};

static float GlintGaussSpotCoefficient( float2 d )
{
	return saturate( exp( -25.0f * dot(d, d) ) );
}

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	float2 uv = i.tc.xy - i.glintCenter.xy;	// This texel relative to glint center

	float intensity =	GlintGaussSpotCoefficient( uv + float2(-0.25f, -0.25f) ) +
						GlintGaussSpotCoefficient( uv + float2( 0.25f, -0.25f) ) +
					5 * GlintGaussSpotCoefficient( uv ) +
						GlintGaussSpotCoefficient( uv + float2(-0.25f,  0.25f) ) +
						GlintGaussSpotCoefficient( uv + float2( 0.25f,  0.25f) );

	intensity *= 4.0f/9.0f;

	return float4( intensity * i.glintColor.xyz, 1.0f );
}
