// STATIC: "MASKEDBLENDING"				"0..1"
// STATIC: "BASETEXTURE2"				"0..1"
// STATIC: "DETAILTEXTURE"				"0..1"
// STATIC: "BUMPMAP"					"0..2"
// STATIC: "BUMPMAP2"					"0..1"
// STATIC: "CUBEMAP"					"0..1"
// STATIC: "ENVMAPMASK"					"0..1"
// STATIC: "BASEALPHAENVMAPMASK"		"0..1"
// STATIC: "SELFILLUM"					"0..1"
// STATIC: "NORMALMAPALPHAENVMAPMASK"	"0..1"
// STATIC: "DIFFUSEBUMPMAP"				"0..1"
// STATIC: "BASETEXTURENOENVMAP"		"0..1"
// STATIC: "BASETEXTURE2NOENVMAP"		"0..1"
// STATIC: "WARPLIGHTING"				"0..1"
// STATIC: "FANCY_BLENDING"				"0..1"
// STATIC: "RELIEF_MAPPING"				"0..0"	[ps20b]
// STATIC: "SEAMLESS"					"0..1"
// STATIC: "OUTLINE"                    "0..1"
// STATIC: "SOFTEDGES"                  "0..1"
// STATIC: "BUMPMASK"                   "0..1"
// STATIC: "NORMAL_DECODE_MODE"			"0..0"	[XBOX]
// STATIC: "NORMAL_DECODE_MODE"			"0..0"	[PC]
// STATIC: "NORMALMASK_DECODE_MODE"		"0..0"	[XBOX]
// STATIC: "NORMALMASK_DECODE_MODE"		"0..0"	[PC]
// STATIC: "DETAIL_BLEND_MODE"			"0..11"
// STATIC: "FLASHLIGHT"					"0..1"	[ps20b] [XBOX]

// DYNAMIC: "FASTPATHENVMAPCONTRAST"	"0..1"
// DYNAMIC: "FASTPATH"					"0..1"
// DYNAMIC: "WRITEWATERFOGTODESTALPHA"	"0..1"
// DYNAMIC: "PIXELFOGTYPE"				"0..1"
// DYNAMIC: "LIGHTING_PREVIEW"			"0..2"	[PC]
// DYNAMIC: "LIGHTING_PREVIEW"			"0..0"	[XBOX]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0"	[ps20b] [XBOX]

// Port of lightmappedgeneric_ps2x.fxc for the ps20b label, which is lightmappedgeneric_ps2_3_x.h
// (the .fxc holds only the combo lines above and includes it). Rules: PORTING.md.
// HLSL: materialsystem/stdshaders/lightmappedgeneric_ps2x.fxc and
// lightmappedgeneric_ps2_3_x.h. The SKIP lines of both are not needed (PORTING.md rule 1).

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

// ------------------------------------------------------------------------------------------------
// lightmappedgeneric_ps2_3_x.h
// ------------------------------------------------------------------------------------------------

#define USE_32BIT_LIGHTMAPS_ON_360 //uncomment to use 32bit lightmaps, be sure to keep this in sync with the same #define in materialsystem/cmatlightmaps.cpp

#include "common_ps_fxc.metal"
// common_flashlight_fxc.h is not included: only the _X360 FLASHLIGHT code below uses it.
#include "common_lightmappedgeneric_fxc.metal"

#if LIGHTING_PREVIEW == 2
// HLSL: "LPREVIEW_PS_OUT main( PS_INPUT i ) : COLOR", Hammer's lighting preview into four render
// targets. pixelMain returns one color.
#error "LIGHTING_PREVIEW 2 not ported: it writes four render targets (LPREVIEW_PS_OUT)"
#endif

#if SEAMLESS
#define USE_FAST_PATH 1
#else
#define USE_FAST_PATH FASTPATH
#endif

#define g_EnvmapTint					(c.pc[0])		// HALF4

#if USE_FAST_PATH == 1

