// DYNAMIC: "PIXELFOGTYPE"		"0..1"

// STATIC: "CONVERT_TO_SRGB"	"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..0"	[= 0] [XBOX]

// Port of decalbasetimeslightmapalphablendselfillum2_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/decalbasetimeslightmapalphablendselfillum2_ps2x.fxc.
// Drawn with lightmappedgeneric_vs20 (all static combos 0, FASTPATH 0, LIGHTING_PREVIEW 0), which
// writes TEXCOORD0 baseTexCoord and TEXCOORD4 worldPos_projPosZ, in the second pass of
// DecalBaseTimesLightmapAlphaBlendSelfIllum_dx9.cpp.
// CONVERT_TO_SRGB 1 stops at the #error in common_ps_fxc.metal (no gamma table sampler).

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; kept as the other files have it.
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif
// common_ps_fxc.metal holds shader_constant_register_map.h too. That header's include of
// common_vertexlitgeneric_dx9.h is not needed here: nothing in this program uses it.
#include "common_ps_fxc.metal"

// sampler BaseTextureSampler	: register( s0 );

#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])

// HLSL float2 fields are the .xy of a float4 here (rule 6).
struct PS_INPUT
{
	float4 fragCoord [[position]];
	float4 vTexCoord0 [[user(TEXCOORD0)]];				// float2
	float4 worldPos_projPosZ [[user(TEXCOORD4)]];		// Necessary for pixel fog
};
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	HALF4 result = tex2D( SAMPLER_2D( s, BaseTextureSampler ), i.vTexCoord0.xy );

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );
	return FinalOutput( result, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, c );
}
