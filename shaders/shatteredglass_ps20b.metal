// STATIC: "CONVERT_TO_SRGB"		"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"		"0..0"	[= 0] [XBOX]
// STATIC: "CUBEMAP"				"0..1"
// STATIC: "VERTEXCOLOR"			"0..1"
// STATIC: "ENVMAPMASK"				"0..1"
// STATIC: "BASEALPHAENVMAPMASK"	"0..1"
// STATIC: "HDRTYPE"				"0..2"

// DYNAMIC: "HDRENABLED" "0..1"
// DYNAMIC: "PIXELFOGTYPE" "0..1"

// Port of ShatteredGlass_ps2x.fxc for the ps20b label (shatteredglass_ps20b). Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/ShatteredGlass_ps2x.fxc.

// HDRFIXME: Need to make this work.

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#define USE_32BIT_LIGHTMAPS_ON_360 //uncomment to use 32bit lightmaps, be sure to keep this in sync with the same #define in materialsystem/cmatlightmaps.cpp

#include "common_ps_fxc.metal"
#include "common_lightmappedgeneric_fxc.metal"

#define g_EnvmapTint					(c.pc[0])		// HALF4
#define g_DiffuseModulation				(c.pc[1].xyz)	// HALF3
#define g_EnvmapContrast				(c.pc[2].xyz)	// HALF3
#define g_EnvmapSaturation				(c.pc[3].xyz)	// HALF3
#define g_FresnelReflection				(c.pc[4])		// HALF4
#define g_EyePos						(c.pc[5].xyz)	// HALF3
#define g_OverbrightFactor				(c.pc[6].xyz)	// HALF3

#define g_FogParams						(c.pc[12])		// HALF4

// CENTROID: TEXCOORD2

// shatteredglass.cpp binds $basetexture (s0), the lightmap (s1), the $envmap cube map (s2), $detail
// (s3), $envmapmask (s5) and the signed normalization cube map (s6).
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
	SOURCE_SAMPLER_2D( LightmapSampler, 1 );
	SOURCE_SAMPLER_CUBE( EnvmapSampler, 2 );
	SOURCE_SAMPLER_2D( DetailSampler, 3 );
	SOURCE_SAMPLER_2D( EnvmapMaskSampler, 5 );

	SOURCE_SAMPLER_CUBE( NormalizeSampler, 6 );
};

// HLSL HALF2 and HALF3 fields are the .xy and .xyz of a float4 here (rule 6).
//
// The HLSL marks TEXCOORD2 centroid ("CENTROID:" comment); ToGL declares TEXCOORD2 and TEXCOORD3
// centroid for ShatteredGlass_ps and ShatteredGlass_vs (CentroidMaskFromName in
// togl/linuxwin/dxabstract.cpp returns 0xC), so both are centroid here.
struct PS_INPUT
{
	float4 fragCoord [[position]];
	float4 baseTexCoord [[user(TEXCOORD0)]];									// HALF2
	float4 detailTexCoord [[user(TEXCOORD1)]];									// HALF2
	float4 lightmapTexCoord [[user(TEXCOORD2), centroid_perspective]];			// HALF2
	float4 envmapMaskTexCoord [[user(TEXCOORD3), centroid_perspective]];		// HALF2
	float4 worldPos_projPosZ [[user(TEXCOORD4)]];								// HALF4
	float4 worldSpaceNormal [[user(TEXCOORD5)]];								// HALF3
	float4 vertexColor [[user(COLOR0)]];										// HALF4, HLSL: COLOR
	float4 fogFactorW [[user(COLOR1)]];											// HALF4
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// The HLSL's global samplers (see PS_SAMPLERS).
	Sampler2D BaseTextureSampler = SAMPLER_2D( s, BaseTextureSampler );
	Sampler2D LightmapSampler = SAMPLER_2D( s, LightmapSampler );
	SamplerCube EnvmapSampler = SAMPLER_CUBE( s, EnvmapSampler );
	Sampler2D DetailSampler = SAMPLER_2D( s, DetailSampler );
	Sampler2D EnvmapMaskSampler = SAMPLER_2D( s, EnvmapMaskSampler );
	SamplerCube NormalizeSampler = SAMPLER_CUBE( s, NormalizeSampler );