#	if FASTPATHENVMAPCONTRAST == 0
constant HALF3 g_EnvmapContrast = { 0.0f, 0.0f, 0.0f };
#	else
constant HALF3 g_EnvmapContrast = { 1.0f, 1.0f, 1.0f };
#	endif
constant HALF3 g_EnvmapSaturation = { 1.0f, 1.0f, 1.0f };
constant HALF g_FresnelReflection = 1.0f;
constant HALF g_OneMinusFresnelReflection = 0.0f;
constant HALF4 g_SelfIllumTint = { 1.0f, 1.0f, 1.0f, 1.0f };
#   if OUTLINE
#define g_OutlineParams					(c.pc[2])
#define OUTLINE_MIN_VALUE0 g_OutlineParams.x
#define OUTLINE_MIN_VALUE1 g_OutlineParams.y
#define OUTLINE_MAX_VALUE0 g_OutlineParams.z
#define OUTLINE_MAX_VALUE1 g_OutlineParams.w

#define g_OutlineColor					(c.pc[3])
#define OUTLINE_COLOR g_OutlineColor

#   endif
#   if SOFTEDGES
#define g_EdgeSoftnessParms				(c.pc[4])
#define SOFT_MASK_MIN g_EdgeSoftnessParms.x
#define SOFT_MASK_MAX g_EdgeSoftnessParms.y
#   endif
#else

#define g_EnvmapContrast				(c.pc[2].xyz)	// HALF3
#define g_EnvmapSaturation				(c.pc[3].xyz)	// HALF3
#define g_FresnelReflectionReg			(c.pc[4])		// HALF4
#define g_FresnelReflection g_FresnelReflectionReg.a
#define g_OneMinusFresnelReflection g_FresnelReflectionReg.b
#define g_SelfIllumTint					(c.pc[7])		// HALF4
#endif

#define g_DetailTint_and_BlendFactor	(c.pc[8])
#define g_DetailTint (g_DetailTint_and_BlendFactor.rgb)
#define g_DetailBlendFactor (g_DetailTint_and_BlendFactor.w)

#define g_EyePos						(c.pc[10].xyz)	// HALF3
#define g_FogParams						(c.pc[11])		// HALF4
#define g_TintValuesAndLightmapScale	(c.pc[12])

#define g_flAlpha2 g_TintValuesAndLightmapScale.w

#define g_FlashlightAttenuationFactors	(c.pc[13])
#define g_FlashlightPos					(c.pc[14].xyz)	// float3
#define g_FlashlightWorldToTexture		(c.pc + 15)		// float4x4, through c18
#define g_ShadowTweaks					(c.pc[19])


// The HLSL's samplers, under the same #if conditions. pixelMain copies them into locals of the
// same names, so the code below reads as the HLSL does.
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D( BaseTextureSampler, 0 );
	SOURCE_SAMPLER_2D( LightmapSampler, 1 );
	SOURCE_SAMPLER_CUBE( EnvmapSampler, 2 );
#if FANCY_BLENDING
	SOURCE_SAMPLER_2D( BlendModulationSampler, 3 );
#endif

#if DETAILTEXTURE
	SOURCE_SAMPLER_2D( DetailSampler, 12 );
#endif

	SOURCE_SAMPLER_2D( BumpmapSampler, 4 );
#if NORMAL_DECODE_MODE == NORM_DECODE_ATI2N_ALPHA
	SOURCE_SAMPLER_2D( AlphaMapSampler, 9 );		// alpha
#endif

#if BUMPMAP2 == 1
	SOURCE_SAMPLER_2D( BumpmapSampler2, 5 );
#if NORMAL_DECODE_MODE == NORM_DECODE_ATI2N_ALPHA
	SOURCE_SAMPLER_2D( AlphaMapSampler2, 10 );		// alpha
#endif
#else
	SOURCE_SAMPLER_2D( EnvmapMaskSampler, 5 );
#endif


#if WARPLIGHTING
	SOURCE_SAMPLER_2D( WarpLightingSampler, 6 );
#endif
	SOURCE_SAMPLER_2D( BaseTextureSampler2, 7 );

