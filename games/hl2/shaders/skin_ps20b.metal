// Port of skin_ps20b.fxc. Rules: PORTING.md.
//======= Copyright (c) 1996-2007, Valve Corporation, All rights reserved. ======
// STATIC: "CONVERT_TO_SRGB"			"0..0"
// STATIC: "CUBEMAP"					"0..1"
// STATIC: "SELFILLUM"					"0..1"
// STATIC: "SELFILLUMFRESNEL"			"0..1"
// STATIC: "FLASHLIGHT"					"0..1"
// STATIC: "LIGHTWARPTEXTURE"			"0..1"
// STATIC: "PHONGWARPTEXTURE"			"0..1"
// STATIC: "WRINKLEMAP"					"0..1"
// STATIC: "DETAIL_BLEND_MODE"          "0..6"
// STATIC: "DETAILTEXTURE"				"0..1"
// STATIC: "RIMLIGHT"					"0..1"
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..2"	[ps20b] [PC]
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..2"	[ps30]  [PC]
// STATIC: "FLASHLIGHTDEPTHFILTERMODE"	"0..0"	[ps20b] [XBOX]
// STATIC: "FASTPATH_NOBUMP"            "0..1"
// STATIC: "BLENDTINTBYBASEALPHA"       "0..1"

// DYNAMIC: "WRITEWATERFOGTODESTALPHA"  "0..1"
// DYNAMIC: "PIXELFOGTYPE"				"0..1"
// DYNAMIC: "NUM_LIGHTS"				"0..4"
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps20b] [PC]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..0"	[ps20b] [XBOX]
// DYNAMIC: "WRITE_DEPTH_TO_DESTALPHA"	"0..1"	[ps30]
// DYNAMIC: "FLASHLIGHTSHADOWS"			"0..1"	[ps20b]
// DYNAMIC: "FLASHLIGHTSHADOWS"			"0..1"	[ps30]


// SKIP: ($PIXELFOGTYPE == 0) && ($WRITEWATERFOGTODESTALPHA != 0)

// blend mode doesn't matter if we only have one texture
// SKIP: (! $DETAILTEXTURE) && ( $DETAIL_BLEND_MODE != 0 )

// We don't care about flashlight depth unless the flashlight is on
// SKIP: ( $FLASHLIGHT == 0 ) && ( $FLASHLIGHTSHADOWS == 1 )

// Flashlight shadow filter mode is irrelevant if there is no flashlight
// SKIP: ( $FLASHLIGHT == 0 ) && ( $FLASHLIGHTDEPTHFILTERMODE != 0 ) [ps20b]
// SKIP: ( $FLASHLIGHT == 0 ) && ( $FLASHLIGHTDEPTHFILTERMODE != 0 ) [ps30]

// Only need self illum fresnel when self illum enabled
// SKIP: ( $SELFILLUM == 0 ) && ( $SELFILLUMFRESNEL == 1 )
// SKIP: ( $FLASHLIGHT == 1 ) && ( $SELFILLUMFRESNEL == 1 )
// SKIP: ( $FLASHLIGHT == 1 ) && ( $SELFILLUM == 1 )

// BlendTintByBaseAlpha and self illum and are opposing meanings for alpha channel
// SKIP: ( $BLENDTINTBYBASEALPHA ) && ( $SELFILLUM )

// fastpath means:
// no bumpmap
// basealphaenvmapmask (not inverted)
// no spec expmap
// no spectint
// no specwarp
// no rimlight
// no selfillum
// no detail
// no BlendTintByBaseAlpha

// SKIP: $FASTPATH_NOBUMP && ( $RIMLIGHT || $DETAILTEXTURE || $PHONGWARPTEXTURE || $SELFILLUM || $BLENDTINTBYBASEALPHA )

// Valve's build passes /DSHADER_MODEL_PS_2_B=1 for a ps20b program; the loader does not (yet).
#ifndef SHADER_MODEL_PS_2_B
#define SHADER_MODEL_PS_2_B 1
#endif

#include "common_flashlight_fxc.metal"
// (shader_constant_register_map.h: the PSREG_* numbers are in common_ps_fxc.metal)
#include "common_vertexlitgeneric_dx9.metal"