	bool bCubemap = CUBEMAP ? true : false;
	bool bVertexColor = VERTEXCOLOR ? true : false;
	bool bEnvmapMask = ENVMAPMASK ? true : false;
	bool bBaseAlphaEnvmapMask = BASEALPHAENVMAPMASK ? true : false;

	HALF4 baseColor = tex2D( BaseTextureSampler, i.baseTexCoord.xy );
	HALF4 detailColor = tex2D( DetailSampler, i.detailTexCoord.xy );

	HALF2 lightmapCoordinates = i.lightmapTexCoord.xy;
	HALF3 lightmapColor = LightMapSample( LightmapSampler, lightmapCoordinates );

	HALF3 specularFactor = HALF3( 1.0f );
	if( bEnvmapMask )
	{
		specularFactor = tex2D( EnvmapMaskSampler, i.detailTexCoord.xy ).xyz;
	}

	if( bBaseAlphaEnvmapMask )
	{
		specularFactor *= 1.0 - baseColor.a; // this blows!
	}

	HALF3 diffuseLighting = lightmapColor;
	diffuseLighting *= g_DiffuseModulation;
	diffuseLighting *= LIGHT_MAP_SCALE;

	HALF3 albedo = baseColor.xyz;	// HLSL: HALF4 truncated
	HALF alpha = 1.0f;

	if( !bBaseAlphaEnvmapMask )
	{
		alpha *= baseColor.a;
	}

	albedo *= detailColor.xyz;	// HLSL: HALF4 truncated
	alpha *= detailColor.a;

	// FIXME: seperate vertexcolor and vertexalpha?
	// vertex alpha is ignored if vertexcolor isn't set. . need to check other version.
	if( bVertexColor )
	{
		albedo *= i.vertexColor.xyz;	// HLSL: HALF4 truncated
		alpha *= i.vertexColor.a; // not sure about this one
	}

	HALF3 specularLighting = HALF3( 0.0f, 0.0f, 0.0f );
	if( bCubemap )
	{
		float3 worldVertToEyeVector = g_EyePos - i.worldPos_projPosZ.xyz;
		worldVertToEyeVector = NormalizeWithCubemap( NormalizeSampler, worldVertToEyeVector );
		HALF3 reflectVect = CalcReflectionVectorUnnormalized( i.worldSpaceNormal.xyz, worldVertToEyeVector );

		// Calc Fresnel factor
		HALF3 worldSpaceNormal = NormalizeWithCubemap( NormalizeSampler, i.worldSpaceNormal.xyz );
		HALF fresnel = 1.0 - dot( worldSpaceNormal, worldVertToEyeVector );
		// HLSL pow( fresnel, 5.0 ). Both vectors come from the normalization cube map, so their dot
		// product can come out a little above 1 and fresnel a little below 0. Direct3D 9's pow
		// instruction takes |x| there; MSL's pow is undefined for x < 0 (rule 10).
		fresnel = pow( abs( fresnel ), 5.0 );
		fresnel = fresnel * g_FresnelReflection.b + g_FresnelReflection.a;

		specularLighting = texCUBE( EnvmapSampler, reflectVect ).xyz;	// HLSL: float4 truncated
		specularLighting *= specularFactor;

		specularLighting *= g_EnvmapTint.xyz;	// HLSL: HALF4 truncated
// HDR_TYPE_NONE is not defined in the HLSL either (it is the C++ enum HDRType_t), so in both
// preprocessors it is 0 here, which is the enum's value.
#if HDRTYPE == HDR_TYPE_NONE
		HALF3 specularLightingSquared = specularLighting * specularLighting;
		specularLighting = lerp( specularLighting, specularLightingSquared, g_EnvmapContrast );
		HALF3 greyScale = HALF3( dot( specularLighting, HALF3( 0.299f, 0.587f, 0.114f ) ) );
		specularLighting = lerp( greyScale, specularLighting, g_EnvmapSaturation );
#endif
		specularLighting *= fresnel;
	}

	// Do it somewhat unlit
	HALF3 result = albedo*(g_OverbrightFactor.z*diffuseLighting + g_OverbrightFactor.y) + specularLighting;

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );
	return FinalOutput( HALF4( result, alpha ), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, c );
}
