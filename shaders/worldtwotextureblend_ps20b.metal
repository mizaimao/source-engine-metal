// STATIC: "CONVERT_TO_SRGB"				"0..1"	[ps20b][= g_pHardwareConfig->NeedsShaderSRGBConversion()] [PC]
// STATIC: "CONVERT_TO_SRGB"				"0..0"	[= 0] [XBOX]
// STATIC: "DETAILTEXTURE"					"0..1"
// STATIC: "BUMPMAP"						"0..1"
// STATIC: "VERTEXCOLOR"					"0..1"
// STATIC: "SELFILLUM"						"0..1"
// STATIC: "DIFFUSEBUMPMAP"					"0..1"
// STATIC: "DETAIL_ALPHA_MASK_BASE_TEXTURE"	"0..1"
// STATIC: "FLASHLIGHT"						"0..1"
// STATIC: "SEAMLESS"						"0..1"
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"		"0..2"	[ps20b] [PC]
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"		"0..0"	[ps20b] [XBOX]

// DYNAMIC: "WRITEWATERFOGTODESTALPHA"		"0..1"
// DYNAMIC: "PIXELFOGTYPE"					"0..1"
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"		"0..1" [ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"		"0..0" [ps20b] [XBOX]
// DYNAMIC: "FLASHLIGHTSHADOWS"				"0..1" [ps20b]

// Port of worldtwotextureblend_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/worldtwotextureblend_ps2x.fxc.
// worldtwotextureblend.cpp draws it with lightmappedgeneric_vs20 (ENVMAP_MASK 0, BUMPMASK 0,
// TANGENTSPACE = flashlight pass, BUMPMAP, DIFFUSEBUMPMAP, VERTEXCOLOR and SEAMLESS as here).

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#if defined( SHADER_MODEL_PS_2_0 )
#	define WRITE_DEPTH_TO_DESTALPHA 0
#endif


#define HDRTYPE HDR_TYPE_NONE
#include "common_flashlight_fxc.metal"
#include "common_ps_fxc.metal"

#define g_SelfIllumTint					(c.pc[7])		// HALF4
constant HALF g_OverbrightFactor = 2.0f;

#define g_EyePos						(c.pc[10].xyz)	// HALF3
#define g_FogParams						(c.pc[11])		// HALF4

#define g_FlashlightPos					(c.pc[15].xyz)	// HALF3
// flashlightfixme: Move this math into the vertex shader.
#define g_FlashlightWorldToTexture		(c.pc + 16)		// float4x4, c16 through c19

#define g_FlashlightAttenuationFactors	(c.pc[20])

// worldtwotextureblend.cpp binds $basetexture or white (s0), the lightmap (s1), the flashlight
// texture (s2, flashlight pass), $detail (s3), $bumpmap (s4) and the signed normalization cube map
// (s6).
//
// FLASHLIGHT, deliberately not as Valve's HLSL: the HLSL hands DoFlashlight FlashlightSampler (s2)
// as the shadow depth sampler too, and NormalizeSampler (s6) as the random rotation sampler. But
// worldtwotextureblend.cpp binds the flashlight's color texture at s2 and a cube map at s6, and
// binds the flashlight's depth map at s7 with SetShadowDepthFiltering. Under OpenGL, ToGL declares
// s2 of worldtwotextureblend_ps a shadow sampler (ShadowDepthSamplerMaskFromName in
// togl/linuxwin/dxabstract.cpp), so there every read of s2, the flashlight texture's included, is a
// shadow2D on a color texture, which GLSL leaves undefined. Here:
//   - the flashlight texture is read from s2 as color, as the HLSL does;
//   - the shadow depths come from the depth map at s7 (FlashlightDepthSampler, a depth texture read
//     with the shadow sampler, as in flashlight_ps20b.metal);
//   - the random rotations come from s5 (RandomRotationSampler), the stage flashlight_ps20b.metal
//     reads them from. worldtwotextureblend.cpp binds nothing at s5, so that read gets the 2D
//     texture an earlier draw left on unit 5, or black if there is none (PORTING.md rule 13).
// NormalizeSampler is then read by no combination.
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
	SOURCE_SAMPLER_2D( LightmapSampler, 1 );
	SOURCE_SAMPLER_2D( FlashlightSampler, 2 );
	SOURCE_SAMPLER_2D( DetailSampler, 3 );
	SOURCE_SAMPLER_2D( BumpmapSampler, 4 );