#define g_SelfIllumTint_and_DetailBlendFactor	(c.pc[PSREG_SELFILLUMTINT])
#if ( SELFILLUMFRESNEL == 1 )
#define g_SelfIllumScaleBiasExpBrightness		(c.pc[PSREG_SELFILLUM_SCALE_BIAS_EXP])
#endif
#define g_DiffuseModulation						(c.pc[PSREG_DIFFUSE_MODULATION])
#define g_EnvmapTint_ShadowTweaks				(c.pc[PSREG_ENVMAP_TINT__SHADOW_TWEAKS])		// w controls spec mask
#define cAmbientCube							(c.pc + PSREG_AMBIENT_CUBE)					// float3 [6]: use .xyz
#define g_EnvMapFresnel							(c.pc[PSREG_ENVMAP_FRESNEL__SELFILLUMMASK])	// x is envmap fresnel ... w is selfillummask control
#define g_EyePos_SpecExponent					(c.pc[PSREG_EYEPOS_SPEC_EXPONENT])
#define g_FogParams								(c.pc[PSREG_FOG_PARAMS])
#define g_FlashlightAttenuationFactors_RimMask	(c.pc[PSREG_FLASHLIGHT_ATTENUATION])			// On non-flashlight pass, x has rim mask control
#define g_FlashlightPos_RimBoost				(c.pc[PSREG_FLASHLIGHT_POSITION_RIM_BOOST])
#define g_FlashlightWorldToTexture				(c.pc + PSREG_FLASHLIGHT_TO_WORLD_TEXTURE)	// float4x4
#define g_FresnelSpecParams						(c.pc[PSREG_FRESNEL_SPEC_PARAMS])				// xyz are fresnel, w is specular boost
#define g_SpecularRimParams						(c.pc[PSREG_SPEC_RIM_PARAMS])					// xyz are specular tint color, w is rim power
// 2 registers each - 6 registers total (4th light spread across w's)
#define cLightInfo ((constant PixelShaderLightInfo *)(c.pc + PSREG_LIGHT_INFO_ARRAY))		// [3]

// TODO: give this a better name.  For now, I don't want to touch shader_constant_register_map.h since I don't want to trigger a recompile of everything...
#define g_ShaderControls						(c.pc[PSREG_CONSTANT_27])						// x is basemap alpgha phong mask, y is 1 - blendtintbybasealpha, z is tint overlay amount, w controls "INVERTPHONGMASK"
#define g_FlashlightPos					g_FlashlightPos_RimBoost.xyz
#define	g_fRimBoost						g_FlashlightPos_RimBoost.w
#define g_FresnelRanges					g_FresnelSpecParams.xyz
#define g_SpecularBoost					g_FresnelSpecParams.w
#define g_SpecularTint					g_SpecularRimParams.xyz
#define g_RimExponent					g_SpecularRimParams.w
#define g_FlashlightAttenuationFactors	g_FlashlightAttenuationFactors_RimMask
#define g_RimMaskControl				g_FlashlightAttenuationFactors_RimMask.x
#define g_SelfIllumMaskControl			g_EnvMapFresnel.w
#define g_fBaseMapAlphaPhongMask		g_ShaderControls.x
#define g_fTintReplacementControl		g_ShaderControls.z
#define g_fInvertPhongMask				g_ShaderControls.w

