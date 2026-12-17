// Port of lightmappedreflective_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// The pixel program of LightmappedReflective (lightmappedreflective.cpp), paired with
// lightmappedreflective_vs20.
// STATIC: "CONVERT_TO_SRGB"			"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"			"0..0"	[= 0] [XBOX]
// STATIC: "BASETEXTURE"				"0..1"
// STATIC: "REFLECT"					"0..1"
// STATIC: "REFRACT"					"0..1"
// STATIC: "ENVMAPMASK"					"0..1"

// DYNAMIC: "PIXELFOGTYPE"				"0..1"
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0"	[ps20b] [XBOX]

// CONVERT_TO_SRGB 1 stops at the #error in common_ps_fxc.metal (no gamma table sampler).
// REFLECT 0 with REFRACT 0 is never asked for: the C++ draws only when one of the two is a texture.

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#if defined( SHADER_MODEL_PS_2_0 )
#	define WRITE_DEPTH_TO_DESTALPHA 0
#endif

#include "common_ps_fxc.metal"

// RefractSampler (s0) and ReflectSampler (s2) are the render targets $refracttexture and
// $reflecttexture (_rt_WaterRefraction, _rt_WaterReflection in the game's materials). s3 is the
// lightmap page (TEXTURE_LIGHTMAP).
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( RefractSampler, 0 );
	SOURCE_SAMPLER_2D( BaseTextureSampler, 1 );
	SOURCE_SAMPLER_2D( ReflectSampler, 2 );
#if BASETEXTURE
	SOURCE_SAMPLER_2D( LightmapSampler, 3 );
#endif
#if ENVMAPMASK
	SOURCE_SAMPLER_2D( EnvMapMaskSampler, 6 );
#endif
	SOURCE_SAMPLER_2D( NormalSampler, 4 );
};

#define vRefractTint			(c.pc[1])		// HALF4
#define g_FresnelConstants		(c.pc[3])
#define vReflectTint			(c.pc[4])		// HALF4
#define g_ReflectRefractScale	(c.pc[5]) // xy - reflect scale, zw - refract scale

#define g_PixelFogParams		(c.pc[8])


constant bool g_bReflect = REFLECT ? true : false;
constant bool g_bRefract = REFRACT ? true : false;

// HLSL float and half3 fields are the .x and .xyz of a float4 here (rule 6).
// TEXCOORD6 and TEXCOORD7 are centroid-sampled, as the "CENTROID:" comments of the HLSL say and as
// ToGL declares them for lightmappedreflective (CentroidMaskFromName in togl/linuxwin/dxabstract.cpp).
struct PS_INPUT
{
	float4 fragCoord					[[position]];
	float4 vBumpTexCoordXY_vTexCoordXY	[[user(TEXCOORD0)]];
	float4 vTangentEyeVect				[[user(TEXCOORD1)]];	// half3
	float4 vReflectXY_vRefractYX		[[user(TEXCOORD2)]];
	float4 W							[[user(TEXCOORD3)]];	// float
	float4 vProjPos						[[user(TEXCOORD4)]];
	float4 screenCoord					[[user(TEXCOORD5)]];	// float
#if BASETEXTURE
// CENTROID: TEXCOORD6
	float4 lightmapTexCoord1And2		[[user(TEXCOORD6), centroid_perspective]];	// HALF4
// CENTROID: TEXCOORD7
	float4 lightmapTexCoord3			[[user(TEXCOORD7), centroid_perspective]];	// HALF4
#endif

	float4 fogFactorW					[[user(COLOR1)]];
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// Load normal and expand range
	HALF4 vNormalSample = tex2D( SAMPLER_2D(s, NormalSampler), i.vBumpTexCoordXY_vTexCoordXY.xy );
	// HLSL: the float4 is normalized with its alpha, then truncated to HALF3.
	HALF3 vNormal = normalize( vNormalSample * 2.0 - 1.0 ).xyz;

	// Perform division by W only once
	float ooW = 1.0f / i.W.x;

	float2 unwarpedRefractTexCoord = i.vReflectXY_vRefractYX.wz * ooW;

	float4 reflectRefractScale = g_ReflectRefractScale;

	// Compute coordinates for sampling Reflection
	float2 vReflectTexCoord;
	float2 vRefractTexCoord;

	// vectorize the dependent UV calculations (reflect = .xy, refract = .wz)
#ifdef NV3X
	float4 vDependentTexCoords = vNormal.xyxy * vNormalSample.a * reflectRefractScale;
#else
	float4 vN;
	vN.xy = vNormal.xy;
	vN.w = vNormal.x;
	vN.z = vNormal.y;
	float4 vDependentTexCoords = vN * vNormalSample.a * reflectRefractScale;
#endif

	vDependentTexCoords += ( i.vReflectXY_vRefractYX * ooW );
	vReflectTexCoord = vDependentTexCoords.xy;
	vRefractTexCoord = vDependentTexCoords.wz;

