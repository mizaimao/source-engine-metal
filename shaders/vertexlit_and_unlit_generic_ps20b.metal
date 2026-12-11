// Port of vertexlit_and_unlit_generic_ps2x.fxc for the ps20b label. Rules: PORTING.md.
// STATIC: "DETAILTEXTURE"				"0..1"
// STATIC: "CUBEMAP"					"0..1"
// STATIC: "DIFFUSELIGHTING"			"0..1"
// STATIC: "ENVMAPMASK"					"0..1"
// STATIC: "BASEALPHAENVMAPMASK"		"0..1"
// STATIC: "SELFILLUM"					"0..1"
// STATIC: "VERTEXCOLOR"				"0..1"
// STATIC: "FLASHLIGHT"					"0..1"
// STATIC: "SELFILLUM_ENVMAPMASK_ALPHA" "0..1"
// STATIC: "DETAIL_BLEND_MODE"          "0..9"
// STATIC: "SEAMLESS_BASE"              "0..1"
// STATIC: "SEAMLESS_DETAIL"            "0..1"
// STATIC: "DISTANCEALPHA"              "0..1"
// STATIC: "DISTANCEALPHAFROMDETAIL"    "0..1"
// STATIC: "SOFT_MASK"                  "0..1"
// STATIC: "OUTLINE"                    "0..1"
// STATIC: "OUTER_GLOW"                 "0..1"
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..2"	[ps20b] [PC]
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..2"	[ps30]  [PC]
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..0"	[ps20b] [XBOX]
// STATIC: "DEPTHBLEND"					"0..1"	[ps20b] [ps30]
// STATIC: "BLENDTINTBYBASEALPHA"       "0..1"
// STATIC: "SRGB_INPUT_ADAPTER"			"0..1"	[ps20b]
// STATIC: "CUBEMAP_SPHERE_LEGACY"		"0..1"

// DYNAMIC: "PIXELFOGTYPE"				"0..1"  [ps20]
// DYNAMIC: "LIGHTING_PREVIEW"          "0..2"	[PC]
// DYNAMIC: "LIGHTING_PREVIEW"          "0..0"	[XBOX]
// DYNAMIC: "FLASHLIGHTSHADOWS"			"0..1"	[ps20b]
// DYNAMIC: "FLASHLIGHTSHADOWS"			"0..1"	[ps30]

// detail blend mode 6 = ps20b only
// SKIP: $DETAIL_BLEND_MODE == 6				[ps20]

// SKIP: ($DETAILTEXTURE == 0 ) && ( $DETAIL_BLEND_MODE != 0 )
// SKIP: ($DETAILTEXTURE == 0 ) && ( $SEAMLESS_DETAIL )
// SKIP: ($ENVMAPMASK || $SELFILLUM_ENVMAPMASK_ALPHA) && ($SEAMLESS_BASE || $SEAMLESS_DETAIL)
// SKIP: $BASEALPHAENVMAPMASK && $ENVMAPMASK
// SKIP: $BASEALPHAENVMAPMASK && $SELFILLUM
// SKIP: $SELFILLUM && $SELFILLUM_ENVMAPMASK_ALPHA
// SKIP: $SELFILLUM_ENVMAPMASK_ALPHA && (! $ENVMAPMASK)
// SKIP: $ENVMAPMASK && ($FLASHLIGHT || $FLASHLIGHTSHADOWS) [PC]
// SKIP: $BASEALPHAENVMAPMASK && ($SEAMLESS_BASE || $SEAMLESS_DETAIL)
// SKIP: ($DISTANCEALPHA == 0) && ($DISTANCEALPHAFROMDETAIL || $SOFT_MASK || $OUTLINE || $OUTER_GLOW)
// SKIP: ($DETAILTEXTURE == 0) && ($DISTANCEALPHAFROMDETAIL)

// We don't care about flashlight depth unless the flashlight is on
// SKIP: ( $FLASHLIGHT == 0 ) && ( $FLASHLIGHTSHADOWS == 1 )	[ps20b]
// SKIP: ( $FLASHLIGHT == 0 ) && ( $FLASHLIGHTSHADOWS == 1 )	[ps30]

