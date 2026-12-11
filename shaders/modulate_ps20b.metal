// Port of modulate_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/modulate_ps2x.fxc.
// Drawn with unlitgeneric_vs20 (modulate_dx9.cpp: TEXCOORD0 vTexCoord0, COLOR0 vColor, TEXCOORD7
// worldPos_projPosZ).
// DYNAMIC: "PIXELFOGTYPE"				"0..1"
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1" [ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0" [ps20b] [XBOX]

// STATIC: "CONVERT_TO_SRGB"			"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"			"0..0"	[= 0] [XBOX]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#if defined( SHADER_MODEL_PS_2_0 )
#	define WRITE_DEPTH_TO_DESTALPHA 0
#endif

// common_ps_fxc.metal holds shader_constant_register_map.h too. That header's include of
// common_vertexlitgeneric_dx9.h is not needed here: nothing in this program uses it.
#include "common_ps_fxc.metal"

// sampler BaseTextureSampler	: register( s0 );
struct PS_SAMPLERS {
	SOURCE_SAMPLER_2D(BaseTextureSampler, 0);
};

#define g_WhiteGrayMix			(c.pc[0])
#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])

struct PS_INPUT
{
	float4 fragCoord			[[position]];
	float4 vTexCoord0			[[user(TEXCOORD0)]];	// float2
	float4 vColor				[[user(COLOR0)]];

	float4 worldPos_projPosZ	[[user(TEXCOORD7)]];	// Necessary for pixel fog
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	float4 textureColor = tex2D( SAMPLER_2D(s, BaseTextureSampler), i.vTexCoord0.xy );

	float4 resultColor = saturate( textureColor * i.vColor );
	resultColor.rgb = lerp( g_WhiteGrayMix.rgb, resultColor.rgb, resultColor.a );

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );
	return FinalOutput( resultColor, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_NONE, (WRITE_DEPTH_TO_DESTALPHA != 0), i.worldPos_projPosZ.w, c );
}
