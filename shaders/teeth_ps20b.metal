// Port of teeth_ps2x.fxc for the ps20b label. Rules: PORTING.md.

// STATIC: "CONVERT_TO_SRGB"				"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"				"0..1"	[ps30][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"				"0..0"	[= 0] [XBOX]

// DYNAMIC: "PIXELFOGTYPE"					"0..1"
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"		"0..1"	[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"		"0..0"	[ps20b] [XBOX]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"		"0..1"	[ps30]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#if defined( SHADER_MODEL_PS_2_0 )
#	define WRITE_DEPTH_TO_DESTALPHA 0
#endif

// common_ps_fxc.metal holds shader_constant_register_map.h too. That header's include of
// common_vertexlitgeneric_dx9.h is not needed here: nothing in this program uses it.
// CONVERT_TO_SRGB 1 stops with #error in common_ps_fxc.metal (SRGBOutput's gamma table sampler).
#include "common_ps_fxc.metal"

// sampler BaseTextureSampler	: register( s0 );

#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])

// $basetexture, a 2D texture (teeth.cpp). teeth.cpp also binds the signed normalization cube map
// at stage 2, which this program does not sample.
struct PS_SAMPLERS {
	SOURCE_SAMPLER_2D(BaseTextureSampler, 0);
};

struct PS_INPUT
{
	float4 fragCoord				[[position]];
	float4 baseTexCoord				[[user(TEXCOORD0)]];	// float2
	float4 vertAtten				[[user(TEXCOORD1)]];	// float3

	float4 worldPos_projPosZ		[[user(TEXCOORD7)]];		// Necessary for pixel fog
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	float4 baseSample = tex2D( SAMPLER_2D(s, BaseTextureSampler), i.baseTexCoord.xy );

	float4 result;
	result.xyz = baseSample.xyz * i.vertAtten.xyz;
	result.a = baseSample.a;


	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );
	return FinalOutput( result, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, (WRITE_DEPTH_TO_DESTALPHA != 0), i.worldPos_projPosZ.w, c );
}