// Flashlight shadow filter mode is irrelevant if there is no flashlight
// SKIP: ( $FLASHLIGHT == 0 ) && ( $FLASHLIGHTDEPTHFILTERMODE != 0 ) [ps20b]
// SKIP: ( $FLASHLIGHT == 0 ) && ( $FLASHLIGHTDEPTHFILTERMODE != 0 ) [ps30]

// DISTANCEALPHA-related skips
// SKIP: ($DISTANCEALPHA) && ($ENVMAPMASK || $BASEALPHAENVMAPMASK || $SELFILLUM || $SELFILLUM_ENVMAPMASK_ALPHA )
// SKIP: ($DISTANCEALPHA) && ($SEAMLESS_BASE || $SEAMLESS_DETAIL || $CUBEMAP || $LIGHTING_PREVIEW )
// SKIP: ($DISTANCEALPHA) && ($WRITEWATERFOGTODESTALPHA || $PIXELFOGTYPE || $FLASHLIGHT || $FLASHLIGHTSHADOWS || $SRGB_INPUT_ADAPTER )

// SKIP: $SEAMLESS_BASE && $SRGB_INPUT_ADAPTER
// SKIP: $SEAMLESS_BASE && ($BLENDTINTBYBASEALPHA )

// BlendTintByBaseAlpha is incompatible with other interpretations of alpha
// SKIP: ($BLENDTINTBYBASEALPHA) && ($SELFILLUM || (($DISTANCEALPHA) && ($DISTANCEALPHAFROMDETAIL == 0)) || $BASEALPHAENVMAPMASK)

// Only _XBOX allows flashlight and cubemap in the current implementation
// SKIP: $FLASHLIGHT && $CUBEMAP [PC]

// SKIP: $CUBEMAP_SPHERE_LEGACY && ($CUBEMAP == 0)

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#include "common_flashlight_fxc.metal"
#include "common_vertexlitgeneric_dx9.metal"

#define g_EnvmapTint_TintReplaceFactor		(c.pc[0])
#define g_DiffuseModulation					(c.pc[1])
#define g_EnvmapContrast_ShadowTweaks		(c.pc[2])
#define g_EnvmapSaturation_SelfIllumMask	(c.pc[3])
#define g_SelfIllumTint_and_BlendFactor		(c.pc[4])

#define g_ShaderControls					(c.pc[12])
#define g_DepthFeatheringConstants			(c.pc[13])

#define g_EyePos							(c.pc[20])
#define g_FogParams							(c.pc[21])

#define g_SelfIllumTint				g_SelfIllumTint_and_BlendFactor.xyz
#define g_DetailBlendFactor			g_SelfIllumTint_and_BlendFactor.w
#define g_EnvmapSaturation			g_EnvmapSaturation_SelfIllumMask.xyz
#define g_SelfIllumMaskControl		g_EnvmapSaturation_SelfIllumMask.w

#define g_FlashlightAttenuationFactors		(c.pc[22])
#define g_FlashlightPos						(c.pc[23].xyz)		// HLSL: const HALF3
#define g_FlashlightWorldToTexture			(c.pc + 24)			// float4x4, c24 through c27


// EnvmapSampler is a cube map, or with CUBEMAP_SPHERE_LEGACY ($envmapsphere) the 2D sphere map the
// game loads with LoadTexture, which the HLSL samples with tex2D.
struct PS_SAMPLERS {
	SOURCE_SAMPLER_2D(BaseTextureSampler, 0);
#if CUBEMAP_SPHERE_LEGACY
	SOURCE_SAMPLER_2D(EnvmapSampler, 1);
#else
	SOURCE_SAMPLER_CUBE(EnvmapSampler, 1);
#endif
	SOURCE_SAMPLER_2D(DetailSampler, 2);
	SOURCE_SAMPLER_2D(EnvmapMaskSampler, 4);
	SOURCE_SAMPLER_2D(RandRotSampler, 6);			// RandomRotation sampler
	SOURCE_SAMPLER_2D(FlashlightSampler, 7);
#if FLASHLIGHT
	SOURCE_SAMPLER_SHADOW(ShadowDepthSampler, 8);	// Flashlight shadow depth map sampler (common_flashlight_fxc.metal)
#else
	SOURCE_SAMPLER_2D(ShadowDepthSampler, 8);		// Flashlight shadow depth map sampler
#endif
	SOURCE_SAMPLER_2D(DepthSampler, 10);			//depth buffer sampler for depth blending
	SOURCE_SAMPLER_2D(SelfIllumMaskSampler, 11);	// selfillummask
};

