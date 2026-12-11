// Port of eyes_flashlight_ps2x.fxc, which includes eyes_flashlight_inc.fxc, for the ps20b label.
// Rules: PORTING.md. The pixel program of the flashlight pass on eyes (DrawFlashlight in
// eyes_dx8_dx9_helper.cpp), paired with eyes_flashlight_vs20.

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

// eyes_flashlight_inc.fxc from here on.

// HLSL: #include "shader_constant_register_map.h", whose PSREG_* names are in
// common_ps_fxc.metal. That header's include of common_vertexlitgeneric_dx9.h is not needed
// here: nothing in this program uses it.
#include "common_flashlight_fxc.metal"


#define g_vShadowTweaks			(c.pc[PSREG_ENVMAP_TINT__SHADOW_TWEAKS])

// What DrawFlashlight (eyes_dx8_dx9_helper.cpp) binds: s0 the flashlight's texture, s1
// $basetexture, s2 the normalizing cube map (not sampled), s3 $iris, and with shadows s4 the
// shadow depth map (SOURCE_SAMPLER_SHADOW, common_flashlight_fxc.metal) and s5 the noise texture
// (TEXTURE_SHADOW_NOISE_2D).
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( SpotSampler, 0 );
	SOURCE_SAMPLER_2D( BaseTextureSampler, 1 );
	SOURCE_SAMPLER_2D( IrisSampler, 3 );

#if FLASHLIGHTSHADOWS && (!SHADER_MODEL_PS_1_1) && (!SHADER_MODEL_PS_1_4) && (!SHADER_MODEL_PS_2_0)
	SOURCE_SAMPLER_SHADOW( FlashlightDepthSampler, 4 );
	SOURCE_SAMPLER_2D( RandomRotationSampler, 5 );
#endif
};

#if defined( SHADER_MODEL_PS_1_1 ) || defined ( SHADER_MODEL_PS_1_4 )

#else
#define g_FogParams				(c.pc[PSREG_FOG_PARAMS])
#define g_EyePos_SpecExponent	(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])
#endif

// HLSL float2 and float3 fields are the .xy and .xyz of a float4 here (rule 6).
struct PS_INPUT
{
	float4 fragCoord			[[position]];
	float4 spotTexCoord			[[user(TEXCOORD0)]];
	float4 baseTexCoord			[[user(TEXCOORD1)]];	// float2
	float4 irisTexCoord			[[user(TEXCOORD3)]];	// float2
#if defined( SHADER_MODEL_PS_1_1 ) || defined ( SHADER_MODEL_PS_1_4 )
	float4 vertAtten			[[user(COLOR0)]];		// float3
#else
	float4 vertAtten			[[user(TEXCOORD4)]];	// float3
	float4 worldPos				[[user(TEXCOORD5)]];	// float3
	float4 projPos				[[user(TEXCOORD7)]];	// float3
#endif
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
#if defined(SHADER_MODEL_PS_2_0)
	// HLSL: the float4 product truncated to float3.
	float3 spotColor = ( tex2Dproj( SAMPLER_2D(s, SpotSampler), i.spotTexCoord.xyzw ) * cFlashlightColor ).xyz;
#elif ( defined(SHADER_MODEL_PS_2_B) || defined(SHADER_MODEL_PS_3_0) )
	float3 vProjCoords = i.spotTexCoord.xyz / i.spotTexCoord.w;
	// HLSL: tex2D with the float3 vProjCoords (its .xy), and the float4 product truncated to float3.
	float3 spotColor = ( tex2D( SAMPLER_2D(s, SpotSampler), vProjCoords.xy ) * cFlashlightColor ).xyz;
#else
	// HLSL: tex2D with the float4 spotTexCoord (its .xy), and the float4 result truncated to float3.
	float3 spotColor = tex2D( SAMPLER_2D(s, SpotSampler), i.spotTexCoord.xy ).xyz;
#endif

	float4 baseSample = tex2D( SAMPLER_2D(s, BaseTextureSampler), i.baseTexCoord.xy );
	float4 irisSample = tex2D( SAMPLER_2D(s, IrisSampler), i.irisTexCoord.xy );

	float3 outcolor = float3(1,1,1);

#if !defined( SHADER_MODEL_PS_1_1 ) && !defined( SHADER_MODEL_PS_1_4 )
	if( i.spotTexCoord.w <= 0.0f )
	{
		outcolor = float3(0,0,0);
	}
#endif

	// Composite the iris and sclera together
#if defined( SHADER_MODEL_PS_1_1 ) || defined ( SHADER_MODEL_PS_1_4 )
	float3 albedo = lerp( baseSample.xyz, irisSample.xyz, irisSample.a );
#else
	float3 albedo = lerp( baseSample.xyz, irisSample.xyz * 0.5f, irisSample.a );	// dim down the iris in HDR
#endif

	// Do shadow depth mapping...
#if FLASHLIGHTSHADOWS && ( defined(SHADER_MODEL_PS_2_B) || defined(SHADER_MODEL_PS_3_0) )
	float flShadow = DoFlashlightShadow( SAMPLER_SHADOW(s, FlashlightDepthSampler), SAMPLER_2D(s, RandomRotationSampler), vProjCoords, i.projPos.xy / i.projPos.z, FLASHLIGHTDEPTHFILTERMODE, g_vShadowTweaks, true, c );
	float flAttenuated = lerp( flShadow, 1.0f, g_vShadowTweaks.y );								// Blend between fully attenuated and not attenuated
	flShadow = lerp( flAttenuated, flShadow, dot(i.vertAtten.xyz, float3(0.30f, 0.59f, 0.11f) ) );	// Blend between shadow and above, according to light attenuation
	outcolor *= flShadow * spotColor * albedo;
#else
	outcolor *= spotColor * albedo;
#endif

	// NOTE!!  This has to be last to avoid loss of range.
	outcolor *= i.vertAtten.xyz;
#if defined( SHADER_MODEL_PS_1_1 ) || defined ( SHADER_MODEL_PS_1_4 )
	return float4( outcolor, baseSample.a );
#else
	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.z, i.worldPos.z, i.projPos.z );
	return FinalOutput( float4( outcolor, 1.0f ), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, c );
#endif

}