#if FLASHLIGHT
	SOURCE_SAMPLER_2D( RandomRotationSampler, 5 );		// not in the HLSL (see above)
#endif
	SOURCE_SAMPLER_CUBE( NormalizeSampler, 6 );
#if FLASHLIGHT
	SOURCE_SAMPLER_SHADOW( FlashlightDepthSampler, 7 );	// not in the HLSL (see above)
#endif
};

// HLSL HALF2 fields are the .xy of a float4 here (rule 6). lightmappedgeneric_vs20 writes these
// semantics; with its SEAMLESS combo TEXCOORD0 holds the float3 SeamlessTexCoord, of which this
// program reads .xy as the HLSL does.
//
// tangentSpaceTranspose (HLSL HALF3x3 at TEXCOORD5 to TEXCOORD7) holds one column per register,
// as lightmappedgeneric_vs20.metal explains. The HLSL declares it always; it is declared here only
// where it is read (FLASHLIGHT), because Metal does not link a pixel input the vertex program does
// not write, and lightmappedgeneric_vs20 writes it only with TANGENTSPACE (which
// worldtwotextureblend.cpp sets on the flashlight pass) or LIGHTING_PREVIEW.
//
// TEXCOORD2 and TEXCOORD3 are centroid-sampled, as the "CENTROID:" comments of the HLSL say and as
// ToGL declares them for worldtwotextureblend_ps (CentroidMaskFromName in
// togl/linuxwin/dxabstract.cpp).
struct PS_INPUT
{
	float4 fragCoord [[position]];
	float4 baseTexCoord [[user(TEXCOORD0)]];										// HALF2
	float4 detailOrBumpTexCoord [[user(TEXCOORD1)]];								// HALF4
	float4 lightmapTexCoord1And2 [[user(TEXCOORD2), centroid_perspective]];		// HALF4, CENTROID: TEXCOORD2
	float4 lightmapTexCoord3 [[user(TEXCOORD3), centroid_perspective]];			// HALF2, CENTROID: TEXCOORD3
	float4 worldPos_projPosZ [[user(TEXCOORD4)]];									// HALF4
#if FLASHLIGHT
	float4 tangentSpaceTranspose0 [[user(TEXCOORD5)]];		// HALF3x3 column 0 (.xyz)
	float4 tangentSpaceTranspose1 [[user(TEXCOORD6)]];		// column 1
	float4 tangentSpaceTranspose2 [[user(TEXCOORD7)]];		// column 2
#endif
	float4 vertexColor [[user(COLOR0)]];											// HALF4, HLSL: COLOR
};


static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// The HLSL's global samplers (see PS_SAMPLERS).
	Sampler2D BaseTextureSampler = SAMPLER_2D( s, BaseTextureSampler );
	Sampler2D LightmapSampler = SAMPLER_2D( s, LightmapSampler );
	Sampler2D DetailSampler = SAMPLER_2D( s, DetailSampler );
	Sampler2D BumpmapSampler = SAMPLER_2D( s, BumpmapSampler );
#if FLASHLIGHT
	Sampler2D FlashlightSampler = SAMPLER_2D( s, FlashlightSampler );
	SamplerShadow FlashlightDepthSampler = SAMPLER_SHADOW( s, FlashlightDepthSampler );
	Sampler2D RandomRotationSampler = SAMPLER_2D( s, RandomRotationSampler );