#if BUMPMASK == 1
	SOURCE_SAMPLER_2D( BumpMaskSampler, 8 );
#if NORMALMASK_DECODE_MODE == NORM_DECODE_ATI2N_ALPHA
	SOURCE_SAMPLER_2D( AlphaMaskSampler, 11 );		// alpha
#endif
#endif

	// _X360 only: FlashlightSampler (s13), ShadowDepthSampler (s14), RandRotSampler (s15) left out.
};

// HLSL HALF2 and HALF3 fields are the .xy and .xyz of a float4 here (rule 6).
//
// tangentSpaceTranspose (HLSL HALF3x3 at TEXCOORD5 to TEXCOORD7) holds one column per register,
// as lightmappedgeneric_vs20.metal explains. The HLSL declares it always; it is declared here only
// where it is read (CUBEMAP, LIGHTING_PREVIEW), because Metal does not link a pixel input the
// vertex program does not write, and lightmappedgeneric_vs20 writes it only with TANGENTSPACE
// (the game sets TANGENTSPACE and CUBEMAP from the same $envmap) or LIGHTING_PREVIEW.
//
// TEXCOORD2 and TEXCOORD3 are centroid-sampled, as the "CENTROID:" comments of the HLSL say and as
// ToGL declares them for lightmappedgeneric (CentroidMaskFromName in togl/linuxwin/dxabstract.cpp).
struct PS_INPUT
{
	float4 fragCoord [[position]];
#if SEAMLESS
	float4 SeamlessTexCoord [[user(TEXCOORD0)]];					// float3: zy xz
	float4 detailOrBumpAndEnvmapMaskTexCoord [[user(TEXCOORD1)]];	// envmap mask
#else
	float4 baseTexCoord [[user(TEXCOORD0)]];						// HALF2
	// detail textures and bumpmaps are mutually exclusive so that we have enough texcoords.
#if ( RELIEF_MAPPING == 0 )
	float4 detailOrBumpAndEnvmapMaskTexCoord [[user(TEXCOORD1)]];	// HALF4
#endif
#endif
// CENTROID: TEXCOORD2
	float4 lightmapTexCoord1And2 [[user(TEXCOORD2), centroid_perspective]];	// HALF4
// CENTROID: TEXCOORD3
	float4 lightmapTexCoord3 [[user(TEXCOORD3), centroid_perspective]];		// HALF4
	float4 worldPos_projPosZ [[user(TEXCOORD4)]];									// HALF4
#if CUBEMAP || LIGHTING_PREVIEW || ( defined( _X360 ) && FLASHLIGHT )
	float4 tangentSpaceTranspose0 [[user(TEXCOORD5)]];		// HALF3x3 column 0 (.xyz)
	float4 tangentSpaceTranspose1 [[user(TEXCOORD6)]];		// column 1
	float4 tangentSpaceTranspose2 [[user(TEXCOORD7)]];		// column 2
#endif
	float4 vertexColor [[user(COLOR0)]];				// HALF4
	float4 vertexBlendX_fogFactorW [[user(COLOR1)]];

	// _X360 only: the FLASHLIGHT iterators flashlightSpacePos (TEXCOORD8) and vProjPos (TEXCOORD9)
	// left out.
};

static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	// The HLSL's global samplers (see PS_SAMPLERS).
	Sampler2D BaseTextureSampler = SAMPLER_2D( s, BaseTextureSampler );
	Sampler2D LightmapSampler = SAMPLER_2D( s, LightmapSampler );
	SamplerCube EnvmapSampler = SAMPLER_CUBE( s, EnvmapSampler );
#if FANCY_BLENDING
	Sampler2D BlendModulationSampler = SAMPLER_2D( s, BlendModulationSampler );
#endif
#if DETAILTEXTURE
	Sampler2D DetailSampler = SAMPLER_2D( s, DetailSampler );
#endif
	Sampler2D BumpmapSampler = SAMPLER_2D( s, BumpmapSampler );