struct PS_INPUT
{
	float4 fragCoord				[[position]];
#if SEAMLESS_BASE
	float4 baseTexCoord				[[user(TEXCOORD0)]];	// HALF3: Base texture coordinate
#else
	float4 baseTexCoord				[[user(TEXCOORD0)]];	// HALF2: Base texture coordinate
#endif
#if SEAMLESS_DETAIL
	float4 detailTexCoord			[[user(TEXCOORD1)]];	// HALF3: Seamless texture coordinate
#else
	float4 detailTexCoord			[[user(TEXCOORD1)]];	// HALF2: Detail texture coordinate
#endif
	float4 color					[[user(TEXCOORD2)]];	// Vertex color (from lighting or unlit)
	// Not in the HLSL: the vertex program writes TEXCOORD3 only with CUBEMAP, and Metal links only
	// inputs the vertex program writes. Only the CUBEMAP code reads it.
#if CUBEMAP
	float4 worldVertToEyeVector		[[user(TEXCOORD3)]];	// float3: Necessary for reflection
#endif
	float4 worldSpaceNormal			[[user(TEXCOORD4)]];	// float3: Necessary for cubemaps and flashlight

	// _X360 only: flashlightSpacePos (TEXCOORD5) left out.

	float4 projPos					[[user(TEXCOORD6)]];
	float4 worldPos_projPosZ		[[user(TEXCOORD7)]];
	float4 fogFactorW				[[user(COLOR1)]];
#if SEAMLESS_BASE || SEAMLESS_DETAIL
	float4 SeamlessWeights			[[user(COLOR0)]];		// float3: x y z projection weights
#endif
};

#define g_GlowParameters	(c.pc[5])
#define g_GlowColor			(c.pc[6])
#define GLOW_UV_OFFSET g_GlowParameters.xy
#define OUTER_GLOW_MIN_DVALUE g_GlowParameters.z
#define OUTER_GLOW_MAX_DVALUE g_GlowParameters.w
#define OUTER_GLOW_COLOR g_GlowColor

#define g_fPixelFogType					g_ShaderControls.x
#define g_fWriteDepthToAlpha			g_ShaderControls.y
#define g_fWriteWaterFogToDestAlpha		g_ShaderControls.z
#define g_fVertexAlpha					g_ShaderControls.w


#define g_DistanceAlphaParams	(c.pc[7])
#define SOFT_MASK_MAX g_DistanceAlphaParams.x
#define SOFT_MASK_MIN g_DistanceAlphaParams.y

#define g_OutlineColor			(c.pc[8])
#define OUTLINE_COLOR g_OutlineColor

#define g_OutlineParams			(c.pc[9])
// these are ordered this way for optimal ps20 swizzling
#define OUTLINE_MIN_VALUE0 g_OutlineParams.x
#define OUTLINE_MAX_VALUE1 g_OutlineParams.y
#define OUTLINE_MAX_VALUE0 g_OutlineParams.z
#define OUTLINE_MIN_VALUE1 g_OutlineParams.w

#if DETAILTEXTURE
#define g_DetailTint			(c.pc[10].xyz)			// HLSL: const float3
#endif


// Calculate unified fog
static inline float CalcPixelFogFactorConst( float fPixelFogType, const float4 fogParams, const float flEyePosZ, const float flWorldPosZ, const float flProjPosZ )
{
	float flDepthBelowWater = fPixelFogType*fogParams.y - flWorldPosZ;  // above water = negative, below water = positive
	float flDepthBelowEye = fPixelFogType*flEyePosZ - flWorldPosZ;		// above eye = negative, below eye = positive
	// if fPixelFogType == 0, then flDepthBelowWater == flDepthBelowEye and frac will be 1
	float frac = (flDepthBelowEye == 0) ? 1 : saturate(flDepthBelowWater/flDepthBelowEye);
	return saturate( min(fogParams.z, flProjPosZ * fogParams.w * frac - fogParams.x) );
}

