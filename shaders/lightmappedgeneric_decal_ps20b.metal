// DYNAMIC: "PIXELFOGTYPE"		"0..1"

// STATIC: "CONVERT_TO_SRGB"	"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"	"0..0"	[= 0] [XBOX]

// Port of lightmappedgeneric_decal_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/lightmappedgeneric_decal_ps2x.fxc.
// Drawn with lightmappedgeneric_decal_vs20, in the first pass of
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
// sampler LightMap0Sampler	: register( s1 );
// sampler LightMap1Sampler	: register( s2 );
// sampler LightMap2Sampler	: register( s3 );

#define g_LightMap0Color		(c.pc[0])
#define g_LightMap1Color		(c.pc[1])
#define g_LightMap2Color		(c.pc[2])
#define g_ModulationColor		(c.pc[3])

#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])


// HLSL float2 fields are the .xy of a float4 here (rule 6). The HLSL's vProjPos : POSITION is
// never read; fragCoord takes its place.
struct PS_INPUT
{
	float4 fragCoord [[position]];
	float4 vTexCoord0 [[user(TEXCOORD0)]];		// float2
	float4 vTexCoord1 [[user(TEXCOORD1)]];		// float2
	float4 vTexCoord2 [[user(TEXCOORD2)]];		// float2
	float4 vTexCoord3 [[user(TEXCOORD3)]];		// float2
	float4 worldPos_projPosZ [[user(TEXCOORD4)]];		// Necessary for pixel fog

	float4 vColor [[user(COLOR0)]];
};
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
	SOURCE_SAMPLER_2D( LightMap0Sampler, 1 );
	SOURCE_SAMPLER_2D( LightMap1Sampler, 2 );
	SOURCE_SAMPLER_2D( LightMap2Sampler, 3 );
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	float4 resultColor;

	// output = lightmapColor[0] * ( ( N dot basis[0] )^2 ) +
	//	       lightmapColor[1] * ( ( N dot basis[1] )^2 ) +
	//	       lightmapColor[2] * ( ( N dot basis[2] )^2 ) +
	resultColor = tex2D( SAMPLER_2D( s, LightMap0Sampler ), i.vTexCoord1.xy ) * g_LightMap0Color;
	resultColor = (tex2D( SAMPLER_2D( s, LightMap1Sampler ), i.vTexCoord2.xy ) * g_LightMap1Color) + resultColor;
	resultColor = (tex2D( SAMPLER_2D( s, LightMap2Sampler ), i.vTexCoord3.xy ) * g_LightMap2Color) + resultColor;

	// Modulate by decal texture
	float4 decalColor = tex2D( SAMPLER_2D( s, BaseTextureSampler ), i.vTexCoord0.xy );
	resultColor.rgb = resultColor.rgb * decalColor.rgb;	// HLSL: resultColor * decalColor (truncated)
	resultColor.a = decalColor.a;

	// Modulate by constant color
	resultColor = resultColor * g_ModulationColor;

	// Modulate by per-vertex factor
	resultColor = resultColor * i.vColor;

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );
	return FinalOutput( resultColor, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, c );
}