#if NORMAL_DECODE_MODE == NORM_DECODE_ATI2N_ALPHA
	Sampler2D AlphaMapSampler = SAMPLER_2D( s, AlphaMapSampler );
#else
	Sampler2D AlphaMapSampler = BumpmapSampler;		// HLSL: #define AlphaMapSampler BumpmapSampler
#endif
#if BUMPMAP2 == 1
	Sampler2D BumpmapSampler2 = SAMPLER_2D( s, BumpmapSampler2 );
#if NORMAL_DECODE_MODE == NORM_DECODE_ATI2N_ALPHA
	Sampler2D AlphaMapSampler2 = SAMPLER_2D( s, AlphaMapSampler2 );
#else
	Sampler2D AlphaMapSampler2 = BumpmapSampler2;	// HLSL: #define AlphaMapSampler2 BumpmapSampler2
#endif
#else
	Sampler2D EnvmapMaskSampler = SAMPLER_2D( s, EnvmapMaskSampler );
#endif
#if WARPLIGHTING
	Sampler2D WarpLightingSampler = SAMPLER_2D( s, WarpLightingSampler );
#endif
	Sampler2D BaseTextureSampler2 = SAMPLER_2D( s, BaseTextureSampler2 );
#if BUMPMASK == 1
	Sampler2D BumpMaskSampler = SAMPLER_2D( s, BumpMaskSampler );
#if NORMALMASK_DECODE_MODE == NORM_DECODE_ATI2N_ALPHA
	Sampler2D AlphaMaskSampler = SAMPLER_2D( s, AlphaMaskSampler );
#else
	Sampler2D AlphaMaskSampler = BumpMaskSampler;	// HLSL: #define AlphaMaskSampler BumpMaskSampler
#endif
#endif

	bool bBaseTexture2 = BASETEXTURE2 ? true : false;
	bool bDetailTexture = DETAILTEXTURE ? true : false;
	bool bBumpmap = BUMPMAP ? true : false;
	bool bDiffuseBumpmap = DIFFUSEBUMPMAP ? true : false;
	bool bCubemap = CUBEMAP ? true : false;
	bool bEnvmapMask = ENVMAPMASK ? true : false;
	bool bBaseAlphaEnvmapMask = BASEALPHAENVMAPMASK ? true : false;
	bool bSelfIllum = SELFILLUM ? true : false;
	bool bNormalMapAlphaEnvmapMask = NORMALMAPALPHAENVMAPMASK ? true : false;
	bool bBaseTextureNoEnvmap = BASETEXTURENOENVMAP ? true : false;
	bool bBaseTexture2NoEnvmap = BASETEXTURE2NOENVMAP ? true : false;

	float4 baseColor = float4( 0.0f );
	float4 baseColor2 = float4( 0.0f );
	float4 vNormal = float4(0, 0, 1, 1);
	float3 baseTexCoords = float3(0,0,0);

#if SEAMLESS
	baseTexCoords = i.SeamlessTexCoord.xyz;
#else
	baseTexCoords.xy = i.baseTexCoord.xy;
#endif

	GetBaseTextureAndNormal( BaseTextureSampler, BaseTextureSampler2, BumpmapSampler, bBaseTexture2, bBumpmap || bNormalMapAlphaEnvmapMask,
		baseTexCoords, i.vertexColor.rgb, baseColor, baseColor2, vNormal );

#if BUMPMAP == 1	// not ssbump
	vNormal.xyz = vNormal.xyz * 2.0f - 1.0f;					// make signed if we're not ssbump
#endif

	HALF3 lightmapColor1 = HALF3( 1.0f, 1.0f, 1.0f );
	HALF3 lightmapColor2 = HALF3( 1.0f, 1.0f, 1.0f );
	HALF3 lightmapColor3 = HALF3( 1.0f, 1.0f, 1.0f );