// Blend both types of Fog and lerp to get result
static inline float3 BlendPixelFogConst( const float3 vShaderColor, float pixelFogFactor, const float3 vFogColor, float fPixelFogType )
{
	//float3 fRangeResult = lerp( vShaderColor.rgb, vFogColor.rgb, pixelFogFactor * pixelFogFactor ); //squaring the factor will get the middle range mixing closer to hardware fog
	//float3 fHeightResult = lerp( vShaderColor.rgb, vFogColor.rgb, saturate( pixelFogFactor ) );
	//return lerp( fRangeResult, fHeightResult, fPixelFogType );
	pixelFogFactor = lerp( pixelFogFactor*pixelFogFactor, pixelFogFactor, fPixelFogType );
	return lerp( vShaderColor.rgb, vFogColor.rgb, pixelFogFactor );
}


static inline float4 FinalOutputConst( const float4 vShaderColor, float pixelFogFactor, float fPixelFogType, const int iTONEMAP_SCALE_TYPE, float fWriteDepthToDestAlpha, const float flProjZ, constant SourceConstants &c )
{
	float4 result = vShaderColor;
	if( iTONEMAP_SCALE_TYPE == TONEMAP_SCALE_LINEAR )
	{
		result.rgb *= LINEAR_LIGHT_SCALE;
	}
	else if( iTONEMAP_SCALE_TYPE == TONEMAP_SCALE_GAMMA )
	{
		result.rgb *= GAMMA_LIGHT_SCALE;
	}

	result.a = lerp( result.a, DepthToDestAlpha( flProjZ, c ), fWriteDepthToDestAlpha );

	result.rgb = BlendPixelFogConst( result.rgb, pixelFogFactor, g_LinearFogColor.rgb, fPixelFogType );
	result.rgb = SRGBOutput( result.rgb ); //SRGB in pixel shader conversion

	return result;
}


// HLSL: with LIGHTING_PREVIEW == 2 main returns LPREVIEW_PS_OUT (four render targets); pixelMain
// returns one color.
#if LIGHTING_PREVIEW == 2
#error "LIGHTING_PREVIEW 2 not ported: Hammer's lighting preview writes four render targets"
#endif
static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	bool bDetailTexture = DETAILTEXTURE ? true : false;
	bool bCubemap = CUBEMAP ? true : false;
	bool bDiffuseLighting = DIFFUSELIGHTING ? true : false;
	bool bHasNormal = bCubemap || bDiffuseLighting;
	bool bEnvmapMask = ENVMAPMASK ? true : false;
	bool bBaseAlphaEnvmapMask = BASEALPHAENVMAPMASK ? true : false;
	bool bSelfIllum = SELFILLUM ? true : false;
	bool bVertexColor = VERTEXCOLOR ? true : false;
	bool bFlashlight = FLASHLIGHT ? true : false;
	bool bBlendTintByBaseAlpha = BLENDTINTBYBASEALPHA ? true : false;

	HALF4 baseColor = HALF4( 1.0f, 1.0f, 1.0f, 1.0f );
#if SEAMLESS_BASE
	baseColor =
		i.SeamlessWeights.x * tex2D( SAMPLER_2D(s, BaseTextureSampler), i.baseTexCoord.yz )+
		i.SeamlessWeights.y * tex2D( SAMPLER_2D(s, BaseTextureSampler), i.baseTexCoord.zx )+
		i.SeamlessWeights.z * tex2D( SAMPLER_2D(s, BaseTextureSampler), i.baseTexCoord.xy );
#else
	baseColor = tex2D( SAMPLER_2D(s, BaseTextureSampler), i.baseTexCoord.xy );

#if SRGB_INPUT_ADAPTER
	baseColor.rgb = GammaToLinear( baseColor.rgb );
#endif

#endif // !SEAMLESS_BASE


#if DISTANCEALPHA && (DISTANCEALPHAFROMDETAIL == 0)
	float distAlphaMask = baseColor.a;
