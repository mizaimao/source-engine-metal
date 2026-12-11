// Port of WaterCheap_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// STATIC: "CONVERT_TO_SRGB"		"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"		"0..0"	[= 0] [XBOX]
// STATIC: "MULTITEXTURE"			"0..1"
// STATIC: "FRESNEL"				"0..1"
// STATIC: "BLEND"					"0..1"
// STATIC: "REFRACTALPHA"			"0..1"
// STATIC: "HDRTYPE"				"0..2"
// STATIC: "NORMAL_DECODE_MODE"		"0..0"	[XBOX]
// STATIC: "NORMAL_DECODE_MODE"		"0..0"	[PC]

// DYNAMIC: "HDRENABLED"			"0..1"
// DYNAMIC: "PIXELFOGTYPE"			"0..1"

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#include "common_ps_fxc.metal"

#define g_WaterFogColor			(c.pc[0].xyz)	// HLSL: const HALF3
#define g_CheapWaterParams		(c.pc[1])		// HALF4
#define g_ReflectTint			(c.pc[2])		// HALF4
#define g_PixelFogParams		(c.pc[3])

#define g_CheapWaterStart			g_CheapWaterParams.x
#define g_CheapWaterEnd				g_CheapWaterParams.y
#define g_CheapWaterDeltaRecip		g_CheapWaterParams.z
#define g_CheapWaterStartDivDelta	g_CheapWaterParams.w

// EnvmapSampler (s0) is $envmap, a cube map (water.cpp: LoadCubeMap). RefractSampler (s2) is the
// render target _rt_WaterRefraction; only its alpha (the depth the refraction view wrote) is read.
// NormalizeSampler (s6) is the signed normalizing cube map (TEXTURE_NORMALIZATION_CUBEMAP_SIGNED).
struct PS_SAMPLERS {
	SOURCE_SAMPLER_CUBE(EnvmapSampler, 0);
	SOURCE_SAMPLER_2D(NormalMapSampler, 1);
#if REFRACTALPHA
	SOURCE_SAMPLER_2D(RefractSampler, 2);
#endif
	SOURCE_SAMPLER_CUBE(NormalizeSampler, 6);
};

// HLSL float2 and HALF3 fields are the .xy and .xyz of a float4 here (rule 6).
//
// tangentSpaceTranspose (HLSL HALF3x3 at TEXCOORD2 to TEXCOORD4) holds one column per register,
// as watercheap_vs20.metal writes it (lightmappedgeneric_vs20.metal explains the packing).
struct PS_INPUT
{
	float4 fragCoord				[[position]];
	float4 normalMapTexCoord		[[user(TEXCOORD0)]];	// float2
	float4 worldSpaceEyeVect		[[user(TEXCOORD1)]];	// HALF3
	float4 tangentSpaceTranspose0	[[user(TEXCOORD2)]];	// HALF3x3 column 0 (.xyz)
	float4 tangentSpaceTranspose1	[[user(TEXCOORD3)]];	// column 1
	float4 tangentSpaceTranspose2	[[user(TEXCOORD4)]];	// column 2
	float4 vRefract_W_ProjZ			[[user(TEXCOORD5)]];

#if MULTITEXTURE
	float4 vExtraBumpTexCoord		[[user(TEXCOORD6)]];
#endif
	float4 fogFactorW				[[user(COLOR1)]];
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	bool bBlend = BLEND ? true : false;

	// HLSL assigns the float4 samples to float3, which keeps .xyz.
#if MULTITEXTURE
	float3 vNormal  = tex2D( SAMPLER_2D(s, NormalMapSampler), i.normalMapTexCoord.xy ).xyz;
	float3 vNormal1 = tex2D( SAMPLER_2D(s, NormalMapSampler), i.vExtraBumpTexCoord.xy ).xyz;
	float3 vNormal2 = tex2D( SAMPLER_2D(s, NormalMapSampler), i.vExtraBumpTexCoord.zw ).xyz;
	vNormal = 0.33 * ( vNormal + vNormal1 + vNormal2 );

#if ( NORMAL_DECODE_MODE == NORM_DECODE_ATI2N )
	vNormal.xy = vNormal.xy * 2.0f - 1.0f;
	vNormal.z = sqrt( 1.0f - dot(vNormal.xy, vNormal.xy) );
#else
	vNormal = 2.0 * vNormal - 1.0;
#endif

#else
	float3 vNormal = DecompressNormal( SAMPLER_2D(s, NormalMapSampler), i.normalMapTexCoord.xy, NORMAL_DECODE_MODE ).xyz;
#endif