#if LIGHTING_PREVIEW == 0
	if( bBumpmap && bDiffuseBumpmap )
	{
		HALF2 bumpCoord1;
		HALF2 bumpCoord2;
		HALF2 bumpCoord3;
		ComputeBumpedLightmapCoordinates( i.lightmapTexCoord1And2, i.lightmapTexCoord3.xy,
			bumpCoord1, bumpCoord2, bumpCoord3 );

		lightmapColor1 = LightMapSample( LightmapSampler, bumpCoord1 );
		lightmapColor2 = LightMapSample( LightmapSampler, bumpCoord2 );
		lightmapColor3 = LightMapSample( LightmapSampler, bumpCoord3 );
	}
	else
	{
		HALF2 bumpCoord1 = ComputeLightmapCoordinates( i.lightmapTexCoord1And2, i.lightmapTexCoord3.xy );
		lightmapColor1 = LightMapSample( LightmapSampler, bumpCoord1 );
	}
#endif

#if RELIEF_MAPPING
	// in the parallax case, all texcoords must be the same in order to free
    // up an iterator for the tangent space view vector
	HALF2 detailTexCoord = i.baseTexCoord.xy;
	HALF2 bumpmapTexCoord = i.baseTexCoord.xy;
	HALF2 envmapMaskTexCoord = i.baseTexCoord.xy;
#else

	#if ( DETAILTEXTURE == 1 )
		HALF2 detailTexCoord = i.detailOrBumpAndEnvmapMaskTexCoord.xy;
		HALF2 bumpmapTexCoord = i.baseTexCoord.xy;
	#elif ( BUMPMASK == 1 )
		HALF2 detailTexCoord = HALF2( 0.0f );
		HALF2 bumpmapTexCoord = i.detailOrBumpAndEnvmapMaskTexCoord.xy;
		HALF2 bumpmap2TexCoord = i.detailOrBumpAndEnvmapMaskTexCoord.wz;
	#else
		HALF2 detailTexCoord = HALF2( 0.0f );
		HALF2 bumpmapTexCoord = i.detailOrBumpAndEnvmapMaskTexCoord.xy;
	#endif

	HALF2 envmapMaskTexCoord = i.detailOrBumpAndEnvmapMaskTexCoord.wz;
#endif // !RELIEF_MAPPING

	HALF4 detailColor = HALF4( 1.0f, 1.0f, 1.0f, 1.0f );
#if DETAILTEXTURE

#if SHADER_MODEL_PS_2_0
	detailColor = tex2D( DetailSampler, detailTexCoord );
#else
	detailColor = float4( g_DetailTint, 1.0f ) * tex2D( DetailSampler, detailTexCoord );
#endif

#endif

#if ( OUTLINE || SOFTEDGES )
	float distAlphaMask = baseColor.a;

#   if OUTLINE
	if ( ( distAlphaMask >= OUTLINE_MIN_VALUE0 ) &&
		 ( distAlphaMask <= OUTLINE_MAX_VALUE1 ) )
	{
		float oFactor=1.0;
		if ( distAlphaMask <= OUTLINE_MIN_VALUE1 )
		{
			oFactor=hlsl_smoothstep( OUTLINE_MIN_VALUE0, OUTLINE_MIN_VALUE1, distAlphaMask );
		}
		else
		{
			oFactor=hlsl_smoothstep( OUTLINE_MAX_VALUE1, OUTLINE_MAX_VALUE0, distAlphaMask );
		}
		baseColor = lerp( baseColor, OUTLINE_COLOR, oFactor );
	}
#   endif
#   if SOFTEDGES
	baseColor.a *= hlsl_smoothstep( SOFT_MASK_MAX, SOFT_MASK_MIN, distAlphaMask );
#   else
	baseColor.a *= float( distAlphaMask >= 0.5 );
#   endif
#endif


#if LIGHTING_PREVIEW == 2
	baseColor.xyz=GammaToLinear(baseColor.xyz);
#endif

	float blendedAlpha = baseColor.a;

#if MASKEDBLENDING
	float blendfactor=0.5;
#else
	float blendfactor=i.vertexBlendX_fogFactorW.r;