#endif


#if DETAILTEXTURE
#if SEAMLESS_DETAIL
	float4 detailColor =
			i.SeamlessWeights.x * tex2D( SAMPLER_2D(s, DetailSampler), i.detailTexCoord.yz )+
			i.SeamlessWeights.y * tex2D( SAMPLER_2D(s, DetailSampler), i.detailTexCoord.zx )+
			i.SeamlessWeights.z * tex2D( SAMPLER_2D(s, DetailSampler), i.detailTexCoord.xy );
#else
	float4 detailColor = tex2D( SAMPLER_2D(s, DetailSampler), i.detailTexCoord.xy );
#endif
	detailColor.rgb *= g_DetailTint;

#if DISTANCEALPHA && (DISTANCEALPHAFROMDETAIL == 1)
	float distAlphaMask = detailColor.a;
	detailColor.a = 1.0;									// make tcombine treat as 1.0
#endif
	baseColor =
		TextureCombine( baseColor, detailColor, DETAIL_BLEND_MODE, g_DetailBlendFactor );
#endif

#if DISTANCEALPHA
	// now, do all distance alpha effects
	//if ( OUTLINE && ( distAlphaMask >= OUTLINE_MIN_VALUE0 ) && ( distAlphaMask <= OUTLINE_MAX_VALUE1 ) )
	//{
	//	float oFactor=1.0;
	//	if ( distAlphaMask <= OUTLINE_MIN_VALUE1 )
	//	{
	//		oFactor=smoothstep( OUTLINE_MIN_VALUE0, OUTLINE_MIN_VALUE1, distAlphaMask );
	//	}
	//	else
	//	{
	//		oFactor=smoothstep( OUTLINE_MAX_VALUE1, OUTLINE_MAX_VALUE0, distAlphaMask );
	//	}
	//	baseColor = lerp( baseColor, OUTLINE_COLOR, oFactor );
	//}
	// smoothstep is hlsl_smoothstep (common_vertexlitgeneric_dx9.metal): the edges here are reversed
	// in some lanes, where MSL's smoothstep is undefined.
	if ( OUTLINE )
	{
		float4 oFactors = hlsl_smoothstep(g_OutlineParams.xyzw, g_OutlineParams.wzyx, float4( distAlphaMask ) );
		baseColor = lerp( baseColor, g_OutlineColor, oFactors.x * oFactors.y );
	}

	float mskUsed;
	if ( SOFT_MASK )
	{
		mskUsed = hlsl_smoothstep( SOFT_MASK_MIN, SOFT_MASK_MAX, distAlphaMask );
		baseColor.a *= mskUsed;
	}
	else
	{
		mskUsed = float( distAlphaMask >= 0.5 );
		if (DETAILTEXTURE )
			baseColor.a *= mskUsed;
		else
			baseColor.a = mskUsed;
	}


	if ( OUTER_GLOW )
	{
#if DISTANCEALPHAFROMDETAIL
		float4 glowTexel = 	tex2D( SAMPLER_2D(s, DetailSampler), i.detailTexCoord.xy+GLOW_UV_OFFSET );
#else
		float4 glowTexel = 	tex2D( SAMPLER_2D(s, BaseTextureSampler), i.baseTexCoord.xy+GLOW_UV_OFFSET );
#endif
		float4 glowc = OUTER_GLOW_COLOR*hlsl_smoothstep( OUTER_GLOW_MIN_DVALUE, OUTER_GLOW_MAX_DVALUE, glowTexel.a );
		baseColor = lerp( glowc, baseColor, mskUsed );
	}

