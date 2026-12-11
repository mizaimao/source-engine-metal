// Port of sky_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/sky_ps2x.fxc.
// HDRFIXME: Make this work with nonHDR
// STATIC: "CONVERT_TO_SRGB"			"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"			"0..0"	[= 0] [XBOX]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0"	[ps20b] [XBOX]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif
#include "common_ps_fxc.metal"

#if defined( SHADER_MODEL_PS_2_0 )
#	define WRITE_DEPTH_TO_DESTALPHA 0
#endif

// sampler BaseTextureSampler	: register( s0 );	(sky_dx9.cpp binds $basetexture, a 2D texture)
#define InputScale			(c.pc[0])		// HALF4

struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
};

struct PS_INPUT
{
	float4 fragCoord [[position]];
	float4 baseTexCoord [[user(TEXCOORD0)]];		// float2
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// The HLSL's global sampler (see PS_SAMPLERS).
	Sampler2D BaseTextureSampler = SAMPLER_2D( s, BaseTextureSampler );

	HALF4 color = tex2D( BaseTextureSampler, i.baseTexCoord.xy );
	color.rgb *= InputScale.rgb;

	// This is never fogged.
	return FinalOutput( color, 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_LINEAR, WRITE_DEPTH_TO_DESTALPHA, 1e20f, c ); //when writing depth to dest alpha, write a value guaranteed to saturate
}