#endif

	if( bBaseTexture2 )
	{
#if (SELFILLUM == 0) && (PIXELFOGTYPE != PIXEL_FOG_TYPE_HEIGHT) && (FANCY_BLENDING)
		float4 modt=tex2D(BlendModulationSampler,i.lightmapTexCoord3.zw);
#if MASKEDBLENDING
		// FXC is unable to optimize this, despite blendfactor=0.5 above
		//float minb=modt.g-modt.r;
		//float maxb=modt.g+modt.r;
		//blendfactor=smoothstep(minb,maxb,blendfactor);
		blendfactor=modt.g;
#else
		float minb=saturate(modt.g-modt.r);
		float maxb=saturate(modt.g+modt.r);
		blendfactor=hlsl_smoothstep(minb,maxb,blendfactor);
#endif
#endif
		// HLSL lerp( baseColor, baseColor2.rgb, blendfactor ): the float4 is truncated to .rgb
		baseColor.rgb = lerp( baseColor.rgb, baseColor2.rgb, blendfactor );
		blendedAlpha = lerp( baseColor.a, baseColor2.a, blendfactor );
	}

	HALF3 specularFactor = HALF3( 1.0f );
	float4 vNormalMask = float4(0, 0, 1, 1);
	if( bBumpmap )
	{
		if( bBaseTextureNoEnvmap )
		{
			vNormal.a = 0.0f;
		}

#if ( BUMPMAP2 == 1 )
		{
	#if ( BUMPMASK == 1 )
			HALF2 b2TexCoord = bumpmap2TexCoord;
	#else
			HALF2 b2TexCoord = bumpmapTexCoord;
	#endif

			HALF4 vNormal2;
			if ( BUMPMAP == 2 )
				vNormal2 = tex2D( BumpmapSampler2, b2TexCoord );
			else
				vNormal2 = DecompressNormal( BumpmapSampler2, b2TexCoord, NORMAL_DECODE_MODE, AlphaMapSampler2 );		// Bump 2 coords

			if( bBaseTexture2NoEnvmap )
			{
				vNormal2.a = 0.0f;
			}

	#if ( BUMPMASK == 1 )
			float3 vNormal1 = DecompressNormal( BumpmapSampler, i.detailOrBumpAndEnvmapMaskTexCoord.xy, NORMALMASK_DECODE_MODE, AlphaMapSampler ).xyz;

			vNormal.xyz = normalize( vNormal1.xyz + vNormal2.xyz );

			// Third normal map...same coords as base
			vNormalMask = DecompressNormal( BumpMaskSampler, i.baseTexCoord.xy, NORMALMASK_DECODE_MODE, AlphaMaskSampler );

			vNormal.xyz = lerp( vNormalMask.xyz, vNormal.xyz, vNormalMask.a );		// Mask out normals from vNormal
			specularFactor = HALF3( vNormalMask.a );
	#else // BUMPMASK == 0
			if ( FANCY_BLENDING && bNormalMapAlphaEnvmapMask )
			{
				vNormal = lerp( vNormal, vNormal2, blendfactor);
			}
			else
			{
				vNormal.xyz = lerp( vNormal.xyz, vNormal2.xyz, blendfactor);
			}

	#endif

		}

#endif // BUMPMAP2 == 1

		if( bNormalMapAlphaEnvmapMask )
		{
			specularFactor *= vNormal.a;
		}
	}
	else if ( bNormalMapAlphaEnvmapMask )
	{
		specularFactor *= vNormal.a;
	}

#if ( BUMPMAP2 == 0 )
	if( bEnvmapMask )
	{
		specularFactor *= tex2D( EnvmapMaskSampler, envmapMaskTexCoord ).xyz;
	}
#endif

	if( bBaseAlphaEnvmapMask )
	{
		specularFactor *= 1.0 - blendedAlpha; // Reversing alpha blows!
	}
	float4 albedo = float4( 1.0f, 1.0f, 1.0f, 1.0f );
	float alpha = 1.0f;
	albedo *= baseColor;
	if( !bBaseAlphaEnvmapMask && !bSelfIllum )
	{
		alpha *= baseColor.a;
	}

	if( bDetailTexture )
	{
		albedo = TextureCombine( albedo, detailColor, DETAIL_BLEND_MODE, g_DetailBlendFactor );
	}

	// The vertex color contains the modulation color + vertex color combined
