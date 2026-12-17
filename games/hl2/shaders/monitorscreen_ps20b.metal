// Port of monitorscreen_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/monitorscreen_ps2x.fxc.
// STATIC: "CONVERT_TO_SRGB"			"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"			"0..0"	[= 0] [XBOX]
// STATIC: "TEXTURE2"					"0..1"
// DYNAMIC: "PIXELFOGTYPE"				"0..1"
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0"	[ps20b] [XBOX]

// CONVERT_TO_SRGB 1 stops at the #error in common_ps_fxc.metal (no gamma table sampler).

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#if defined( SHADER_MODEL_PS_2_0 )
#	define WRITE_DEPTH_TO_DESTALPHA 0
#endif

// common_ps_fxc.metal holds shader_constant_register_map.h too.
#include "common_ps_fxc.metal"

#define g_Contrast				(c.pc[1])
#define g_Saturation			(c.pc[2])
#define g_Tint					(c.pc[3])
#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])

#define g_Grey float4( 0.33333f, 0.33333f, 0.33333f, 0.33333f )

struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
	SOURCE_SAMPLER_2D( SecondaryTextureSampler, 1 );
};

// HLSL float2 fields are the .xy of a float4 here (rule 6).
struct PS_INPUT
{
	float4 fragCoord			[[position]];
	float4 vTexCoord0			[[user(TEXCOORD0)]];	// float2
	float4 vTexCoord1			[[user(TEXCOORD1)]];	// float2

	float4 vColor				[[user(COLOR0)]];

	float4 worldPos_projPosZ	[[user(TEXCOORD7)]];
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	float4 resultColor = tex2D( SAMPLER_2D(s, BaseTextureSampler), i.vTexCoord0.xy ) * i.vColor; // base texture modulated with vertex color

#if (TEXTURE2 == 1)
	resultColor = tex2D( SAMPLER_2D(s, SecondaryTextureSampler), i.vTexCoord1.xy ) * resultColor; // modulate base color by another texture
#endif

	float3 tempColor = resultColor.rgb * resultColor.rgb;								//base * base
	resultColor.rgb = lerp( resultColor.rgb, tempColor.rgb, g_Contrast.rgb );			// blend between color and color * color
	// HLSL: dot of a float3 and a float4 uses the first three components.
	tempColor = float3( dot( resultColor.rgb, g_Grey.xyz ) );			// color greyscaled
	resultColor.rgb = lerp( tempColor.rgb, resultColor.rgb, g_Saturation.rgb );			// blend between color and greyscale
	resultColor.rgb = resultColor.rgb * g_Tint.rgb;										// tint

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.xyz, i.worldPos_projPosZ.xyz, i.worldPos_projPosZ.w );
	return FinalOutput( resultColor, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_NONE, (WRITE_DEPTH_TO_DESTALPHA != 0), i.worldPos_projPosZ.w, c );
}