#endif  // DISTANCEALPHA

	float3 specularFactor = 1.0f;
	float4 envmapMaskTexel;
	if( bEnvmapMask )
	{
		envmapMaskTexel = tex2D( SAMPLER_2D(s, EnvmapMaskSampler), i.baseTexCoord.xy );
		specularFactor *= envmapMaskTexel.xyz;
	}

	if( bBaseAlphaEnvmapMask )
	{
		specularFactor *= 1.0 - baseColor.a; // this blows!
	}

	float3 diffuseLighting = float3( 1.0f, 1.0f, 1.0f );
	if( bDiffuseLighting || bVertexColor && !( bVertexColor && bDiffuseLighting ) )
	{
		diffuseLighting = i.color.rgb;
	}

	float3 albedo = baseColor.xyz;
	if (bBlendTintByBaseAlpha)
	{
		float3 tintedColor = albedo * g_DiffuseModulation.rgb;
		tintedColor = lerp(tintedColor, g_DiffuseModulation.rgb, g_EnvmapTint_TintReplaceFactor.w);
		albedo = lerp(albedo, tintedColor, baseColor.a);
	}
	else
	{
		albedo = albedo * g_DiffuseModulation.rgb;
	}

	float alpha = g_DiffuseModulation.a;
	if ( !bBaseAlphaEnvmapMask && !bSelfIllum && !bBlendTintByBaseAlpha )
	{
		alpha *= baseColor.a;
	}


	if( bFlashlight )
	{
		// Not in the HLSL: the #if keeps the shadow depth sampler, a depth2d only with FLASHLIGHT
		// (PS_SAMPLERS), out of the other combinations, where bFlashlight is false anyway.
#if FLASHLIGHT
		int nShadowSampleLevel = 0;
		bool bDoShadows = false;
// On ps_2_b, we can do shadow mapping
#if ( FLASHLIGHTSHADOWS && (defined(SHADER_MODEL_PS_2_B) || defined(SHADER_MODEL_PS_3_0) ) )
		nShadowSampleLevel = FLASHLIGHTDEPTHFILTERMODE;
		bDoShadows = true;
#endif

		// _X360 only: i.flashlightSpacePos left out.
		float4 flashlightSpacePosition = mul4x4( float4( i.worldPos_projPosZ.xyz, 1.0f ), g_FlashlightWorldToTexture );

	// We want the N.L to happen on the flashlight pass, but can't afford it on ps20
	bool bUseWorldNormal = true;
#if ( defined( SHADER_MODEL_PS_2_0 ) && ( DETAILTEXTURE ) )
	bUseWorldNormal = false;
#endif
		float3 flashlightColor = DoFlashlight( g_FlashlightPos, i.worldPos_projPosZ.xyz, flashlightSpacePosition,
			i.worldSpaceNormal.xyz, g_FlashlightAttenuationFactors.xyz,
			g_FlashlightAttenuationFactors.w, SAMPLER_2D(s, FlashlightSampler), SAMPLER_SHADOW(s, ShadowDepthSampler),
			SAMPLER_2D(s, RandRotSampler), nShadowSampleLevel, bDoShadows, false, i.projPos.xy / i.projPos.w, false, g_EnvmapContrast_ShadowTweaks, bUseWorldNormal, c );

		// _X360 only: "diffuseLighting += flashlightColor" left out.
		diffuseLighting = flashlightColor;
#endif
	}

	if( bVertexColor && bDiffuseLighting )
	{
		albedo *= i.color.rgb;
	}

	alpha = lerp( alpha, alpha * i.color.a, g_fVertexAlpha );

	float3 diffuseComponent = albedo * diffuseLighting;

#if DETAILTEXTURE
	diffuseComponent =
		TextureCombinePostLighting( diffuseComponent, detailColor, DETAIL_BLEND_MODE, g_DetailBlendFactor );
#endif

	HALF3 specularLighting = HALF3( 0.0f, 0.0f, 0.0f );

