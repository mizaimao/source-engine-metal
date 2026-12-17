// Port of windowimposter_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/windowimposter_ps2x.fxc.
//====== Copyright (c) 1996-2004, Valve Corporation, All rights reserved. =======
//
// Purpose:
//
//=============================================================================

// DYNAMIC: "PIXELFOGTYPE"		"0..1"

// STATIC: "CONVERT_TO_SRGB"	"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..0"	[= 0] [XBOX]

// CONVERT_TO_SRGB 1 stops at the #error in common_ps_fxc.metal (no gamma table sampler).

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

// common_ps_fxc.metal holds shader_constant_register_map.h too. That header's include of
// common_vertexlitgeneric_dx9.h is not needed here: nothing in this program uses it.
#include "common_ps_fxc.metal"

// sampler EnvmapSampler		: register( s0 );	(windowimposter_dx90.cpp binds $envmap, a cube map)

#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])

struct PS_SAMPLERS
{
	SOURCE_SAMPLER_CUBE( EnvmapSampler, 0 );
};

// HLSL float3 fields are the .xyz of a float4 here (rule 6).
struct PS_INPUT
{
	float4 fragCoord			[[position]];
	float4 eyeToVertVector		[[user(TEXCOORD0)]];	// float3
	float4 vertexColor			[[user(COLOR0)]];		// HLSL: COLOR

	float4 worldPos_projPosZ	[[user(TEXCOORD7)]];	// Necessary for pixel fog
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// The HLSL's global sampler (see PS_SAMPLERS).
	SamplerCube EnvmapSampler = SAMPLER_CUBE( s, EnvmapSampler );

	HALF4 color;
	// HLSL assigns the float4 product to .xyz, which drops its alpha.
	color.xyz = ( ENV_MAP_SCALE * texCUBE( EnvmapSampler, i.eyeToVertVector.xyz ) ).xyz;
	color.a = 1.0f;
	color *= i.vertexColor;

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.xyz, i.worldPos_projPosZ.xyz, i.worldPos_projPosZ.w );
	return FinalOutput( color, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, c );
}