// NormalizeRandRotSampler (s5) is one untyped sampler in the HLSL. Without the flashlight it is the
// normalizing cube map, which PixelShaderDoLighting takes and ps20b never samples; with the
// flashlight it is the 2D random rotation texture. Metal samplers are typed, so it is declared
// per FLASHLIGHT, and the two calls that take it are under the same #if.
struct PS_SAMPLERS
{
	SOURCE_SAMPLER_2D(BaseTextureSampler, 0);			// Base map, selfillum in alpha
	SOURCE_SAMPLER_2D(SpecularWarpSampler, 1);			// Specular warp sampler (for iridescence etc)
	SOURCE_SAMPLER_2D(DiffuseWarpSampler, 2);			// Lighting warp sampler (1D texture for diffuse lighting modification)
	SOURCE_SAMPLER_2D(NormalMapSampler, 3);				// Normal map, specular mask in alpha
#if FLASHLIGHT
	SOURCE_SAMPLER_SHADOW(ShadowDepthSampler, 4);		// Flashlight shadow depth map sampler (common_flashlight_fxc.metal)
	SOURCE_SAMPLER_2D(NormalizeRandRotSampler, 5);		// Normalization / RandomRotation samplers
	SOURCE_SAMPLER_2D(FlashlightSampler, 6);			// Flashlight cookie
#else
	SOURCE_SAMPLER_CUBE(NormalizeRandRotSampler, 5);	// Normalization / RandomRotation samplers
#endif
	SOURCE_SAMPLER_2D(SpecExponentSampler, 7);			// Specular exponent map
	SOURCE_SAMPLER_CUBE(EnvmapSampler, 8);				// Cubic environment map

#if WRINKLEMAP
	SOURCE_SAMPLER_2D(WrinkleSampler, 9);				// Compression base
	SOURCE_SAMPLER_2D(StretchSampler, 10);				// Expansion base
	SOURCE_SAMPLER_2D(NormalWrinkleSampler, 11);		// Compression base
	SOURCE_SAMPLER_2D(NormalStretchSampler, 12);		// Expansion base
#endif

#if DETAILTEXTURE
	SOURCE_SAMPLER_2D(DetailSampler, 13);				// detail texture
#endif

	SOURCE_SAMPLER_2D(SelfIllumMaskSampler, 14);		// selfillummask
};

// tangentSpaceTranspose (HLSL float3x3 at TEXCOORD3 to TEXCOORD5) holds one column per register,
// as skin_vs20.metal explains.
struct PS_INPUT
{
	float4 fragCoord													[[position]];
	float4 baseTexCoordDetailTexCoord									[[user(TEXCOORD0)]]; // xy=base zw=detail
	float4 lightAtten													[[user(TEXCOORD1)]]; // float3: Scalar light attenuation factors for FOUR lights
	float4 worldVertToEyeVectorXYZ_tangentSpaceVertToEyeVectorZ			[[user(TEXCOORD2)]]; // float3
	float4 tangentSpaceTranspose0										[[user(TEXCOORD3)]]; // float3x3 column 0 (.xyz)
	float4 tangentSpaceTranspose1										[[user(TEXCOORD4)]]; // column 1
	float4 tangentSpaceTranspose2										[[user(TEXCOORD5)]]; // column 2
	float4 worldPos_atten3												[[user(TEXCOORD6)]];
	float4 projPos_fWrinkleWeight										[[user(TEXCOORD7)]];
};