#if ( SEAMLESS == 0 )
	albedo.xyz *= i.vertexColor.xyz;	// HLSL: albedo.xyz *= i.vertexColor (truncated)
#endif
	alpha *= i.vertexColor.a * g_flAlpha2; // not sure about this one

	// Save this off for single-pass flashlight, since we'll still need the SSBump vector, not a real normal
	float3 vSSBumpVector = vNormal.xyz;
	(void)vSSBumpVector;	// read only by the _X360 FLASHLIGHT code

	HALF3 diffuseLighting;
	if( bBumpmap && bDiffuseBumpmap )
	{

// ssbump
#if ( BUMPMAP == 2 )
		diffuseLighting = vNormal.x * lightmapColor1 +
						  vNormal.y * lightmapColor2 +
						  vNormal.z * lightmapColor3;
		diffuseLighting *= g_TintValuesAndLightmapScale.rgb;

		// now, calculate vNormal for reflection purposes. if vNormal isn't needed, hopefully
		// the compiler will eliminate these calculations
		vNormal.xyz = normalize( bumpBasis[0]*vNormal.x + bumpBasis[1]*vNormal.y + bumpBasis[2]*vNormal.z);
#else
		// HLSL dot( vNormal, bumpBasis[n] ): the float4 is truncated to .xyz
		float3 dp;
		dp.x = saturate( dot( vNormal.xyz, bumpBasis[0] ) );
		dp.y = saturate( dot( vNormal.xyz, bumpBasis[1] ) );
		dp.z = saturate( dot( vNormal.xyz, bumpBasis[2] ) );
		dp *= dp;

#if ( DETAIL_BLEND_MODE == TCOMBINE_SSBUMP_BUMP )
		dp *= 2*detailColor.xyz;	// HLSL: dp *= 2*detailColor (truncated)
#endif
		diffuseLighting = dp.x * lightmapColor1 +
						  dp.y * lightmapColor2 +
						  dp.z * lightmapColor3;
		float sum = dot( dp, float3( 1.0f, 1.0f, 1.0f ) );
		diffuseLighting *= g_TintValuesAndLightmapScale.rgb / sum;
#endif
	}
	else
	{
		diffuseLighting = lightmapColor1 * g_TintValuesAndLightmapScale.rgb;
	}

#if WARPLIGHTING && ( SEAMLESS == 0 )
	float len=0.5*length(diffuseLighting);
	// FIXME: 8-bit lookup textures like this need a "nice filtering" VTF option, which converts
	//        them to 16-bit on load or does filtering in the shader (since most hardware - 360
	//        included - interpolates 8-bit textures at 8-bit precision, which causes banding)
	diffuseLighting *= 2.0*tex2D(WarpLightingSampler,float2(len,0)).xyz;	// HLSL: float4 truncated
#endif

#if CUBEMAP || LIGHTING_PREVIEW || ( defined( _X360 ) && FLASHLIGHT )
	// HLSL mul( vNormal, i.tangentSpaceTranspose ): vNormal truncated to .xyz, one dot product per
	// column register (see PS_INPUT).
	float3 worldSpaceNormal = float3( dot( vNormal.xyz, i.tangentSpaceTranspose0.xyz ),
									  dot( vNormal.xyz, i.tangentSpaceTranspose1.xyz ),
									  dot( vNormal.xyz, i.tangentSpaceTranspose2.xyz ) );
#endif

	float3 diffuseComponent = albedo.xyz * diffuseLighting;

#if defined( _X360 ) && FLASHLIGHT
#error "_X360 only: the single-pass FLASHLIGHT (DoFlashlight, common_flashlight_fxc.h) is not ported"
#endif

	if( bSelfIllum )
	{
		float3 selfIllumComponent = g_SelfIllumTint.xyz * albedo.xyz;	// HLSL: HALF4 truncated
		diffuseComponent = lerp( diffuseComponent, selfIllumComponent, baseColor.a );
	}

	HALF3 specularLighting = HALF3( 0.0f, 0.0f, 0.0f );