	// HLSL: mul( vNormal, i.tangentSpaceTranspose ), one dot product per column register.
	HALF3 worldSpaceNormal = HALF3( dot( vNormal, i.tangentSpaceTranspose0.xyz ),
									dot( vNormal, i.tangentSpaceTranspose1.xyz ),
									dot( vNormal, i.tangentSpaceTranspose2.xyz ) );
	HALF3 worldSpaceEye;

	HALF flWorldSpaceDist = 1.0f;

#ifdef NV3X
	// for some reason, fxc doesn't convert length( half3 v ) into all _pp opcodes.
	if (bBlend)
	{
		worldSpaceEye = i.worldSpaceEyeVect.xyz;
		HALF  worldSpaceDistSqr = dot( worldSpaceEye, worldSpaceEye );
		HALF  rcpWorldSpaceDist = rsqrt( worldSpaceDistSqr );
		worldSpaceEye *= rcpWorldSpaceDist;
		flWorldSpaceDist = worldSpaceDistSqr * rcpWorldSpaceDist;
	}
	else
	{
		worldSpaceEye  = NormalizeWithCubemap( SAMPLER_CUBE(s, NormalizeSampler), i.worldSpaceEyeVect.xyz );
	}
#else  // !NV3X
	if (bBlend)
	{
		worldSpaceEye = i.worldSpaceEyeVect.xyz;
		flWorldSpaceDist = length( worldSpaceEye );
		worldSpaceEye /= flWorldSpaceDist;
	}
	else
	{
		worldSpaceEye  = NormalizeWithCubemap( SAMPLER_CUBE(s, NormalizeSampler), i.worldSpaceEyeVect.xyz );
	}
#endif

	HALF3 reflectVect = CalcReflectionVectorUnnormalized( worldSpaceNormal, worldSpaceEye );
	// HLSL: a float4 sample assigned to HALF3 (keeps .xyz), then *= the HALF4 g_ReflectTint, which
	// keeps .xyz of the register too.
	HALF3 specularLighting = ENV_MAP_SCALE * texCUBE( SAMPLER_CUBE(s, EnvmapSampler), reflectVect ).xyz;
	specularLighting *= g_ReflectTint.xyz;

#if FRESNEL
	// FIXME: It's unclear that we want to do this for cheap water
	// but the code did this previously and I didn't want to change it
	HALF flDotResult = dot( worldSpaceEye, worldSpaceNormal );
	flDotResult = 1.0f - max( 0.0f, flDotResult );

	HALF flFresnelFactor = flDotResult * flDotResult;
	flFresnelFactor *= flFresnelFactor;
	flFresnelFactor *= flDotResult;
#else
	HALF flFresnelFactor = g_ReflectTint.a;
#endif

	HALF flAlpha;
	if (bBlend)
	{
		HALF flReflectAmount = saturate( flWorldSpaceDist * g_CheapWaterDeltaRecip - g_CheapWaterStartDivDelta );
		flAlpha = saturate( flFresnelFactor + flReflectAmount );

#if REFRACTALPHA
		// Perform division by W only once
		float ooW = 1.0f / i.vRefract_W_ProjZ.z;
		// HLSL: "float2 unwarpedRefractTexCoord = i.vRefract_W_ProjZ * ooW;", a float4 assigned to a
		// float2, which keeps .xy.
		float2 unwarpedRefractTexCoord = i.vRefract_W_ProjZ.xy * ooW;
		float fogDepthValue = tex2D( SAMPLER_2D(s, RefractSampler), unwarpedRefractTexCoord ).a;
		// Fade on the border between the water and land.
		flAlpha *= saturate( ( fogDepthValue - .05f ) * 20.0f );
#endif
	}
	else
	{
		flAlpha = 1.0f;
#if HDRTYPE == 0 || HDRENABLED == 0
		specularLighting = lerp( g_WaterFogColor, specularLighting, flFresnelFactor );
#else
		specularLighting = lerp( GammaToLinear( g_WaterFogColor ), specularLighting, flFresnelFactor );
#endif
	}

	// multiply the color by alpha.since we are using alpha blending to blend against dest alpha for borders.



#if (PIXELFOGTYPE == PIXEL_FOG_TYPE_RANGE)
	float fogFactor = CalcRangeFog( i.vRefract_W_ProjZ.w, g_PixelFogParams.x, g_PixelFogParams.z, g_PixelFogParams.w );
#else
	float fogFactor = 0;
#endif

	return FinalOutput( float4( specularLighting, flAlpha ), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, c );
}