static float4 pixelMain( PS_INPUT i, PS_SAMPLERS s, constant SourceConstants &c )
{
	bool bWrinkleMap = WRINKLEMAP ? true : false;
	bool bDoDiffuseWarp = LIGHTWARPTEXTURE ? true : false;
	bool bDoSpecularWarp = PHONGWARPTEXTURE ? true : false;
	bool bDoAmbientOcclusion = false;
	bool bFlashlight = (FLASHLIGHT!=0) ? true : false;
	bool bSelfIllum = SELFILLUM ? true : false;
	bool bDoRimLighting = RIMLIGHT ? true : false;
	bool bCubemap = CUBEMAP ? true : false;
	bool bBlendTintByBaseAlpha = BLENDTINTBYBASEALPHA ? true : false;
	int nNumLights = NUM_LIGHTS;

	// Unpacking for convenience
	float fWrinkleWeight = i.projPos_fWrinkleWeight.w;
	float3 vProjPos = i.projPos_fWrinkleWeight.xyz;
	float3 vWorldPos = i.worldPos_atten3.xyz;
	float  atten3 = i.worldPos_atten3.w;

	float4 vLightAtten = float4( i.lightAtten.xyz, atten3 );

#if WRINKLEMAP
	float flWrinkleAmount = saturate( -fWrinkleWeight );					// One of these two is zero
	float flStretchAmount = saturate(  fWrinkleWeight );					// while the other is in the 0..1 range

	float flTextureAmount = 1.0f - flWrinkleAmount - flStretchAmount;		// These should sum to one
#endif

	float4 baseColor = tex2D( SAMPLER_2D(s, BaseTextureSampler), i.baseTexCoordDetailTexCoord.xy );
#if WRINKLEMAP
	float4 wrinkleColor = tex2D( SAMPLER_2D(s, WrinkleSampler), i.baseTexCoordDetailTexCoord.xy );
	float4 stretchColor = tex2D( SAMPLER_2D(s, StretchSampler), i.baseTexCoordDetailTexCoord.xy );

	// Apply wrinkle blend to only RGB.  Alpha comes from the base texture
	// HLSL assigns the float4 sum to .rgb, which drops its alpha.
	baseColor.rgb = ( flTextureAmount * baseColor + flWrinkleAmount * wrinkleColor +  flStretchAmount * stretchColor ).rgb;
#endif

#if DETAILTEXTURE
	float4 detailColor = tex2D( SAMPLER_2D(s, DetailSampler), i.baseTexCoordDetailTexCoord.zw );
	baseColor = TextureCombine( baseColor, detailColor, DETAIL_BLEND_MODE, g_SelfIllumTint_and_DetailBlendFactor.w );
#endif

	float fogFactor = CalcPixelFogFactor( PIXELFOGTYPE, g_FogParams, g_EyePos_SpecExponent.xyz, vWorldPos, vProjPos.z );

	float3 vEyeDir = normalize(i.worldVertToEyeVectorXYZ_tangentSpaceVertToEyeVectorZ.xyz);
	float3 vRimAmbientCubeColor = PixelShaderAmbientLight(vEyeDir, cAmbientCube);

	float3 worldSpaceNormal, tangentSpaceNormal;
	float fSpecMask = 1.0f;
	float4 normalTexel = tex2D( SAMPLER_2D(s, NormalMapSampler), i.baseTexCoordDetailTexCoord.xy );

#if WRINKLEMAP
	float4 wrinkleNormal = tex2D( SAMPLER_2D(s, NormalWrinkleSampler),	i.baseTexCoordDetailTexCoord.xy );
	float4 stretchNormal = tex2D( SAMPLER_2D(s, NormalStretchSampler),	i.baseTexCoordDetailTexCoord.xy );
	normalTexel = flTextureAmount * normalTexel + flWrinkleAmount * wrinkleNormal + flStretchAmount * stretchNormal;
#endif

#if (FASTPATH_NOBUMP == 0 )
	tangentSpaceNormal = lerp( 2.0f * normalTexel.xyz - 1.0f, float3(0, 0, 1), g_fBaseMapAlphaPhongMask );
	fSpecMask = lerp( normalTexel.a, baseColor.a, g_fBaseMapAlphaPhongMask );
#else
	tangentSpaceNormal = float3(0, 0, 1);
	fSpecMask = baseColor.a;
#endif

	// We need a normal if we're doing any lighting
	// HLSL mul( i.tangentSpaceTranspose, tangentSpaceNormal ): each row dotted with the vector,
	// which is the sum of the column registers scaled by its components (see PS_INPUT).
	worldSpaceNormal = normalize( i.tangentSpaceTranspose0.xyz * tangentSpaceNormal.x +
								  i.tangentSpaceTranspose1.xyz * tangentSpaceNormal.y +
								  i.tangentSpaceTranspose2.xyz * tangentSpaceNormal.z );

	float fFresnelRanges = Fresnel( worldSpaceNormal, vEyeDir, g_FresnelRanges );
	float fRimFresnel = Fresnel4( worldSpaceNormal, vEyeDir );

	// Break down reflect so that we can share dot(worldSpaceNormal,vEyeDir) with fresnel terms
	float3 vReflect = 2 * worldSpaceNormal * dot(worldSpaceNormal, vEyeDir) - vEyeDir;

	float3 diffuseLighting = float3( 1.0f, 1.0f, 1.0f );
	float3 envMapColor = float3( 0.0f, 0.0f, 0.0f );
	if( !bFlashlight )
	{
#if !FLASHLIGHT		// NormalizeRandRotSampler is a cube map only here (see PS_SAMPLERS)
		// Summation of diffuse illumination from all local lights
		diffuseLighting = PixelShaderDoLighting( vWorldPos, worldSpaceNormal,
			float3( 0.0f, 0.0f, 0.0f ), false, true, vLightAtten,
			cAmbientCube, SAMPLER_CUBE(s, NormalizeRandRotSampler), nNumLights, cLightInfo, true,

			// These parameters aren't passed by generic shaders:
			false, 1.0f,
			bDoDiffuseWarp, SAMPLER_2D(s, DiffuseWarpSampler) );
#endif

		if( bCubemap )
		{
			// Mask is either normal map alpha or base map alpha
#if ( SELFILLUMFRESNEL == 1 ) // This is to match the 2.0 version of vertexlitgeneric
			float fEnvMapMask = lerp( baseColor.a, g_fInvertPhongMask, g_EnvmapTint_ShadowTweaks.w );
#else
			float fEnvMapMask = lerp( baseColor.a, fSpecMask, g_EnvmapTint_ShadowTweaks.w );
#endif

			// HLSL multiplies the float4 sample by the float3 tint, which uses its .xyz.
			envMapColor = (ENV_MAP_SCALE *
							lerp(1.0f, fFresnelRanges, g_EnvMapFresnel.x) *
							lerp(fEnvMapMask, 1-fEnvMapMask, g_fInvertPhongMask)) *
							texCUBE( SAMPLER_CUBE(s, EnvmapSampler), vReflect ).xyz *
							g_EnvmapTint_ShadowTweaks.xyz;
		}
	}

	float3 specularLighting = float3( 0.0f, 0.0f, 0.0f );
	float3 rimLighting = float3( 0.0f, 0.0f, 0.0f );

	float3 vSpecularTint = float3( 1 );
	float fRimMask = 0;
	float fSpecExp = 1;

#if ( FASTPATH_NOBUMP == 0 )
	float4 vSpecExpMap = tex2D( SAMPLER_2D(s, SpecExponentSampler), i.baseTexCoordDetailTexCoord.xy );

	if ( !bFlashlight )
	{
		fRimMask = lerp( 1.0f, vSpecExpMap.a, g_RimMaskControl );						// Select rim mask
	}

	// If the exponent passed in as a constant is zero, use the value from the map as the exponent
	fSpecExp = (g_EyePos_SpecExponent.w >= 0.0) ? g_EyePos_SpecExponent.w : (1.0f + 149.0f * vSpecExpMap.r);

	// If constant tint is negative, tint with albedo, based upon scalar tint map
	vSpecularTint = lerp( float3(1.0f, 1.0f, 1.0f), baseColor.rgb, vSpecExpMap.g );
	vSpecularTint = (g_SpecularTint.r >= 0.0) ? g_SpecularTint.rgb : vSpecularTint;

#else
	fSpecExp = max(g_EyePos_SpecExponent.w, 0.0f);
#endif

	float3 albedo = baseColor.rgb;

	if ( !bFlashlight )
	{
		// Summation of specular from all local lights besides the flashlight
		PixelShaderDoSpecularLighting( vWorldPos, worldSpaceNormal,
			fSpecExp, vEyeDir, vLightAtten,
			nNumLights, cLightInfo, false, 1.0f, bDoSpecularWarp,
			SAMPLER_2D(s, SpecularWarpSampler), fFresnelRanges, bDoRimLighting, g_RimExponent,

			// Outputs
			specularLighting, rimLighting );
	}
	else
	{
#if FLASHLIGHT		// the flashlight's samplers exist only here (see PS_SAMPLERS)
		float4 flashlightSpacePosition = mul4x4( float4( vWorldPos, 1.0f ), g_FlashlightWorldToTexture );

		DoSpecularFlashlight( g_FlashlightPos, vWorldPos, flashlightSpacePosition, worldSpaceNormal,
			g_FlashlightAttenuationFactors.xyz, g_FlashlightAttenuationFactors.w,
			SAMPLER_2D(s, FlashlightSampler), SAMPLER_SHADOW(s, ShadowDepthSampler), SAMPLER_2D(s, NormalizeRandRotSampler), FLASHLIGHTDEPTHFILTERMODE, FLASHLIGHTSHADOWS, true, vProjPos.xy / vProjPos.z,
			fSpecExp, vEyeDir, bDoSpecularWarp, SAMPLER_2D(s, SpecularWarpSampler), fFresnelRanges, g_EnvmapTint_ShadowTweaks,

			// These two values are output
			diffuseLighting, specularLighting, c );
#endif
	}

	// If we didn't already apply Fresnel to specular warp, modulate the specular
	if ( !bDoSpecularWarp )
		fSpecMask *= fFresnelRanges;

	// Modulate with spec mask, boost and tint
	specularLighting *= fSpecMask * g_SpecularBoost;

	if (bBlendTintByBaseAlpha)
	{
		float3 tintedColor = albedo * g_DiffuseModulation.rgb;
		tintedColor = lerp(tintedColor, g_DiffuseModulation.rgb, g_fTintReplacementControl);
		albedo = lerp(albedo, tintedColor, baseColor.a);
	}
	else
	{
		albedo = albedo * g_DiffuseModulation.rgb;
	}


	float3 diffuseComponent = albedo * diffuseLighting;
	if ( bSelfIllum && !bFlashlight )
	{
#if ( SELFILLUMFRESNEL == 1 ) // To free up the constant register...see top of file
		// This will apply a Fresnel term based on the vertex normal (not the per-pixel normal!) to help fake and internal glow look
		// HLSL takes .z of each row of i.tangentSpaceTranspose, which is the third column register.
		float3 vVertexNormal = normalize( i.tangentSpaceTranspose2.xyz );
		float flSelfIllumFresnel = ( pow( saturate( dot( vVertexNormal.xyz, vEyeDir.xyz ) ), g_SelfIllumScaleBiasExpBrightness.z ) * g_SelfIllumScaleBiasExpBrightness.x ) + g_SelfIllumScaleBiasExpBrightness.y;
		diffuseComponent = lerp( diffuseComponent, g_SelfIllumTint_and_DetailBlendFactor.rgb * albedo * g_SelfIllumScaleBiasExpBrightness.w, baseColor.a * saturate( flSelfIllumFresnel ) );
#else
		// HLSL assigns the float4 sample to a float3, which uses its .xyz.
		float3 vSelfIllumMask = tex2D( SAMPLER_2D(s, SelfIllumMaskSampler), i.baseTexCoordDetailTexCoord.xy ).xyz;
		vSelfIllumMask = lerp( baseColor.aaa, vSelfIllumMask, g_SelfIllumMaskControl );
		diffuseComponent = lerp( diffuseComponent, g_SelfIllumTint_and_DetailBlendFactor.rgb * albedo, vSelfIllumMask );
#endif

		diffuseComponent = max( float3( 0.0f ), diffuseComponent );
	}

#if DETAILTEXTURE
	diffuseComponent = TextureCombinePostLighting( diffuseComponent, detailColor,
		DETAIL_BLEND_MODE, g_SelfIllumTint_and_DetailBlendFactor.w );
#endif

	if ( bDoRimLighting && !bFlashlight )
	{
		float fRimMultiply = fRimMask * fRimFresnel; // both unit range: [0, 1]

		// Add in rim light modulated with tint, mask and traditional Fresnel (not using Fresnel ranges)
		rimLighting *= fRimMultiply;

		// Fold rim lighting into specular term by using the max so that we don't really add light twice...
		specularLighting = max( specularLighting, rimLighting );

		// Add in view-ray lookup from ambient cube
		specularLighting += (vRimAmbientCubeColor * g_fRimBoost) * saturate(fRimMultiply * worldSpaceNormal.z);
	}

	float3 result = specularLighting*vSpecularTint + envMapColor + diffuseComponent;

#if WRITEWATERFOGTODESTALPHA && ( PIXELFOGTYPE == PIXEL_FOG_TYPE_HEIGHT )
	float alpha = fogFactor;
#else
	float alpha = g_DiffuseModulation.a;
	if ( !bSelfIllum && !bBlendTintByBaseAlpha )
	{
		alpha = lerp( baseColor.a * alpha, alpha, g_fBaseMapAlphaPhongMask );
	}
#endif

	bool bWriteDepthToAlpha = ( WRITE_DEPTH_TO_DESTALPHA != 0 ) && ( WRITEWATERFOGTODESTALPHA == 0 );

	//FIXME: need to take dowaterfog into consideration
	return FinalOutput( float4( result, alpha ), fogFactor, PIXELFOGTYPE, TONEMAP_SCALE_LINEAR, bWriteDepthToAlpha, vProjPos.z, c );
}
