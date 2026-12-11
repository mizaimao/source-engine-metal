// Port of eyes_ps2x.fxc for the ps20b label. Rules: PORTING.md.

// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0"	[ps20b] [XBOX]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"  "0..1"	[ps30]
// DYNAMIC: "PIXELFOGTYPE"				"0..1"

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

// common_ps_fxc.metal holds shader_constant_register_map.h too. That header's include of
// common_vertexlitgeneric_dx9.h is not needed here: nothing in this program uses it.
#include "common_ps_fxc.metal"

// sampler BaseTextureSampler	: register( s0 );
// sampler IrisSampler			: register( s1 );
// sampler GlintSampler			: register( s2 );
#define cEyeScalars				(c.pc[0])	// { Dilation, ambient, x, x }

#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])

// All three stages are 2D textures the material loads with LoadTexture ($basetexture, $iris,
// $glint; eyes_dx8_dx9_helper.cpp).
struct PS_SAMPLERS {
	SOURCE_SAMPLER_2D(BaseTextureSampler, 0);
	SOURCE_SAMPLER_2D(IrisSampler, 1);
	SOURCE_SAMPLER_2D(GlintSampler, 2);
};

struct PS_INPUT
{
	float4 fragCoord				[[position]];
	float4 baseTexCoord				[[user(TEXCOORD0)]];	// float2
	float4 irisTexCoord				[[user(TEXCOORD1)]];	// float2
	float4 glintTexCoord			[[user(TEXCOORD2)]];	// float2
	float4 vertAtten				[[user(TEXCOORD3)]];	// float3

	float4 worldPos_projPosZ		[[user(TEXCOORD7)]];		// Necessary for pixel fog
};

#define fDilationFactor	cEyeScalars.x
#define fGlintDamping	cEyeScalars.y

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	float4 baseSample  = tex2D( SAMPLER_2D(s, BaseTextureSampler), i.baseTexCoord.xy  );
	float4 glintSample = tex2D( SAMPLER_2D(s, GlintSampler),       i.glintTexCoord.xy );
/*
	// Dilate the pupil/iris texture (1 is max dilation, 0 is none)
	float2 biasedCoords = i.irisTexCoord * 2.0f - 1.0f;								// -1 to +1 range
	float fDilatability = saturate(0.8f - sqrt(dot(biasedCoords, biasedCoords) ));	// 1 in the center, fading out to 0 at 0.8 from center, since irises are inset into maps
	float2 scaledCoords = biasedCoords * (1 + fDilatability);						// Maximal dilation

	// Blend undilated and maximally dilated based upon dilation factor
	float2 dilatedCoords = lerp( scaledCoords, biasedCoords, 1.0f-saturate(cDilationFactor.x));
	dilatedCoords = dilatedCoords * 0.5f + 0.5f;									// Back to 0..1 range
*/

	float4 irisSample = tex2D( SAMPLER_2D(s, IrisSampler), i.irisTexCoord.xy );		// Sample the iris map using dilated coordinates

	float4 result;
	result.rgb = lerp( baseSample.rgb, irisSample.rgb, irisSample.a );
	result.rgb *= i.vertAtten.xyz;
	result.rgb += glintSample.rgb * fGlintDamping;
	result.a = baseSample.a;

	bool bWriteDepthToAlpha = false;

	// ps_2_b and beyond
#if !(defined(SHADER_MODEL_PS_1_1) || defined(SHADER_MODEL_PS_1_4) || defined(SHADER_MODEL_PS_2_0))
	bWriteDepthToAlpha = WRITE_DEPTH_TO_DESTALPHA != 0;
#endif

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );
	return FinalOutput( result, fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, bWriteDepthToAlpha, i.worldPos_projPosZ.w, c );
}