	// Sample reflection and refraction
	HALF4 vReflectColor = tex2D( SAMPLER_2D(s, ReflectSampler), vReflectTexCoord );
	HALF4 vRefractColor = tex2D( SAMPLER_2D(s, RefractSampler), vRefractTexCoord );
	vReflectColor *= vReflectTint;
	vRefractColor *= vRefractTint;

	float3 vEyeVect;				// HLSL: half3
	vEyeVect = normalize( i.vTangentEyeVect.xyz );

	// Fresnel term
	HALF fNdotV = saturate( dot( vEyeVect, vNormal ) );
	HALF fFresnelScalar = g_FresnelConstants.x * pow( 1.0 - fNdotV, g_FresnelConstants.y ) + g_FresnelConstants.z;
	HALF4 fFresnel = HALF4( fFresnelScalar, fFresnelScalar, fFresnelScalar, fFresnelScalar );

#if BASETEXTURE
	float4 baseSample = tex2D( SAMPLER_2D(s, BaseTextureSampler), i.vBumpTexCoordXY_vTexCoordXY.zw );
	HALF2 bumpCoord1;
	HALF2 bumpCoord2;
	HALF2 bumpCoord3;
	ComputeBumpedLightmapCoordinates( i.lightmapTexCoord1And2, i.lightmapTexCoord3.xy,
		bumpCoord1, bumpCoord2, bumpCoord3 );

	HALF4 lightmapSample1 = tex2D( SAMPLER_2D(s, LightmapSampler), bumpCoord1 );
	HALF3 lightmapColor1 = lightmapSample1.rgb;
	// HLSL assigns the float4 samples to HALF3, which keeps .xyz.
	HALF3 lightmapColor2 = tex2D( SAMPLER_2D(s, LightmapSampler), bumpCoord2 ).xyz;
	HALF3 lightmapColor3 = tex2D( SAMPLER_2D(s, LightmapSampler), bumpCoord3 ).xyz;

	float3 dp;
	dp.x = saturate( dot( vNormal, bumpBasis[0] ) );
	dp.y = saturate( dot( vNormal, bumpBasis[1] ) );
	dp.z = saturate( dot( vNormal, bumpBasis[2] ) );
	dp *= dp;

	float3 diffuseLighting = dp.x * lightmapColor1 +
						dp.y * lightmapColor2 +
						dp.z * lightmapColor3;
	float sum = dot( dp, float3( 1.0f, 1.0f, 1.0f ) );
	diffuseLighting *= LIGHT_MAP_SCALE / sum;
	HALF3 diffuseComponent = baseSample.rgb * diffuseLighting;
#endif

	float4 flMask;
#if ENVMAPMASK
	flMask = tex2D( SAMPLER_2D(s, EnvMapMaskSampler), i.vBumpTexCoordXY_vTexCoordXY.zw );
#else
	flMask = float4( 1.0f, 1.0f, 1.0f, 1.0f );
#endif

	// NOTE: the BASETEXTURE path hasn't been tested (or really written for that matter, just copied from water)
	// What I think should happen is that the alpha of base texture should be its 'translucency'
	// which should indicate how much refraction to use.
	// We should add an envmapmask to deal with how much reflection to use
	// along with all the focus, etc. features
	float4 result;
	float flAlpha = 1.0f;
	if( g_bReflect && g_bRefract )
	{
		result = lerp( vRefractColor, vReflectColor, fFresnel ) * flMask;
#if BASETEXTURE
		result += float4( diffuseComponent, 1.0f );
		flAlpha = baseSample.a;
#endif
	}
	else if( g_bReflect )
	{
#if BASETEXTURE
		result = float4( diffuseComponent, 1.0f ) + vReflectColor * flMask;
		flAlpha = baseSample.a;
#else
		result = vReflectColor;
#endif
	}
	else if( g_bRefract )
	{
#if BASETEXTURE
		result = float4( diffuseComponent, 1.0f ) + vRefractColor * flMask;
		flAlpha = baseSample.a;
#else
		result = vRefractColor;
#endif
	}
	else
	{
#if BASETEXTURE
		result = float4( diffuseComponent, 1.0f );
		flAlpha = baseSample.a;
#else
		result = float4( 0.0f, 0.0f, 0.0f, 0.0f );
#endif
	}


#if ( PIXELFOGTYPE == PIXEL_FOG_TYPE_RANGE )
	float fogFactor = CalcRangeFog( FogDistance( g_PixelFogParams, i.W.yzw, float3( 0.0f ), i.vProjPos.z ), g_PixelFogParams.x, g_PixelFogParams.z, g_PixelFogParams.w );
#else
	float fogFactor = 0;
#endif

	return FinalOutput( float4( result.rgb, flAlpha ), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_NONE, (WRITE_DEPTH_TO_DESTALPHA != 0), i.vProjPos.z, c );
}