#if !FLASHLIGHT || defined ( _X360 )
	#if SELFILLUM_ENVMAPMASK_ALPHA
		// range of alpha:
	    // 0 - 0.125 = lerp(diffuse,selfillum,alpha*8)
	    // 0.125-1.0 = selfillum*(1+alpha-0.125)*8 (over bright glows)
		HALF3 selfIllumComponent = g_SelfIllumTint * albedo;
		float Adj_Alpha=8*envmapMaskTexel.a;		// HLSL: half
		diffuseComponent=( max( 0.0f, 1-Adj_Alpha ) * diffuseComponent) + Adj_Alpha * selfIllumComponent;
	#else
		if ( bSelfIllum )
		{
			float3 vSelfIllumMask = tex2D( SAMPLER_2D(s, SelfIllumMaskSampler), i.baseTexCoord.xy ).xyz;
			vSelfIllumMask = lerp( baseColor.aaa, vSelfIllumMask, g_SelfIllumMaskControl );
			diffuseComponent = lerp( diffuseComponent, g_SelfIllumTint * albedo, vSelfIllumMask );
		}
	#endif

	if( bCubemap )
	{
		// Not in the HLSL: i.worldVertToEyeVector only exists with CUBEMAP (see PS_INPUT), the
		// value of bCubemap.
#if CUBEMAP
#if CUBEMAP_SPHERE_LEGACY
		HALF3 reflectVect = normalize(CalcReflectionVectorUnnormalized( i.worldSpaceNormal.xyz, i.worldVertToEyeVector.xyz ));

		// HLSL: a float4 sample times float3 values, truncated to its .xyz.
		specularLighting = 0.5 * tex2D( SAMPLER_2D(s, EnvmapSampler), float2(reflectVect.x, reflectVect.y) ).xyz * g_DiffuseModulation.rgb * diffuseLighting;
#else
		HALF3 reflectVect = CalcReflectionVectorUnnormalized( i.worldSpaceNormal.xyz, i.worldVertToEyeVector.xyz );

		specularLighting = ENV_MAP_SCALE * texCUBE( SAMPLER_CUBE(s, EnvmapSampler), reflectVect ).xyz;
		specularLighting *= specularFactor;
		specularLighting *= g_EnvmapTint_TintReplaceFactor.rgb;
		HALF3 specularLightingSquared = specularLighting * specularLighting;
		// HLSL lerps by the float4 register, truncated to its .xyz.
		specularLighting = lerp( specularLighting, specularLightingSquared, g_EnvmapContrast_ShadowTweaks.xyz );
		HALF3 greyScale = HALF3( dot( specularLighting, HALF3( 0.299f, 0.587f, 0.114f ) ) );
		specularLighting = lerp( greyScale, specularLighting, g_EnvmapSaturation );
#endif
#endif // CUBEMAP
	}
#endif

	HALF3 result = diffuseComponent + specularLighting;

#if LIGHTING_PREVIEW
# if LIGHTING_PREVIEW == 1
	float dotprod=0.7+0.25*dot(i.worldSpaceNormal.xyz,normalize(float3(1,2,-.5)));
	return FinalOutput( float4( dotprod*albedo.xyz, alpha ), 0, PIXEL_FOG_TYPE_NONE, TONEMAP_SCALE_LINEAR, c );
# else
	// LIGHTING_PREVIEW == 2: LPREVIEW_PS_OUT, see the #error above pixelMain.
# endif
#else

#	if (DEPTHBLEND == 1)
	{
		float2 vScreenPos;
		vScreenPos.x = i.projPos.x;
		vScreenPos.y = -i.projPos.y;
		vScreenPos = (vScreenPos + i.projPos.w) * 0.5f;
		alpha *= DepthFeathering( SAMPLER_2D(s, DepthSampler), vScreenPos / i.projPos.w, i.projPos.w - i.projPos.z, i.projPos.w, g_DepthFeatheringConstants, c );
	}
#	endif

#if defined( SHADER_MODEL_PS_2_0 )
	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos.z, i.worldPos_projPosZ.z, i.projPos.z );
	#if (PIXELFOGTYPE == PIXEL_FOG_TYPE_HEIGHT)
		alpha = lerp( alpha, fogFactor, g_fWriteWaterFogToDestAlpha );
	#endif
	return FinalOutput( float4( result.rgb, alpha ), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, false, i.projPos.z, c );
#else // 2b or higher
	float fogFactor = CalcPixelFogFactorConst( g_fPixelFogType, g_FogParams, g_EyePos.z, i.worldPos_projPosZ.z, i.projPos.z );
	alpha = lerp( alpha, fogFactor, g_fWriteWaterFogToDestAlpha ); // Use the fog factor if it's height fog
	return FinalOutputConst( float4( result.rgb, alpha ), fogFactor, g_fPixelFogType, TONEMAP_SCALE_LINEAR, g_fWriteDepthToAlpha, i.projPos.z, c );
#endif

#endif
}