#endif

	bool bDetailTexture = DETAILTEXTURE ? true : false;
	bool bBumpmap = BUMPMAP ? true : false;
	bool bDiffuseBumpmap = DIFFUSEBUMPMAP ? true : false;
	bool bVertexColor = VERTEXCOLOR ? true : false;
	bool bSelfIllum = SELFILLUM ? true : false;
	bool bDetailAlphaMaskBaseTexture = DETAIL_ALPHA_MASK_BASE_TEXTURE ? true : false;
	bool bFlashlight = FLASHLIGHT ? true : false;
	(void)bVertexColor;	// unused, as in the HLSL

	HALF3 lightmapColor1 = HALF3( 1.0f, 1.0f, 1.0f );
	HALF3 lightmapColor2 = HALF3( 1.0f, 1.0f, 1.0f );
	HALF3 lightmapColor3 = HALF3( 1.0f, 1.0f, 1.0f );
	if( bBumpmap && bDiffuseBumpmap )
	{
		HALF2 bumpCoord1;
		HALF2 bumpCoord2;
		HALF2 bumpCoord3;
		ComputeBumpedLightmapCoordinates( i.lightmapTexCoord1And2, i.lightmapTexCoord3.xy,
			bumpCoord1, bumpCoord2, bumpCoord3 );

		HALF4 lightmapSample1 = tex2D( LightmapSampler, bumpCoord1 );
		lightmapColor1 = lightmapSample1.rgb;
		lightmapColor2 = tex2D( LightmapSampler, bumpCoord2 ).rgb;	// HLSL: float4 truncated
		lightmapColor3 = tex2D( LightmapSampler, bumpCoord3 ).rgb;	// HLSL: float4 truncated
	}
	else
	{
		if( !bFlashlight )
		{
			HALF2 bumpCoord1 = ComputeLightmapCoordinates( i.lightmapTexCoord1And2, i.lightmapTexCoord3.xy );
			HALF4 lightmapSample1 = tex2D( LightmapSampler, bumpCoord1 );
			lightmapColor1 = lightmapSample1.rgb;
		}
	}

	HALF4 detailColor = HALF4( 1.0f, 1.0f, 1.0f, 1.0f );
	if( bDetailTexture )
	{
		detailColor = tex2D( DetailSampler, i.detailOrBumpTexCoord.xy );
	}

	HALF4 baseColor = HALF4( 1.0f, 1.0f, 1.0f, 1.0f );
	baseColor = tex2D( BaseTextureSampler, i.baseTexCoord.xy );
	if ( bDetailAlphaMaskBaseTexture )
	{
		// This is what WorldTwoTextureBlend_DX6 does.
		// HLSL: the float4 expressions are assigned to .rgb (truncated).
		baseColor.rgb = saturate( saturate( baseColor * 2 ) * detailColor.a + (1 - detailColor.a) ).rgb;
		baseColor.rgb *= detailColor.rgb;
	}
	else
	{
		baseColor.rgb = lerp( baseColor, detailColor, detailColor.a ).rgb;
	}

	HALF3 normal = HALF3( 0.0f, 0.0f, 1.0f );
	if( bBumpmap )
	{
		HALF3 normalTexel;
		normalTexel = tex2D( BumpmapSampler, i.detailOrBumpTexCoord.xy ).xyz;	// HLSL: float4 truncated
		normal = 2.0 * normalTexel - 1.0;
	}

	HALF3 albedo = HALF3( 1.0f, 1.0f, 1.0f );
	HALF alpha = 1.0f;
	albedo *= baseColor.xyz;	// HLSL: HALF4 truncated
	if( !bSelfIllum )
	{
		alpha *= baseColor.a;
	}

	// The vertex color contains the modulation color + vertex color combined
	albedo *= i.vertexColor.xyz;	// HLSL: HALF4 truncated
	alpha *= i.vertexColor.a; // not sure about this one

	HALF3 diffuseLighting;
	if( bFlashlight )
	{
#if FLASHLIGHT
		float3 worldSpaceNormal;
		// Make the unbumped version not so fucking stupid and not need tangentSpaceTranspose you knob.
		// HLSL mul( normal, i.tangentSpaceTranspose ): one dot product per column register (see PS_INPUT).
		worldSpaceNormal = float3( dot( normal, i.tangentSpaceTranspose0.xyz ),
								   dot( normal, i.tangentSpaceTranspose1.xyz ),
								   dot( normal, i.tangentSpaceTranspose2.xyz ) );

		int nShadowSampleLevel = 0;
		bool bDoShadows = false;
// On ps_2_b, we can do shadow mapping
#if ( FLASHLIGHTSHADOWS && (defined(SHADER_MODEL_PS_2_B) || defined(SHADER_MODEL_PS_3_0) ) )
		nShadowSampleLevel = FLASHLIGHTDEPTHFILTERMODE;
		bDoShadows = true;
#endif
		float4 flashlightSpacePosition = mul4x4( float4( i.worldPos_projPosZ.xyz, 1.0f ), g_FlashlightWorldToTexture );

		// Deliberately differs from Valve's HLSL, which passes "FlashlightSampler, FlashlightSampler,
		// NormalizeSampler": the flashlight's color texture at s2 as the shadow depth sampler, which
		// OpenGL reads as a shadow2D on a color texture (undefined), and the cube map at s6 as the
		// random rotation sampler. Here the depth map at s7 and the random rotation stage of
		// flashlight_ps20b.metal, s5 (see PS_SAMPLERS). At FLASHLIGHTDEPTHFILTERMODE 0 (NVIDIA_PCF_POISSON,
		// the only mode under ToGL) DoFlashlightShadow calls DoShadowPoisson16Sample with hardware PCF:
		// one read of the random rotation sampler, then eight compares with the depth map (tex2Dproj).
		diffuseLighting = DoFlashlight( g_FlashlightPos, i.worldPos_projPosZ.xyz, flashlightSpacePosition,
			worldSpaceNormal, g_FlashlightAttenuationFactors.xyz,
			g_FlashlightAttenuationFactors.w, FlashlightSampler, FlashlightDepthSampler, RandomRotationSampler,
			nShadowSampleLevel,	bDoShadows, false, float2(0, 0), false, c );
#endif
	}
	else
	{
		if( bBumpmap && bDiffuseBumpmap )
		{
			float dot1 = saturate( dot( normal, bumpBasis[0] ) );
			float dot2 = saturate( dot( normal, bumpBasis[1] ) );
			float dot3 = saturate( dot( normal, bumpBasis[2] ) );

			float sum = dot1 + dot2 + dot3;
			diffuseLighting = dot1 * lightmapColor1 +
							  dot2 * lightmapColor2 +
							  dot3 * lightmapColor3;
			diffuseLighting *= 1.0f / sum;
		}
		else
		{
			diffuseLighting = lightmapColor1;
		}

		// Only scale here since the flashlight will already be scaled properly
		diffuseLighting *= g_OverbrightFactor;
	}

	HALF3 diffuseComponent = albedo * diffuseLighting;

	if( bSelfIllum )
	{
		HALF3 selfIllumComponent = g_SelfIllumTint.xyz * albedo;	// HLSL: HALF4 truncated
		diffuseComponent = lerp( diffuseComponent, selfIllumComponent, baseColor.a );
	}

	HALF3 specularLighting = HALF3( 0.0f, 0.0f, 0.0f );
	HALF3 result = diffuseComponent + specularLighting;

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );

#if WRITEWATERFOGTODESTALPHA && (PIXELFOGTYPE == PIXEL_FOG_TYPE_HEIGHT)
	alpha = fogFactor;
#endif

	return FinalOutput( float4( result, alpha ), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, (WRITE_DEPTH_TO_DESTALPHA != 0), i.worldPos_projPosZ.w, c );
}