#if CUBEMAP
	if( bCubemap )
	{
		float3 worldVertToEyeVector = g_EyePos - i.worldPos_projPosZ.xyz;
		float3 reflectVect = CalcReflectionVectorUnnormalized( worldSpaceNormal, worldVertToEyeVector );

		// Calc Fresnel factor
		float3 eyeVect = normalize(worldVertToEyeVector);	// HLSL half3 (rule 10: float)
		HALF fresnel = 1.0 - dot( worldSpaceNormal, eyeVect );
		// HLSL pow( fresnel, 5.0 ). fresnel is below 0 when worldSpaceNormal is longer than 1 (an
		// unnormalized normal-map texel seen nearly head-on). Direct3D 9's pow instruction takes |x|,
		// so the result stays finite, and on the fast path (g_OneMinusFresnelReflection = 0) fresnel
		// is then exactly 1. MSL's pow is undefined for x < 0, and a NaN there stays NaN through
		// "* 0 + 1" under the loader's safe math, so the base goes through abs() as the Direct3D 9
		// instruction does.
		fresnel = pow( abs( fresnel ), 5.0 );
		fresnel = fresnel * g_OneMinusFresnelReflection + g_FresnelReflection;

		specularLighting = ENV_MAP_SCALE * texCUBE( EnvmapSampler, reflectVect ).xyz;	// HLSL: float4 truncated
		specularLighting *= specularFactor;

		specularLighting *= g_EnvmapTint.xyz;	// HLSL: HALF4 truncated
#if FANCY_BLENDING == 0
		HALF3 specularLightingSquared = specularLighting * specularLighting;
		specularLighting = lerp( specularLighting, specularLightingSquared, g_EnvmapContrast );
		HALF3 greyScale = HALF3( dot( specularLighting, HALF3( 0.299f, 0.587f, 0.114f ) ) );
		specularLighting = lerp( greyScale, specularLighting, g_EnvmapSaturation );
#endif
		specularLighting *= fresnel;
	}
#endif

	HALF3 result = diffuseComponent + specularLighting;

#if LIGHTING_PREVIEW
	worldSpaceNormal = float3( dot( vNormal.xyz, i.tangentSpaceTranspose0.xyz ),
							   dot( vNormal.xyz, i.tangentSpaceTranspose1.xyz ),
							   dot( vNormal.xyz, i.tangentSpaceTranspose2.xyz ) );
#	if LIGHTING_PREVIEW == 1
	float dotprod = 0.7+0.25 * dot( worldSpaceNormal, normalize( float3( 1, 2, -.5 ) ) );
	return FinalOutput( HALF4( dotprod*albedo.xyz, alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_NONE, c );
#	else
	// LIGHTING_PREVIEW 2: the LPREVIEW_PS_OUT return; stopped by the #error at the top of the file.
#	endif
#else // == end LIGHTING_PREVIEW ==

	bool bWriteDepthToAlpha = false;

	// ps_2_b and beyond
#if !(defined(SHADER_MODEL_PS_1_1) || defined(SHADER_MODEL_PS_1_4) || defined(SHADER_MODEL_PS_2_0))
	bWriteDepthToAlpha = ( WRITE_DEPTH_TO_DESTALPHA != 0 ) && ( WRITEWATERFOGTODESTALPHA == 0 );
#endif

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos.z, i.worldPos_projPosZ.z, i.worldPos_projPosZ.w );

#if WRITEWATERFOGTODESTALPHA && (PIXELFOGTYPE == PIXEL_FOG_TYPE_HEIGHT)
	alpha = fogFactor;
#endif

	return FinalOutput( float4( result.rgb, alpha ), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, bWriteDepthToAlpha, i.worldPos_projPosZ.w, c );

#endif
}
