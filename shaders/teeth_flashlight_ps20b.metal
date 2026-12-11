// Port of teeth_flashlight_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// The pixel program of the teeth's flashlight pass (DrawFlashlight in teeth.cpp), paired with
// teeth_flashlight_vs20.

// STATIC: "CONVERT_TO_SRGB"			"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"			"0..1"	[ps30][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"			"0..0"	[= 0] [XBOX]
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..2"	[ps20b] [PC]
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..2"	[ps30]  [PC]
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..0"	[ps20b] [XBOX]

// DYNAMIC: "PIXELFOGTYPE"				"0..1"
// DYNAMIC: "FLASHLIGHTSHADOWS"			"0..1"	[ps20b]
// DYNAMIC: "FLASHLIGHTSHADOWS"			"0..1"	[ps30]

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

// common_flashlight_fxc.metal includes common_ps_fxc.metal, which holds the PSREG_* names of
// shader_constant_register_map.h. That header's include of common_vertexlitgeneric_dx9.h is not
// needed here: nothing in this program uses it.
// CONVERT_TO_SRGB 1 stops with #error in common_ps_fxc.metal (SRGBOutput's gamma table sampler).
#include "common_flashlight_fxc.metal"

#define g_FogParams					(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos					(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])				// float3
#define g_FlashlightPos				(c.pc[PSREG_FLASHLIGHT_POSITION_RIM_BOOST])		// float3
#define g_FlashlightAtten			(c.pc[PSREG_FLASHLIGHT_ATTENUATION])
#define g_FlashlightWorldToTexture	(c.pc + PSREG_FLASHLIGHT_TO_WORLD_TEXTURE)		// float4x4
#define g_ShadowTweaks				(c.pc[PSREG_ENVMAP_TINT__SHADOW_TWEAKS])

// What DrawFlashlight (teeth.cpp) binds: s0 $basetexture, s1 the flashlight's texture, and with
// shadows s2 the shadow depth map (SOURCE_SAMPLER_SHADOW, common_flashlight_fxc.metal) and s3 the
// noise texture (TEXTURE_SHADOW_NOISE_2D). Only the shadow combination reads s2 and s3, so they
// are declared only there; pixelMain copies the samplers into locals of the HLSL names.
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
	SOURCE_SAMPLER_2D( SpotSampler, 1 );
#if FLASHLIGHTSHADOWS && ( defined( SHADER_MODEL_PS_2_B ) || defined( SHADER_MODEL_PS_3_0 ) )
	SOURCE_SAMPLER_SHADOW( FlashlightDepthSampler, 2 );
	SOURCE_SAMPLER_2D( RandomRotationSampler, 3 );
#endif
};

struct PS_INPUT
{
	float4 fragCoord				[[position]];
	float4 baseTexCoord				[[user(TEXCOORD0)]];		// float2, Base texture coordinates
	float4 spotTexCoord				[[user(TEXCOORD1)]];		// Spotlight texture coordinates
	float4 vertAtten				[[user(TEXCOORD2)]];		// float3, Distance/spot attenuation
	float4 projPos					[[user(TEXCOORD3)]];		// Projective space position
	float4 worldPos					[[user(TEXCOORD4)]];		// float3, Necessary for pixel fog
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	Sampler2D BaseTextureSampler = SAMPLER_2D( s, BaseTextureSampler );
	Sampler2D SpotSampler = SAMPLER_2D( s, SpotSampler );
#if FLASHLIGHTSHADOWS && ( defined( SHADER_MODEL_PS_2_B ) || defined( SHADER_MODEL_PS_3_0 ) )
	SamplerShadow FlashlightDepthSampler = SAMPLER_SHADOW( s, FlashlightDepthSampler );
	Sampler2D RandomRotationSampler = SAMPLER_2D( s, RandomRotationSampler );
#endif

#if defined( SHADER_MODEL_PS_2_0 )
		float3 result = tex2Dproj( SpotSampler, i.spotTexCoord.xyzw ).xyz;
#else
		float3 vProjCoords = i.spotTexCoord.xyz / i.spotTexCoord.w;
		// HLSL: tex2D with the float3 vProjCoords (its .xy), and the float4 result truncated to .xyz.
		float3 result = tex2D( SpotSampler, vProjCoords.xy ).xyz;
#endif

	result *= cFlashlightColor.rgb;

#if FLASHLIGHTSHADOWS && ( defined( SHADER_MODEL_PS_2_B ) || defined( SHADER_MODEL_PS_3_0 ) )
	result *= DoFlashlightShadow( FlashlightDepthSampler, RandomRotationSampler, vProjCoords, i.projPos.xy / i.projPos.z, FLASHLIGHTDEPTHFILTERMODE, g_ShadowTweaks, true, c );
#endif
	result *= 0.35f;	// Without this, unshadowed teeth always seem to glow

	result *= i.vertAtten.xyz;										// Distance atten, NdotL and forward vector

	float4 baseSample = tex2D( BaseTextureSampler, i.baseTexCoord.xy );
	result *= baseSample.rgb;									// Multiply by base map and diffuse

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos.z, i.worldPos.z, i.projPos.z );
	return FinalOutput( float4( result, baseSample.a ), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, c );
}
